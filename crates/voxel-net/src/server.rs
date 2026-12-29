//! The one that decides: holds the ground, steps every body, and tells everybody.

use crate::keep::{self, Keeper, Moment};
use crate::msg::{key, pitch_of, yaw_of, FromClient, FromServer, Input, Op, Other, State, PEOPLE_MOST, PIECE, SLUMP, WINDOW};
use crate::{content_hash, Land, DT, HZ};
use proto::secure::{addr_bytes, data_sid, ServerKeys, Session};
use proto::wire::{kind, reject};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::io;
use std::net::{SocketAddr, SocketAddrV4, ToSocketAddrs, UdpSocket};
use std::path::Path;
use std::sync::Arc;
use terrain::body::{look, Body, Place, Pool, Wish, RADIUS};
use terrain::{Key, Kind, Vec3, World};

/// Steps between what everybody is told: 30 times a second.
const TELL_EVERY: u32 = 2;
/// Steps without a word before somebody is taken to have gone.
const GONE_AFTER: u32 = 10 * HZ;
/// A body whose player has not been heard from for this many steps is stepped with no keys down, so nobody hangs in
/// the air by saying nothing.
const IDLE_AFTER: u32 = HZ / 2;
/// How many inputs may be waiting. More are dropped: a player that far behind is put right by the next state.
const WAITING_MOST: usize = 30;
/// Steps between one use of a tool and the next, how far it reaches and the sizes of brush.
const TOOL_EVERY: u32 = 7;
const REACH: f32 = 6.0;
const BRUSH: (f32, f32) = (0.5, 6.0);
/// Loose ground slumps at this many places at once, this often, this much, and for no longer than this.
const SITES_MOST: usize = 24;
const SLUMP_EVERY: u32 = 3;
const SLUMP_ROUNDS: u8 = 3;
const SLUMP_CALLS: u32 = 400;
/// Changes are sent on ahead of what a player is known to have, this many at most, and a packet of them not
/// heard of after this many steps is sent again. Waiting for word of each packet before sending the next gave
/// about 100 changes a second over a slow connection, and a full house digging makes several hundred.
const AHEAD_MOST: u32 = crate::client::EARLY_MOST as u32;
const AGAIN_AFTER: u32 = HZ / 3;
/// States to a player in one telling, when there are that many changes waiting for them.
const STATES_MOST: usize = 3;
/// A player this many changes behind is let go: they join again with the ground as it is.
const BEHIND_MOST: usize = 20_000;
/// Nobody digs below this, or builds higher than this over the top of the land: the ground kept stays bounded.
const FLOOR: f32 = 2.0;
const OVER_TOP: f32 = 16.0;

/// Steps between saves, when there is anything to save.
const SAVE_EVERY: u32 = 10 * HZ;

/// What had been done to the ground by a certain change, for those who came then.
struct Ground {
    ops: u32,
    bytes: Vec<u8>,
}

struct Player {
    id: u16,
    addr: SocketAddrV4,
    client_pub: [u8; 32],
    accept: Vec<u8>,
    session: Session,
    heard: u32,
    /// The ground's state on the way to them, until they have it all; and when each piece was last sent.
    ground: Option<Arc<Ground>>,
    sent: Vec<u32>,
    pieces: u32,
    more: u64,
    ops: u32,
    /// Changes sent and not yet known to have arrived: where each packet began, how many, and when it went.
    flown: VecDeque<(u32, u32, u32)>,
    ahead: u32,
    body: Body,
    waiting: VecDeque<(u32, Input)>,
    /// The last input taken in, and the last stepped by.
    taken: u32,
    done: u32,
    /// Steps they may take: one more each tick, so keys sent faster than time passes gain nothing.
    allowed: f32,
    last: Input,
    tool_wait: u32,
    /// What they carry of each material: what they have dug, less what they have built with.
    bag: terrain::bag::Bag,
}

/// Somewhere loose ground is still slumping.
struct Site {
    at: Vec3,
    radius: f32,
    wait: u32,
    calls: u32,
}

