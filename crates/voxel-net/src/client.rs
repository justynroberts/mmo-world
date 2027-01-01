//! One player's end: steps its own body at once, and makes the changes to the ground the server says were made.

use crate::msg::{pitch_of, yaw_of, Face, Frame, FromClient, FromServer, Input, Op, Other, State, FELL, INPUTS_MOST};
use crate::{content_hash, DT, HZ};
use proto::secure::{ClientHs, HsError, Session};
use proto::wire::{kind, reject};
use std::collections::{BTreeMap, BTreeSet, HashMap, VecDeque};
use std::io;
use std::net::{SocketAddr, ToSocketAddrs, UdpSocket};
use terrain::body::{Body, Felt, Place, Pool};
use terrain::{Key, Vec3, World};

/// Steps without a word before the server is taken to have gone, or never to have been there.
const LOST_AFTER: u32 = 10 * HZ;
/// Others are shown this many steps ago, so there is nearly always a word from either side of the moment to go between.
const BEHIND: f64 = 6.0;
/// Parts of what was done to the ground that came before their turn are kept, this many at most.
const EARLY_MOST: usize = 512;
/// Inputs the server has not spoken of are kept no longer than this.
const KEPT_MOST: usize = 4 * HZ as usize;

#[derive(Clone, Debug, PartialEq)]
pub enum Stage {
    Joining,
    /// The share of the changed ground that has come.
    Loading(f32),
    Playing,
    Lost(String),
}

/// What a step brought.
#[derive(Default)]
pub struct News {
    /// The chunks to mesh again.
    pub changed: Vec<Key>,
    /// The changes made to the ground, for what they sound like.
    pub ops: Vec<Op>,
    /// Trees that came down just now (`msg::FELL`: the foot, the way it fell, roots and all or not), and trees
    /// found already down on coming near: each one's number, and 1 for a stump left or 2 for none.
    pub fell: Vec<Op>,
    pub down: Vec<(u32, u8)>,
    /// What has just come to be known: a bit for each (`terrain::craft`).
    pub learned: u8,
    /// Things to wear newly theirs.
    pub earned: u32,
    /// What was said just now: by whom, and what.
    pub said: Vec<(u16, String)>,
    pub felt: Felt,
}

/// How well the running ahead goes.
#[derive(Clone, Copy, Debug, Default)]
pub struct Tally {
    pub states: u32,
    /// States that put the body somewhere else, and the furthest one did.
    pub corrected: u32,
    pub worst: f32,
    /// Steps from an input to the server's word on it.
    pub round_trip: u32,
}

pub struct Client {
    sock: UdpSocket,
    hs: Option<ClientHs>,
    session: Option<Session>,
    pub stage: Stage,
    pub id: u16,
    steps: u32,
    heard: u32,
    /// Who we are to look at, to be told to the server, and who it says the others are.
    pub me: Option<Face>,
    /// The last thing said: its number, the words, and how many more times it is to be sent.
    talk: (u32, String, u8),
    pub faces: HashMap<u16, (Face, u32)>,
    /// This player's own face, a picture, and how much of it the server has; and the others', as much as has
    /// come of each (what stands for it, how long it is, its bytes).
    pic: Vec<u8>,
    pic_sent: usize,
    pics: HashMap<u16, (u32, usize, Vec<u8>)>,
    /// What was done to the ground near us: how much of it has come, what of that is not yet a whole part, and
    /// what came before its turn.
    have: u32,
    buf: Vec<u8>,
    early: BTreeMap<u32, Vec<u8>>,
    ops: u32,
    seq: u32,
    /// Inputs the server has not yet spoken of.
    sent: VecDeque<(u32, Input)>,
    pub body: Body,
    /// How far what is shown is from the body, after being put right: it closes over a few steps.
    off: Vec3,
    placed: bool,
    newest: u32,
    clock: f64,
    seen: BTreeMap<u16, VecDeque<(u32, Other)>>,
    pub tally: Tally,
    /// What the server says we carry of each material.
    pub bag: [u16; crate::msg::BAG],
    /// How the server says we are, of a hundred: none is fallen.
    pub health: u8,
    /// What the server says we have made and know.
    pub kit: terrain::craft::Kit,
}

