//! One player's end: steps its own body at once, and makes the changes to the ground the server says were made.

use crate::msg::{pitch_of, yaw_of, FromClient, FromServer, Input, Op, Other, State, INPUTS_MOST, PIECE, WINDOW};
use crate::{content_hash, DT, HZ};
use proto::secure::{ClientHs, HsError, Session};
use proto::wire::{kind, reject};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::io;
use std::net::{SocketAddr, ToSocketAddrs, UdpSocket};
use terrain::body::{Body, Felt, Place, Pool};
use terrain::{Key, Vec3, World};

/// Steps without a word before the server is taken to have gone, or never to have been there.
const LOST_AFTER: u32 = 10 * HZ;
/// Others are shown this many steps ago, so there is nearly always a word from either side of the moment to go between.
const BEHIND: f64 = 6.0;
/// The most ground's state that will be taken from a server.
const GROUND_MOST: usize = 256 << 20;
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

/// How many changes to the ground are kept that came before their turn.
pub const EARLY_MOST: usize = 2048;

/// What a step brought.
#[derive(Default)]
pub struct News {
    /// The chunks to mesh again.
    pub changed: Vec<Key>,
    /// The changes made to the ground, for what they sound like.
    pub ops: Vec<Op>,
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
    pieces: Vec<Option<Vec<u8>>>,
    ground: (u32, u32),
    ops: u32,
    /// Changes come before their turn.
    early: BTreeMap<u32, Op>,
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
}

impl Client {
    /// `world` is the ground as it is made, before anything is done to it; `pinned` the server's key, if known.
    pub fn new(server: impl ToSocketAddrs, pinned: Option<[u8; 32]>, world: &World) -> io::Result<Client> {
        let to = server.to_socket_addrs()?.find(SocketAddr::is_ipv4).ok_or(io::ErrorKind::AddrNotAvailable)?;
        let sock = UdpSocket::bind("0.0.0.0:0")?;
        sock.connect(to)?;
        sock.set_nonblocking(true)?;
        Ok(Client {
            sock,
            hs: Some(ClientHs::new(pinned, content_hash(world))),
            session: None,
            stage: Stage::Joining,
            id: 0,
            steps: 0,
            heard: 0,
            pieces: Vec::new(),
            ground: (0, 0),
            ops: 0,
            early: BTreeMap::new(),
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
        })
    }

    /// One step, 60 a second: takes in what has come, moves the body, and says so.
    pub fn step(&mut self, w: &mut World, pool: Option<&Pool>, top: f32, input: Input) -> News {
        let mut news = News::default();
        if matches!(self.stage, Stage::Lost(_)) {
            return news;
        }
        self.steps += 1;
        self.listen(w, pool, top, &mut news);
        if self.steps - self.heard > LOST_AFTER {
            self.lose(if self.session.is_some() { "the server has gone quiet" } else { "no answer from the server" });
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
                    let g = Place { world: w, pool, rocks: &[], top };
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

    fn lose(&mut self, why: &str) {
        self.stage = Stage::Lost(why.to_string());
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
        let pieces = self.pieces.iter().take_while(|p| p.is_some()).count();
        let more = (0..WINDOW as usize - 1).filter(|k| matches!(self.pieces.get(pieces + 1 + k), Some(Some(_)))).map(|k| 1u64 << k).sum();
        // The oldest the server has not spoken of come first: it takes them in order.
        let first = self.sent.front().map_or(0, |s| s.0);
        let skip = self.sent.len().saturating_sub(INPUTS_MOST);
        let m = FromClient::Say {
            ops: self.ops,
            pieces: if self.stage == Stage::Playing { u32::MAX } else { pieces as u32 },
            more,
            first: first + skip as u32,
            inputs: self.sent.iter().skip(skip).map(|s| s.1).collect(),
        };
        self.send(&m);
    }

    fn listen(&mut self, w: &mut World, pool: Option<&Pool>, top: f32, news: &mut News) {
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
                    match m {
                        FromServer::Ground { ops, total, piece, bytes } => self.piece(w, ops, total, piece, bytes, news),
                        FromServer::State(s) if self.stage == Stage::Playing => {
                            // Changes to the ground in their order, each once.
                            // The server sends on ahead of what it knows we have, and packets are lost and
                            // overtake each other: what is early is kept until its turn.
                            for (k, op) in s.ops.iter().enumerate() {
                                let n = s.first.wrapping_add(k as u32);
                                if n >= self.ops && n - self.ops < EARLY_MOST as u32 {
                                    self.early.insert(n, *op);
                                }
                            }
                            while let Some(op) = self.early.remove(&self.ops) {
                                news.changed.extend(op.apply(w));
                                news.ops.push(op);
                                self.ops += 1;
                            }
                            if s.tick > self.newest {
                                self.newest = s.tick;
                                self.bag = s.bag;
                                self.see(&s);
                                latest = Some(s);
                            }
                        }
                        _ => {}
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
            self.put_right(w, pool, top, &s);
        }
        if news.changed.len() > 1 {
            news.changed = std::mem::take(&mut news.changed).into_iter().collect::<BTreeSet<_>>().into_iter().collect();
        }
    }

    fn piece(&mut self, w: &mut World, ops: u32, total: u32, piece: u32, bytes: Vec<u8>, news: &mut News) {
        if !matches!(self.stage, Stage::Loading(_)) || total as usize > GROUND_MOST {
            return;
        }
        if self.pieces.is_empty() {
            self.pieces = vec![None; (total as usize).div_ceil(PIECE).max(1)];
            self.ground = (ops, total);
        }
        let last = self.pieces.len() - 1;
        let long = if (piece as usize) < last { PIECE } else { total as usize - last * PIECE };
        if self.ground != (ops, total) || piece as usize > last || bytes.len() != long {
            return;
        }
        self.pieces[piece as usize] = Some(bytes);
        let have = self.pieces.iter().filter(|p| p.is_some()).count();
        self.stage = Stage::Loading(have as f32 / self.pieces.len() as f32);
        if have == self.pieces.len() {
            let all: Vec<u8> = std::mem::take(&mut self.pieces).into_iter().flatten().flatten().collect();
            match w.take_changes(&all) {
                Some(changed) => {
                    news.changed.extend(changed);
                    self.ops = ops;
                    self.stage = Stage::Playing;
                }
                None => self.lose("the ground the server sent makes no sense"),
            }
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
    fn put_right(&mut self, w: &World, pool: Option<&Pool>, top: f32, s: &State) {
        self.tally.round_trip = self.seq.saturating_sub(s.done);
        while self.sent.front().is_some_and(|i| i.0 <= s.done) {
            self.sent.pop_front();
        }
        let was = self.shown();
        let thought = self.body.pos;
        let g = Place { world: w, pool, rocks: &[], top };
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