pub struct Server {
    sock: UdpSocket,
    keys: ServerKeys,
    hash: u64,
    land: Land,
    top: f32,
    start: [f32; 2],
    base: Arc<World>,
    keeper: Option<Keeper>,
    pub world: World,
    pool: Pool,
    changed: BTreeSet<Key>,
    /// Changes `forgotten`..: those before are known to everybody here.
    ops: VecDeque<Op>,
    forgotten: u32,
    ground: Option<Arc<Ground>>,
    players: BTreeMap<u32, Player>,
    sites: Vec<Site>,
    next_sid: u32,
    pub tick: u32,
    /// How many may be in at once. Each is told of the nearest `PEOPLE_MOST - 1` others, which is everybody until
    /// this is put past `PEOPLE_MOST`.
    pub most: usize,
    /// Building costs nothing: nobody needs to have dug what they build with.
    pub free: bool,
    /// Lines worth printing.
    pub news: Vec<String>,
}

impl Server {
    pub fn new(listen: impl ToSocketAddrs, keys: ServerKeys, land: Land) -> io::Result<Server> {
        let sock = UdpSocket::bind(listen)?;
        sock.set_nonblocking(true)?;
        let base = Arc::new(land.make());
        let l = land.layout();
        Ok(Server {
            sock,
            keys,
            hash: content_hash(&base),
            land,
            top: l.top,
            start: [l.cave[0][0] - 9.0, l.cave[0][1]],
            pool: Pool::find(&base, l.hollow, l.top),
            world: (*base).clone(),
            base,
            keeper: None,
            changed: BTreeSet::new(),
            ops: VecDeque::new(),
            forgotten: 0,
            ground: None,
            players: BTreeMap::new(),
            sites: Vec::new(),
            next_sid: 1,
            tick: 0,
            most: PEOPLE_MOST,
            free: false,
            news: Vec::new(),
        })
    }

    pub fn addr(&self) -> io::Result<SocketAddr> {
        self.sock.local_addr()
    }
    pub fn public_key(&self) -> [u8; 32] {
        self.keys.public
    }
    /// How many changes have been made to the ground.
    pub fn ops_made(&self) -> u32 {
        self.forgotten + self.ops.len() as u32
    }
    /// Everybody in the world: their number and body.
    pub fn people(&self) -> Vec<(u16, Body)> {
        self.players.values().filter(|p| p.ground.is_none()).map(|p| (p.id, p.body)).collect()
    }
    /// What somebody carries of each material, in cubic units.
    pub fn bag_of(&self, id: u16) -> Option<terrain::bag::Bag> {
        self.players.values().find(|p| p.id == id).map(|p| p.bag)
    }
    /// How many seats are taken, those still being sent the ground among them.
    pub fn seats(&self) -> usize {
        self.players.len()
    }
    /// Whether loose ground is still on the move.
    pub fn slumping(&self) -> bool {
        !self.sites.is_empty()
    }

    /// Keeps the world in a file: takes up what is in it, and saves to it from now on. Before anybody joins.
    /// Returns whether there was a world there. A file that cannot be used is left as it is.
    pub fn keep_in(&mut self, file: &Path) -> Result<bool, String> {
        let untouched = self.base.digest();
        // Its lock first: nobody else is to write what is about to be read.
        let keeper = Keeper::new(file, self.base.clone(), untouched)?;
        let saved = keep::read(file, untouched)?;
        if let Some(changes) = &saved {
            let dirty = self.world.take_changes(changes).ok_or(format!("{} makes no sense", file.display()))?;
            self.changed.extend(dirty);
        }
        self.keeper = Some(keeper);
        Ok(saved.is_some())
    }

    fn save(&mut self) {
        let ops = self.ops_made();
        let Some(k) = &mut self.keeper else { return };
        if k.ready() && k.kept != ops {
            let keys: Vec<Key> = self.changed.iter().copied().collect();
            k.save(Moment { world: self.world.only(&keys), keys, ops });
        }
    }