impl Client {
    /// `world` is the ground as it is made, before anything is done to it; `pinned` the server's key, if known;
    /// `identity` the secret that says who this is, for the server to remember them by (`None`: a guest, of
    /// whom nothing is kept).
    pub fn new(server: impl ToSocketAddrs, pinned: Option<[u8; 32]>, world: &World, identity: Option<[u8; 32]>) -> io::Result<Client> {
        let to = server.to_socket_addrs()?.find(SocketAddr::is_ipv4).ok_or(io::ErrorKind::AddrNotAvailable)?;
        let sock = UdpSocket::bind("0.0.0.0:0")?;
        sock.connect(to)?;
        sock.set_nonblocking(true)?;
        Ok(Client {
            sock,
            hs: Some(match identity {
                Some(secret) => ClientHs::with_identity(pinned, content_hash(world), secret),
                None => ClientHs::new(pinned, content_hash(world)),
            }),
            session: None,
            stage: Stage::Joining,
            id: 0,
            steps: 0,
            heard: 0,
            me: None,
            talk: (0, String::new(), 0),
            faces: HashMap::new(),
            pic: Vec::new(),
            pic_sent: 0,
            pics: HashMap::new(),
            have: 0,
            buf: Vec::new(),
            early: BTreeMap::new(),
            ops: 0,
            seq: 0,
            sent: VecDeque::new(),
            body: Body::default(),
            off: [0.0; 3],
            placed: false,
            newest: 0,
            clock: 0.0,
            seen: BTreeMap::new(),
            tally: Tally::default(),
            bag: [0; crate::msg::BAG],
            health: 100,
            kit: Default::default(),
        })
    }

    /// One step, 60 a second: takes in what has come, moves the body, and says so.
    pub fn step(&mut self, w: &mut World, pool: Option<&Pool>, rocks: &[[f32; 4]], top: f32, input: Input) -> News {
        let mut news = News::default();
        if matches!(self.stage, Stage::Lost(_)) {
            return news;
        }
        self.steps += 1;
        self.listen(w, pool, rocks, top, &mut news);
        if self.steps - self.heard > LOST_AFTER {
            self.lose(if self.session.is_some() { "the server has gone quiet" } else { "no answer from the server" });
        }
        if self.session.is_some() && self.steps % HZ == 7 {
            if let Some(mut me) = self.me.clone() {
                me.pic = if self.pic.is_empty() { 0 } else { crate::msg::pic_hash(&self.pic) };
                self.send(&FromClient::Me(me));
            }
        }
        // What is being said, a few times over: one packet may be lost.
        if self.session.is_some() && self.talk.2 > 0 && self.steps % 3 == 0 {
            self.talk.2 -= 1;
            self.send(&FromClient::Talk { n: self.talk.0, words: self.talk.1.clone() });
        }
        // A piece of a picture every few steps: this player's own up until the server has it all, then whichever
        // of the others' is wanted and not all here.
        if self.session.is_some() && self.steps % 4 == 2 {
            use crate::msg::{pic_hash, PIC_PIECE};
            if self.pic_sent < self.pic.len() {
                let at = self.pic_sent;
                let data = self.pic[at..(at + PIC_PIECE).min(self.pic.len())].to_vec();
                self.send(&FromClient::PicUp { hash: pic_hash(&self.pic), total: self.pic.len() as u16, at: at as u16, data });
            } else if let Some((id, hash, at)) = self.faces.iter().filter(|(_, (f, _))| f.pic != 0).find_map(|(id, (f, _))| match self.pics.get(id) {
                Some((h, total, got)) if *h == f.pic && got.len() >= *total => None,
                Some((h, _, got)) if *h == f.pic => Some((*id, f.pic, got.len())),
                _ => Some((*id, f.pic, 0)),
            }) {
                self.send(&FromClient::PicAsk { id, hash, at: at as u16 });
            }
        }
        match self.stage {
            Stage::Joining if self.steps % (HZ / 4) == 1 => {
                let hs = self.hs.as_ref().unwrap();
                let hello = hs.connect_packet().map_or_else(|| hs.hello(), <[u8]>::to_vec);
                let _ = self.sock.send(&hello);
            }
            Stage::Loading(_) if self.steps % 2 == 0 => self.say(),
            Stage::Playing => {
                if self.placed {
                    self.seq += 1;
                    self.sent.push_back((self.seq, input));
                    if self.sent.len() > KEPT_MOST {
                        self.sent.pop_front();
                    }
                    let g = Place { world: w, pool, rocks, top };
                    news.felt = self.body.step(&g, &input.wish(), DT);
                }
                self.off = self.off.map(|v| v * 0.85);
                // The clock others are shown by: it runs at our pace, and leans towards the server's.
                self.clock += 1.0;
                let aim = self.newest as f64 - BEHIND;
                self.clock += if (aim - self.clock).abs() > 30.0 { aim - self.clock } else { (aim - self.clock) * 0.05 };
                self.say();
            }
            _ => {}
        }
        news
    }