    /// Saves what is not saved yet and waits until it is.
    pub fn save_now(&mut self) -> Result<(), String> {
        // One may be on its way, of the ground as it was a moment ago.
        for _ in 0..2 {
            if let Some(k) = &mut self.keeper {
                k.wait();
            }
            self.save();
        }
        match self.keeper.as_mut().and_then(Keeper::wait) {
            Some(Err(e)) => Err(e),
            _ => Ok(()),
        }
    }

    /// Changes the ground, for everybody.
    pub fn change(&mut self, op: Op) -> bool {
        let dirty = op.apply(&mut self.world);
        if dirty.is_empty() {
            return false;
        }
        self.changed.extend(dirty);
        self.ops.push_back(op);
        true
    }

    /// One step of the world: 60 a second.
    pub fn step(&mut self) {
        self.tick += 1;
        self.listen();
        let sids: Vec<u32> = self.players.keys().copied().collect();
        for sid in sids {
            self.move_player(sid);
        }
        self.slump();
        match self.keeper.as_mut().and_then(Keeper::news) {
            Some(Ok(bytes)) => self.news.push(format!("saved, {bytes} bytes")),
            Some(Err(e)) => self.news.push(e),
            None => {}
        }
        if self.tick % SAVE_EVERY == 0 {
            self.save();
        }
        let (tick, news) = (self.tick, &mut self.news);
        let behind = self.forgotten as usize + self.ops.len();
        self.players.retain(|_, p| {
            let gone = tick - p.heard > GONE_AFTER || behind - p.ops as usize > BEHIND_MOST;
            if gone {
                news.push(format!("player {} has gone quiet and is let go", p.id));
            }
            !gone
        });
        if self.tick % TELL_EVERY == 0 {
            self.tell();
            // What everybody has made is not kept.
            let least = self.players.values().map(|p| p.ops).min().unwrap_or(behind as u32);
            while self.forgotten < least {
                self.ops.pop_front();
                self.forgotten += 1;
            }
        }
    }

    fn listen(&mut self) {
        let mut buf = [0u8; 2048];
        let mut plain = Vec::new();
        // No more than this in a step, so a flood cannot stop the world.
        for _ in 0..4096 {
            // An error here is an earlier packet nobody was there to take, on some systems: the next may be good.
            let (n, addr) = match self.sock.recv_from(&mut buf) {
                Ok(v) => v,
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(_) => continue,
            };
            let SocketAddr::V4(addr) = addr else { continue };
            let pkt = &buf[..n];
            match pkt.first() {
                Some(&kind::HELLO) => {
                    if let Some(out) = self.keys.on_hello(&addr_bytes(addr.ip().octets(), addr.port()), pkt, self.tick / HZ) {
                        let _ = self.sock.send_to(&out, addr);
                    }
                }
                Some(&kind::CONNECT) => self.connect(addr, pkt),
                Some(&kind::DATA) => {
                    let Some(p) = data_sid(pkt).and_then(|sid| self.players.get_mut(&sid)) else { continue };
                    let Some(said) = p.session.open(pkt, &mut plain).and_then(FromClient::decode) else { continue };
                    p.addr = addr;
                    p.heard = self.tick;
                    self.heard(data_sid(pkt).unwrap(), said);
                }
                _ => {}
            }
        }
    }