    /// Whether the server has yet said where the body is.
    pub fn placed(&self) -> bool {
        self.placed
    }

    /// Where the body is shown: where it is, but for what is left of being put right.
    pub fn shown(&self) -> Vec3 {
        [0, 1, 2].map(|k| self.body.pos[k] + self.off[k])
    }

    /// Everybody else, where they were a moment ago.
    pub fn others(&self) -> Vec<Other> {
        self.seen
            .values()
            .filter_map(|seen| {
                let after = seen.iter().position(|(t, _)| *t as f64 >= self.clock);
                let (a, b) = match after {
                    Some(0) => (seen.front()?, seen.front()?),
                    Some(k) => (&seen[k - 1], &seen[k]),
                    None => (seen.back()?, seen.back()?),
                };
                let f = if b.0 > a.0 { ((self.clock - a.0 as f64) / (b.0 - a.0) as f64) as f32 } else { 1.0 };
                let mut o = b.1;
                // One that has gone a long way at once was put there, and did not walk.
                if (0..3).all(|k| (b.1.pos[k] - a.1.pos[k]).abs() < 4.0) {
                    o.pos = [0, 1, 2].map(|k| a.1.pos[k] + (b.1.pos[k] - a.1.pos[k]) * f);
                }
                o.yaw = a.1.yaw.wrapping_add((b.1.yaw.wrapping_sub(a.1.yaw) as i16 as f32 * f) as i16 as u16);
                o.pitch = (a.1.pitch as f32 + (b.1.pitch as f32 - a.1.pitch as f32) * f) as i16;
                Some(o)
            })
            .collect()
    }

    /// How many changes to the ground have been made here.
    /// The server's step as last heard: its clock, which the weather goes by.
    pub fn server_tick(&self) -> u32 {
        self.newest
    }
    pub fn ops_made(&self) -> u32 {
        self.ops
    }

    /// Goes, and says so.
    pub fn leave(&mut self) {
        for _ in 0..3 {
            self.send(&FromClient::Bye);
        }
        self.lose("left");
    }

    /// This player's own face, a picture (no bytes: none), to be sent up for the others to see.
    pub fn set_pic(&mut self, bytes: Vec<u8>) {
        if bytes.len() <= crate::msg::PIC_MOST && bytes != self.pic {
            self.pic = bytes;
            self.pic_sent = 0;
        }
    }

    /// Somebody's own face, if they wear one and all of it has come: what stands for it, and the picture.
    pub fn pic_of(&self, id: u16) -> Option<(u32, &[u8])> {
        let (f, _) = self.faces.get(&id)?;
        let (hash, total, got) = self.pics.get(&id)?;
        (f.pic != 0 && *hash == f.pic && got.len() == *total).then_some((*hash, got.as_slice()))
    }

    fn lose(&mut self, why: &str) {
        self.stage = Stage::Lost(why.to_string());
    }

    /// Says something, for everybody in the world to read.
    pub fn talk(&mut self, words: &str) {
        let words = crate::msg::tidy_talk(words);
        if !words.is_empty() {
            self.talk = (self.talk.0 + 1, words, 4);
        }
    }

    fn send(&mut self, m: &FromClient) {
        let mut out = Vec::new();
        if let Some(s) = &mut self.session {
            if s.seal(&m.encode(), &mut out) {
                let _ = self.sock.send(&out);
            }
        }
    }

    fn say(&mut self) {
        // The oldest the server has not spoken of come first: it takes them in order.
        let first = self.sent.front().map_or(0, |s| s.0);
        let skip = self.sent.len().saturating_sub(INPUTS_MOST);
        let next = self.early.keys().next().copied().unwrap_or(self.have);
        let m = FromClient::Say { have: self.have, next, first: first + skip as u32, inputs: self.sent.iter().skip(skip).map(|s| s.1).collect() };
        self.send(&m);
    }

    /// Takes in a part of what was done to the ground, and does what of it is whole.
    fn ground(&mut self, w: &mut World, at: u32, bytes: &[u8], news: &mut News) {
        if !bytes.is_empty() && at > self.have && self.early.len() < EARLY_MOST {
            self.early.insert(at, bytes.to_vec());
        }
        let mut next = Some((at, bytes.to_vec()));
        while let Some((at, bytes)) = next {
            let end = at.wrapping_add(bytes.len() as u32);
            if at <= self.have && end > self.have {
                self.buf.extend_from_slice(&bytes[(self.have - at) as usize..]);
                self.have = end;
            }
            let have = self.have;
            self.early.retain(|a, b| a.wrapping_add(b.len() as u32) > have);
            next = self.early.first_key_value().filter(|(a, _)| **a <= have).map(|(a, _)| *a).and_then(|a| self.early.remove_entry(&a));
        }
        let mut done = 0;
        loop {
            match Frame::take(&self.buf[done..]) {
                Ok(Some((f, long))) => {
                    done += long;
                    match f {
                        Frame::Op(op) if op.what == FELL => {
                            self.ops += 1;
                            news.fell.push(op);
                        }
                        Frame::Op(op) => {
                            news.changed.extend(op.apply(w));
                            news.ops.push(op);
                            self.ops += 1;
                        }
                        Frame::Chunk(key, bytes) => {
                            // As it stands with the server, whatever it was here.
                            w.reset(key);
                            match w.take_changes(&bytes) {
                                Some(changed) if !changed.is_empty() => news.changed.extend(changed),
                                Some(_) => news.changed.extend((-1..=1).flat_map(|x| (-1..=1).flat_map(move |y| (-1..=1).map(move |z| (key.0 + x, key.1 + y, key.2 + z))))),
                                None => return self.lose("the ground the server sent makes no sense"),
                            }
                        }
                        Frame::Felled(id, how) => news.down.push((id, how)),
                        Frame::Said(id, words) => news.said.push((id, words)),
                        Frame::Kit(kit) => {
                            news.learned |= kit.known & !self.kit.known;
                            news.earned |= kit.owns & !self.kit.owns;
                            self.kit = kit;
                        }
                    }
                }
                Ok(None) => break,
                Err(()) => return self.lose("the ground the server sent makes no sense"),
            }
        }
        self.buf.drain(..done);
    }