    fn connect(&mut self, addr: SocketAddrV4, pkt: &[u8]) {
        let from = addr_bytes(addr.ip().octets(), addr.port());
        let Some(hdr) = self.keys.check_connect(&from, pkt, self.tick / HZ) else { return };
        // Asked again: the answer was lost.
        if let Some(p) = self.players.values().find(|p| p.client_pub == hdr.client_pub) {
            let _ = self.sock.send_to(&p.accept, addr);
            return;
        }
        let Some(open) = self.keys.open_connect(&hdr, pkt) else { return };
        let refuse = |why: u8| {
            let _ = self.sock.send_to(&[kind::REJECT, why], addr);
        };
        if open.defs_hash != self.hash {
            return refuse(reject::CONTENT_MISMATCH);
        }
        // Somebody new from the same address and port is the same program started again.
        self.players.retain(|_, p| p.addr != addr);
        if self.players.len() >= self.most {
            return refuse(reject::SERVER_FULL);
        }
        let sid = self.next_sid;
        self.next_sid += 1;
        let id = (1..).find(|i| self.players.values().all(|p| p.id != *i)).unwrap();
        let Some((accept, session)) = self.keys.accept(&open, sid, &id.to_le_bytes()) else { return };
        let _ = self.sock.send_to(&accept, addr);
        // The ground as it stands, made once for all who come before it next changes.
        let made = self.ops_made();
        let ground = match &self.ground {
            Some(g) if g.ops == made => g.clone(),
            _ => Arc::new(Ground { ops: made, bytes: self.world.changes_from(&self.base, self.changed.iter().copied()) }),
        };
        self.ground = Some(ground.clone());
        self.news.push(format!("player {id} joins; {} bytes of changed ground to send", ground.bytes.len()));
        // Side by side, not inside each other.
        let (x, y) = (self.start[0], self.start[1] + (id as f32 * 0.5).floor() * if id % 2 == 0 { 1.5 } else { -1.5 });
        let down = self.world.raycast([x, y, self.top - 1.0], [0.0, 0.0, -1.0], self.top).unwrap_or(0.0);
        self.players.insert(
            sid,
            Player {
                id,
                addr,
                client_pub: hdr.client_pub,
                accept,
                session,
                heard: self.tick,
                ops: ground.ops,
                sent: vec![0; ground.bytes.len().div_ceil(PIECE).max(1)],
                ground: Some(ground),
                pieces: 0,
                more: 0,
                flown: VecDeque::new(),
                ahead: 0,
                body: Body::at([x, y, self.top - 1.0 - down + 0.2]),
                waiting: VecDeque::new(),
                taken: 0,
                done: 0,
                allowed: 0.0,
                last: Input::default(),
                tool_wait: 0,
                bag: terrain::bag::starting(),
            },
        );
    }

    fn heard(&mut self, sid: u32, said: FromClient) {
        let made = self.ops_made();
        let p = self.players.get_mut(&sid).unwrap();
        match said {
            FromClient::Say { ops, pieces, more, first, inputs } => {
                if p.ground.is_some() {
                    if pieces > p.pieces || (pieces == p.pieces && more != p.more) {
                        (p.pieces, p.more) = (pieces, more);
                    }
                    if p.pieces as usize >= p.sent.len() {
                        p.ground = None;
                        self.news.push(format!("player {} is in the world", p.id));
                    }
                    return;
                }
                // Packets come out of order: only a later count is news, and none can be ahead of what was made.
                p.ops = p.ops.max(ops.min(made));
                for (k, i) in inputs.into_iter().enumerate() {
                    let n = first.wrapping_add(k as u32);
                    if n > p.taken && p.waiting.len() < WAITING_MOST {
                        p.taken = n;
                        p.waiting.push_back((n, i));
                    }
                }
            }
            FromClient::Bye => {
                self.news.push(format!("player {} leaves", p.id));
                self.players.remove(&sid);
            }
        }
    }

    fn move_player(&mut self, sid: u32) {
        let p = self.players.get_mut(&sid).unwrap();
        if p.ground.is_some() {
            return;
        }
        // A little over one a tick, so a clock a shade faster than ours never falls behind; a few saved up, for
        // inputs that come in a bunch.
        p.allowed = (p.allowed + 1.02).min(12.0);
        // One a tick, and quicker through any that have piled up.
        let n = if p.waiting.len() > 3 { 2 } else { 1 };
        for _ in 0..n {
            let p = self.players.get_mut(&sid).unwrap();
            let place = Place { world: &self.world, pool: Some(&self.pool), rocks: &[], top: self.top };
            if p.allowed < 1.0 {
                return;
            }
            let Some((n, i)) = p.waiting.pop_front() else {
                if self.tick - p.heard > IDLE_AFTER {
                    p.body.step(&place, &Wish { crouch: p.body.crouching, ..Default::default() }, DT);
                }
                return;
            };
            p.allowed -= 1.0;
            p.done = n;
            p.last = i;
            p.tool_wait = p.tool_wait.saturating_sub(1);
            p.body.step(&place, &i.wish(), DT);
            if p.tool_wait == 0 && i.has(key::DIG | key::FILL | key::SMOOTH | key::FLATTEN) {
                let body = p.body;
                let wait = self.tool(sid, &body, &i);
                self.players.get_mut(&sid).unwrap().tool_wait = wait;
            }
        }
    }

    /// Digs, fills or shapes the ground a player is looking at.
    fn tool(&mut self, sid: u32, body: &Body, i: &Input) -> u32 {
        let dir = look(yaw_of(i.yaw), pitch_of(i.pitch));
        let from = body.eye();
        let Some(t) = self.world.raycast(from, dir, REACH) else { return TOOL_EVERY };
        let on = |k: f32| [from[0] + dir[0] * k, from[1] + dir[1] * k, from[2] + dir[2] * k];
        let hit = on(t);
        let brush = (i.brush as f32 * 0.25).clamp(BRUSH.0, BRUSH.1);
        let material = i.material.min(terrain::demo::DIAMOND); // wood is carried, and not yet built with
        let has = self.players[&sid].bag[material as usize];
        let (op, loose) = if i.has(key::DIG) {
            (Op::edit(Kind::Dig, hit, brush, 0, 1.0), true)
        } else if i.has(key::FILL) {
            // Back from the surface a little, so the new ground stands on the old; and not over anybody.
            let at = on(t - brush * 0.4);
            let buried = |b: &Body| {
                let mid = [b.pos[0], b.pos[1], b.pos[2] + b.height() * 0.5];
                (0..3).map(|k| (mid[k] - at[k]).powi(2)).sum::<f32>().sqrt() <= brush + b.height() * 0.5 + RADIUS * 0.3
            };
            // Nor out of nothing: it is built with what they carry.
            if (has < 0.5 && !self.free) || self.players.values().any(|p| p.ground.is_none() && buried(&p.body)) {
                return TOOL_EVERY;
            }
            (Op::edit(Kind::Fill, at, brush, material, 1.0), true)
        } else if i.has(key::FLATTEN) {
            // Level with their own feet, so holding it while walking lays a path.
            (Op::edit(Kind::Flatten, [hit[0], hit[1], body.pos[2]], brush * 1.6, material, 0.6), false)
        } else {
            (Op::edit(Kind::Smooth, hit, brush * 1.5, 0, 0.8), false)
        };
        let size = self.land.across as f32 * terrain::CHUNK as f32 * self.land.voxel;
        let inside = (0..2).all(|k| op.at[k] >= 0.0 && op.at[k] <= size);
        let too_deep = i.has(key::DIG) && op.at[2] - op.radius < FLOOR;
        if !inside || too_deep || op.at[2] + op.radius > self.top + OVER_TOP {
            return TOOL_EVERY;
        }
        // What came out of the ground is theirs, and what went into it was.
        let before = self.world.tally(op.at, op.radius);
        let changed = self.change(op);
        if changed {
            let after = self.world.tally(op.at, op.radius);
            terrain::bag::carry(&mut self.players.get_mut(&sid).unwrap().bag, &before, &after);
        }
        if changed && loose {
            self.disturb(op.at, brush + 5.0);
        }
        // A blow of the pick takes as long as what it struck is hard.
        if i.has(key::DIG) {
            ((terrain::bag::effort(&before) / DT).round() as u32).max(TOOL_EVERY)
        } else {
            TOOL_EVERY
        }
    }

    /// Ground cut or heaped here may not stand as it was left: it slumps until it is at rest.
    fn disturb(&mut self, at: Vec3, radius: f32) {
        let near = |s: &&mut Site| (0..3).map(|k| (s.at[k] - at[k]).powi(2)).sum::<f32>() < 1.5 * 1.5;
        if let Some(s) = self.sites.iter_mut().find(near) {
            s.radius = s.radius.max(radius);
            s.calls = 0;
            return;
        }
        if self.sites.len() >= SITES_MOST {
            self.sites.remove(0);
        }
        self.sites.push(Site { at, radius, wait: 0, calls: 0 });
    }