    fn listen(&mut self, w: &mut World, pool: Option<&Pool>, rocks: &[[f32; 4]], top: f32, news: &mut News) {
        let mut buf = [0u8; 2048];
        let mut plain = Vec::new();
        let mut latest: Option<State> = None;
        for _ in 0..1024 {
            let n = match self.sock.recv(&mut buf) {
                Ok(n) => n,
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(_) => continue, // nobody at that port, perhaps yet
            };
            let pkt = &buf[..n];
            match (pkt.first(), &mut self.session) {
                (Some(&kind::DATA), Some(s)) => {
                    let Some(m) = s.open(pkt, &mut plain).and_then(FromServer::decode) else { continue };
                    self.heard = self.steps;
                    let s = match m {
                        FromServer::State(s) => s,
                        FromServer::Who(all) => {
                            self.faces.extend(all.into_iter().map(|(id, f, owns)| (id, (f, owns))));
                            continue;
                        }
                        FromServer::PicHas { hash, have } => {
                            if !self.pic.is_empty() && hash == crate::msg::pic_hash(&self.pic) {
                                self.pic_sent = (have as usize).min(self.pic.len());
                            }
                            continue;
                        }
                        FromServer::Pic { id, hash, total, at, data } => {
                            let e = self.pics.entry(id).or_insert((hash, total as usize, Vec::new()));
                            if e.0 != hash || e.1 != total as usize {
                                *e = (hash, total as usize, Vec::new());
                            }
                            if at as usize == e.2.len() && e.2.len() + data.len() <= e.1 {
                                e.2.extend_from_slice(&data);
                            }
                            // All of it, and it is what it was said to be: or it is begun again.
                            if e.2.len() == e.1 && crate::msg::pic_hash(&e.2) != hash {
                                e.2.clear();
                            }
                            continue;
                        }
                    };
                    if !matches!(self.stage, Stage::Loading(_) | Stage::Playing) {
                        continue;
                    }
                    // What was done to the ground, each part once and in its order: the server sends on ahead of
                    // what it knows we have, and packets are lost and overtake each other.
                    self.ground(w, s.at, &s.bytes, news);
                    if let Stage::Loading(_) = self.stage {
                        self.stage = if self.have >= s.ready { Stage::Playing } else { Stage::Loading(self.have as f32 / s.ready.max(1) as f32) };
                    }
                    if self.stage == Stage::Playing && s.tick > self.newest {
                        self.newest = s.tick;
                        self.bag = s.bag;
                        self.health = s.health;
                        self.see(&s);
                        latest = Some(s);
                    }
                }
                (_, Some(_)) => {}
                (Some(&kind::CHALLENGE), None) => {
                    let hs = self.hs.as_mut().unwrap();
                    match hs.on_challenge(pkt) {
                        Ok(()) => {
                            let _ = self.sock.send(hs.connect_packet().unwrap());
                        }
                        Err(HsError::KeyMismatch) => self.lose("this is not the server with that key"),
                        Err(HsError::Malformed) => {}
                    }
                }
                (Some(&kind::ACCEPT), None) => {
                    if let Some((session, welcome)) = self.hs.as_ref().unwrap().on_accept(pkt) {
                        self.id = welcome.try_into().map_or(0, u16::from_le_bytes);
                        self.session = Some(session);
                        self.heard = self.steps;
                        self.stage = Stage::Loading(0.0);
                    }
                }
                (Some(&kind::REJECT), None) => match pkt.get(1) {
                    Some(&reject::CONTENT_MISMATCH) => self.lose("the server has other ground than this, or another version"),
                    Some(&reject::SERVER_FULL) => self.lose("the server is full"),
                    _ => self.lose("the server speaks another version"),
                },
                _ => {}
            }
        }
        if let Some(s) = latest {
            self.put_right(w, pool, rocks, top, &s);
        }
        if news.changed.len() > 1 {
            news.changed = std::mem::take(&mut news.changed).into_iter().collect::<BTreeSet<_>>().into_iter().collect();
        }
    }

    fn see(&mut self, s: &State) {
        self.seen.retain(|id, _| s.others.iter().any(|o| o.id == *id));
        for o in &s.others {
            let seen = self.seen.entry(o.id).or_default();
            seen.push_back((s.tick, *o));
            if seen.len() > 30 {
                seen.pop_front();
            }
        }
    }

    /// Starts from where the server says the body was, and goes again through what has been asked of it since.
    fn put_right(&mut self, w: &World, pool: Option<&Pool>, rocks: &[[f32; 4]], top: f32, s: &State) {
        self.tally.round_trip = self.seq.saturating_sub(s.done);
        while self.sent.front().is_some_and(|i| i.0 <= s.done) {
            self.sent.pop_front();
        }
        let was = self.shown();
        let thought = self.body.pos;
        let g = Place { world: w, pool, rocks, top };
        self.body = s.body;
        for (_, i) in &self.sent {
            self.body.step(&g, &i.wish(), DT);
        }
        if !self.placed {
            self.placed = true;
            return;
        }
        let far = |a: Vec3, b: Vec3| (0..3).map(|k| (a[k] - b[k]).powi(2)).sum::<f32>().sqrt();
        self.tally.states += 1;
        let out = far(thought, self.body.pos);
        if out > 0.001 {
            self.tally.corrected += 1;
            self.tally.worst = self.tally.worst.max(out);
        }
        // A small slip is closed smoothly, a long way is gone at once.
        self.off = [0, 1, 2].map(|k| was[k] - self.body.pos[k]);
        if far(was, self.body.pos) > 3.0 {
            self.off = [0.0; 3];
        }
    }
}

/// Where somebody looks, from how it travels.
pub fn looks(o: &Other) -> (f32, f32) {
    (yaw_of(o.yaw), pitch_of(o.pitch))
}