    fn slump(&mut self) {
        let mut sites = std::mem::take(&mut self.sites);
        sites.retain_mut(|s| {
            s.wait = s.wait.saturating_sub(1);
            if s.wait > 0 {
                return true;
            }
            s.wait = SLUMP_EVERY;
            s.calls += 1;
            let op = Op { what: SLUMP, at: s.at, radius: s.radius, material: 0, much: SLUMP_ROUNDS };
            self.change(op) && s.calls <= SLUMP_CALLS
        });
        self.sites = sites;
    }

    fn tell(&mut self) {
        let everybody: Vec<Other> = self
            .players
            .values()
            .filter(|p| p.ground.is_none())
            .map(|p| Other {
                id: p.id,
                pos: p.body.pos,
                yaw: p.last.yaw,
                pitch: p.last.pitch,
                crouching: p.body.crouching,
                swimming: p.body.swimming,
                lamp: p.last.has(key::LAMP),
            })
            .collect();
        let mut out = Vec::new();
        for p in self.players.values_mut() {
            if let Some(g) = &p.ground {
                // The pieces they lack, each again if it has not been heard of for a while.
                let total = p.sent.len() as u32;
                let mut budget = 24;
                for piece in p.pieces..total.min(p.pieces + WINDOW) {
                    let held = piece > p.pieces && p.more >> (piece - p.pieces - 1) & 1 == 1;
                    let sent = &mut p.sent[piece as usize];
                    if held || budget == 0 || (*sent != 0 && self.tick - *sent < HZ / 4) {
                        continue;
                    }
                    *sent = self.tick;
                    budget -= 1;
                    let from = piece as usize * PIECE;
                    let bytes = g.bytes[from..(from + PIECE).min(g.bytes.len())].to_vec();
                    let m = FromServer::Ground { ops: g.ops, total: g.bytes.len() as u32, piece, bytes };
                    if p.session.seal(&m.encode(), &mut out) {
                        let _ = self.sock.send_to(&out, p.addr);
                    }
                }
                continue;
            }
            let mut others: Vec<Other> = everybody.iter().filter(|o| o.id != p.id).copied().collect();
            if others.len() > PEOPLE_MOST - 1 {
                // More than a packet has room for: the nearest, who are the ones to be seen.
                let far = |o: &Other| (0..3).map(|k| (o.pos[k] - p.body.pos[k]).powi(2)).sum::<f32>();
                others.select_nth_unstable_by(PEOPLE_MOST - 1, |a, b| far(a).total_cmp(&far(b)));
                others.truncate(PEOPLE_MOST - 1);
            }
            let room = FromServer::ops_room(others.len()) as u32;
            let made = self.forgotten + self.ops.len() as u32;
            p.ahead = p.ahead.max(p.ops);
            p.flown.retain(|f| f.0 + f.1 > p.ops);
            for nth in 0..STATES_MOST {
                // The oldest packet they lack, if it has had time to be heard of and has not been; else what
                // comes next, on ahead.
                let tick = self.tick;
                let first = match p.flown.iter_mut().find(|f| tick - f.2 >= AGAIN_AFTER) {
                    Some(f) => {
                        f.2 = tick;
                        Some((f.0.max(p.ops), f.0 + f.1))
                    }
                    _ if p.ahead < made && p.ahead - p.ops < AHEAD_MOST => {
                        let n = room.min(made - p.ahead);
                        p.flown.push_back((p.ahead, n, self.tick));
                        p.ahead += n;
                        Some((p.ahead - n, p.ahead))
                    }
                    _ => None,
                };
                let (first, end) = match first {
                    Some(r) => r,
                    None if nth == 0 => (p.ops, p.ops), // nothing new of the ground: where they and the others are
                    None => break,
                };
                let ops = self.ops.iter().skip((first - self.forgotten) as usize).take((end - first) as usize).copied().collect();
                let m = FromServer::State(State { tick: self.tick, done: p.done, body: p.body, first, ops, others: others.clone(), bag: p.bag.map(|n| n as u16) });
                if p.session.seal(&m.encode(), &mut out) {
                    let _ = self.sock.send_to(&out, p.addr);
                }
            }
        }
    }
}
