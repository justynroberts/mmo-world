//! What client and server say to each other, inside a session. Little endian throughout.

use proto::wire::{put_u16, put_u32, put_u8, Reader};
use std::f32::consts::{FRAC_PI_2, TAU};
use terrain::body::{Body, Climb, Wish};
use terrain::{Edit, Key, Kind, Vec3, World};

/// The largest message, sealed, that goes in one packet.
pub const MOST: usize = proto::wire::MAX_PACKET - proto::secure::DATA_OVERHEAD;

const SAY: u8 = 0x40;
const BYE: u8 = 0x41;
const STATE: u8 = 0x50;
// Who somebody is to look at. Both came after the rest, and an end that does not know them takes no notice.
const ME: u8 = 0x42;
const WHO: u8 = 0x51;
// Somebody's own face, a picture: sent up and handed on a piece at a time.
const PIC_UP: u8 = 0x43;
const PIC_ASK: u8 = 0x44;
/// Something said, for everybody to read: its number (one more than the last) and the words.
const TALK: u8 = 0x45;
const PIC_HAS: u8 = 0x52;
const PIC: u8 = 0x53;
/// The most a face's picture may be, in bytes, and the most of it in one packet.
pub const PIC_MOST: usize = 48_000;
pub const PIC_PIECE: usize = 900;
/// How many people one telling of who they are has room for: more go in another.
pub const WHO_MOST: usize = 16;

/// A number that stands for a picture: never 0, which is no picture.
pub fn pic_hash(bytes: &[u8]) -> u32 {
    bytes.iter().fold(0x811c_9dc5u32, |h, b| (h ^ *b as u32).wrapping_mul(0x0100_0193)).max(1)
}

pub mod key {
    pub const AHEAD: u16 = 1;
    pub const BACK: u16 = 2;
    pub const LEFT: u16 = 4;
    pub const RIGHT: u16 = 8;
    pub const JUMP: u16 = 16;
    pub const CROUCH: u16 = 32;
    pub const RUN: u16 = 64;
    pub const DIG: u16 = 128;
    pub const FILL: u16 = 256;
    pub const SMOOTH: u16 = 512;
    pub const FLATTEN: u16 = 1024;
    pub const LAMP: u16 = 2048;
    /// Makes a thing, the step this goes down: `Input::material` is then which recipe (`terrain::craft::RECIPES`).
    pub const MAKE: u16 = 4096;
    /// Trade with the trader, standing by: which trade (`terrain::craft::TRADES`) is in `material`.
    pub const TRADE: u16 = 8192;
    /// Blocks are laid an eighth of a turn round, for walls across the grid.
    pub const TURNED: u16 = 16384;
    /// Asks for a castle ahead (`terrain::castle`): the server lays it, a few blocks a step.
    pub const CASTLE: u16 = 32768;
}

/// One step's keys and looking, in the few bytes they travel in.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Input {
    pub keys: u16,
    pub yaw: u16,
    pub pitch: i16,
    /// The brush's radius in quarter units.
    pub brush: u8,
    pub material: u8,
    /// What they are doing to be seen (a nod, a dance: `terrain_figure.gd` `EMOTES`, from 1), 0 for nothing.
    pub emote: u8,
}

pub fn pack_yaw(yaw: f32) -> u16 {
    (yaw.rem_euclid(TAU) / TAU * 65536.0) as u32 as u16
}
pub fn yaw_of(v: u16) -> f32 {
    v as f32 / 65536.0 * TAU
}
pub fn pack_pitch(pitch: f32) -> i16 {
    (pitch.clamp(-FRAC_PI_2, FRAC_PI_2) / FRAC_PI_2 * 32767.0) as i16
}
pub fn pitch_of(v: i16) -> f32 {
    v.max(-32767) as f32 / 32767.0 * FRAC_PI_2
}

impl Input {
    pub fn has(&self, k: u16) -> bool {
        self.keys & k != 0
    }
    pub fn wish(&self) -> Wish {
        let way = |on: u16, back: u16| self.has(on) as i32 as f32 - self.has(back) as i32 as f32;
        Wish {
            ahead: way(key::AHEAD, key::BACK),
            side: way(key::RIGHT, key::LEFT),
            jump: self.has(key::JUMP),
            crouch: self.has(key::CROUCH),
            run: self.has(key::RUN),
            yaw: yaw_of(self.yaw),
            pitch: pitch_of(self.pitch),
        }
    }
    fn put(&self, b: &mut Vec<u8>) {
        put_u16(b, self.keys);
        put_u16(b, self.yaw);
        put_u16(b, self.pitch as u16);
        put_u8(b, self.brush);
        put_u8(b, self.material);
        put_u8(b, self.emote);
    }
    fn read(r: &mut Reader) -> Option<Input> {
        Some(Input { keys: r.u16()?, yaw: r.u16()?, pitch: r.u16()? as i16, brush: r.u8()?, material: r.u8()?, emote: r.u8()? })
    }
}

fn put_f32(b: &mut Vec<u8>, v: f32) {
    put_u32(b, v.to_bits());
}
/// A number, and never one that is not: those spread through everything they touch.
fn f32_of(r: &mut Reader) -> Option<f32> {
    Some(f32::from_bits(r.u32()?)).filter(|v| v.is_finite())
}
fn put_vec(b: &mut Vec<u8>, v: Vec3) {
    v.into_iter().for_each(|k| put_f32(b, k));
}
fn vec_of(r: &mut Reader) -> Option<Vec3> {
    Some([f32_of(r)?, f32_of(r)?, f32_of(r)?])
}

/// One change to the ground. The server makes it from what is written here too, so nothing is rounded for some
/// and not for others.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Op {
    /// 0 dig, 1 fill, 2 paint, 3 smooth, 4 flatten, 5 let loose ground slump.
    pub what: u8,
    pub at: Vec3,
    pub radius: f32,
    pub material: u8,
    /// Strength in 255ths; for slumping, how many rounds.
    pub much: u8,
}

pub const SLUMP: u8 = 5;
/// A tree comes down: `at` is its foot, `radius` 1 and the way it falls (an angle from x toward y, 0 to a whole
/// turn), `material` 1 if it went roots and all and left no stump.
pub const FELL: u8 = 6;
/// A block is laid: `at` its middle, `radius` from there to each face.
pub const BLOCK: u8 = 7;
/// What is built and no longer held up comes down (`terrain::support`): looked for `radius` to each side of `at`.
pub const FALL: u8 = 8;
const KINDS: [Kind; 5] = [Kind::Dig, Kind::Fill, Kind::Paint, Kind::Smooth, Kind::Flatten];
pub const OP_BYTES: usize = 19;

impl Op {
    pub fn edit(kind: Kind, at: Vec3, radius: f32, material: u8, strength: f32) -> Op {
        let what = KINDS.iter().position(|k| *k == kind).unwrap() as u8;
        Op { what, at, radius, material, much: (strength * 255.0).round() as u8 }
    }
    pub fn fell(foot: Vec3, way: f32, roots: bool) -> Op {
        Op { what: FELL, at: foot, radius: 1.0 + way.rem_euclid(TAU), material: roots as u8, much: 0 }
    }
    pub fn fall(at: Vec3) -> Op {
        Op { what: FALL, at, radius: terrain::support::REACH, material: 0, much: 0 }
    }
    pub fn block(at: Vec3, half: f32, material: u8, turned: bool) -> Op {
        Op { what: BLOCK, at, radius: half, material, much: if turned { 128 } else { 255 } }
    }
    /// How far from `at` it can touch the ground.
    pub fn reach(&self) -> f32 {
        if self.what == BLOCK { self.radius * 1.75 } else { self.radius }
    }
    /// Which way a felled tree falls.
    pub fn way(&self) -> f32 {
        self.radius - 1.0
    }
    /// Does it to the ground; the chunks to mesh again. In a country the ground it touches is first held as it
    /// really is there (`World::realise`), so that it is the same change whoever makes it.
    pub fn apply(&self, w: &mut World) -> Vec<Key> {
        if self.what == FELL {
            return Vec::new();
        }
        if self.what == FALL {
            // (All of the box it looks through, which is taller than it is wide about where it was dug.)
            let (up, down) = (terrain::support::UP, terrain::support::DOWN);
            w.realise([self.at[0], self.at[1], self.at[2] + (up - down) * 0.5], self.radius.max((up + down) * 0.5));
            return w.fall(self.at, self.radius);
        }
        w.realise(self.at, self.reach());
        if self.what == BLOCK {
            return w.apply(&Edit::block(self.at, self.radius, self.material, self.much == 128));
        }
        match KINDS.get(self.what as usize) {
            Some(&kind) => w.apply(&Edit { kind, center: self.at, radius: self.radius, material: self.material, strength: self.much as f32 / 255.0 }),
            None => w.settle(self.at, self.radius, self.much as u32, &terrain::demo::repose),
        }
    }
    fn put(&self, b: &mut Vec<u8>) {
        put_u8(b, self.what);
        put_vec(b, self.at);
        put_f32(b, self.radius);
        put_u8(b, self.material);
        put_u8(b, self.much);
    }
    fn read(r: &mut Reader) -> Option<Op> {
        let op = Op { what: r.u8()?, at: vec_of(r)?, radius: f32_of(r)?, material: r.u8()?, much: r.u8()? };
        (op.what <= FALL && op.radius > 0.0 && op.radius < 32.0 && op.at.iter().all(|v| v.abs() < 1e6)).then_some(op)
    }
}

/// How many steps' inputs one packet carries at most: this many can be lost in a row and none is missed.
/// With `key::MAKE`, a `material` from here up asks for a thing to wear (`terrain::craft::WEARS`), not a recipe.
pub const WEAR: u8 = 100;
pub const INPUTS_MOST: usize = 20;

/// What has been done to the ground near somebody comes to them as one run of bytes, in order, each part of it
/// sent again until it is known to have arrived. It is made of these, one after another: a change (`OP`, then
/// the change), a chunk as it now stands (`CHUNK`, its key, how many bytes, and those as `World::changes_from`
/// makes them: what differs from the ground as it was made, so none at all for a chunk put back as it was), and
/// a tree that is down (`FELLED`, its number, and 1 for a stump left or 2 for none).
pub mod frame {
    pub const OP: u8 = 1;
    pub const CHUNK: u8 = 2;
    pub const FELLED: u8 = 3;
    /// What they have made and know (`terrain::craft::Kit::bytes`), whenever it changes.
    pub const KIT: u8 = 4;
    pub const SAID: u8 = 5;
}

#[derive(Clone, Debug, PartialEq)]
pub enum Frame {
    Op(Op),
    Chunk(Key, Vec<u8>),
    Felled(u32, u8),
    Kit(terrain::craft::Kit),
    /// Somebody said something: who, and what.
    Said(u16, String),
}

/// No chunk's changes are longer than this: every sample of it, and the runs.
const CHUNK_MOST: usize = 4 * terrain::chunk::VOLUME;

impl Frame {
    pub fn put(&self, b: &mut Vec<u8>) {
        match self {
            Frame::Op(op) => {
                put_u8(b, frame::OP);
                op.put(b);
            }
            Frame::Chunk(key, bytes) => {
                put_u8(b, frame::CHUNK);
                [key.0, key.1, key.2].into_iter().for_each(|k| put_u32(b, k as u32));
                put_u32(b, bytes.len() as u32);
                b.extend_from_slice(bytes);
            }
            Frame::Felled(id, how) => {
                put_u8(b, frame::FELLED);
                put_u32(b, *id);
                put_u8(b, *how);
            }
            Frame::Kit(kit) => {
                put_u8(b, frame::KIT);
                b.extend_from_slice(&kit.bytes());
            }
            Frame::Said(id, words) => {
                let words = tidy_talk(words);
                put_u8(b, frame::SAID);
                put_u16(b, *id);
                put_u8(b, words.len() as u8);
                b.extend_from_slice(words.as_bytes());
            }
        }
    }

    /// The frame at the start of `bytes` and how long it is; `Ok(None)` if not all of it is there yet, `Err` if
    /// it is not a frame at all.
    pub fn take(bytes: &[u8]) -> Result<Option<(Frame, usize)>, ()> {
        let Some(&tag) = bytes.first() else { return Ok(None) };
        let rest = &bytes[1..];
        match tag {
            frame::OP => {
                if rest.len() < OP_BYTES {
                    return Ok(None);
                }
                Op::read(&mut Reader::new(&rest[..OP_BYTES])).map(|op| Some((Frame::Op(op), 1 + OP_BYTES))).ok_or(())
            }
            frame::CHUNK => {
                if rest.len() < 16 {
                    return Ok(None);
                }
                let n = |i: usize| u32::from_le_bytes(rest[i * 4..i * 4 + 4].try_into().unwrap());
                let long = n(3) as usize;
                if long > CHUNK_MOST {
                    return Err(());
                }
                if rest.len() < 16 + long {
                    return Ok(None);
                }
                Ok(Some((Frame::Chunk((n(0) as i32, n(1) as i32, n(2) as i32), rest[16..16 + long].to_vec()), 17 + long)))
            }
            frame::FELLED => {
                if rest.len() < 5 {
                    return Ok(None);
                }
                Ok(Some((Frame::Felled(u32::from_le_bytes(rest[..4].try_into().unwrap()), rest[4]), 6)))
            }
            frame::KIT => {
                const LONG: usize = terrain::craft::Kit::BYTES;
                if rest.len() < LONG {
                    return Ok(None);
                }
                terrain::craft::Kit::from_bytes(&rest[..LONG]).map(|k| Some((Frame::Kit(k), 1 + LONG))).ok_or(())
            }
            frame::SAID => {
                if rest.len() < 3 || rest.len() < 3 + rest[2] as usize {
                    return Ok(None);
                }
                let long = rest[2] as usize;
                if long > TALK_MOST {
                    return Err(());
                }
                let words = String::from_utf8(rest[3..3 + long].to_vec()).map_err(|_| ())?;
                Ok(Some((Frame::Said(u16::from_le_bytes([rest[0], rest[1]]), tidy_talk(&words)), 4 + long)))
            }
            _ => Err(()),
        }
    }
}

/// The longest name, in bytes, and how many bytes say what somebody looks like (one number, a digit for each
/// thing chosen: what each means is the game's affair, `terrain_figure.gd`).
pub const NAME_MOST: usize = 20;
/// The longest thing said, in bytes.
pub const TALK_MOST: usize = 160;

/// What is said, fit to show: nothing unprintable, no space at either end, no longer than `TALK_MOST`.
pub fn tidy_talk(words: &str) -> String {
    let mut out = String::new();
    for c in words.trim().chars().filter(|c| !c.is_control()) {
        if out.len() + c.len_utf8() > TALK_MOST {
            break;
        }
        out.push(c);
    }
    out.trim().to_string()
}
pub const LOOK: usize = 8;

/// A name fit to show over a head: nothing unprintable, no space at either end, no longer than `NAME_MOST`.
pub fn tidy_name(name: &str) -> String {
    let mut out = String::new();
    for c in name.trim().chars().filter(|c| !c.is_control()) {
        if out.len() + c.len_utf8() > NAME_MOST {
            break;
        }
        out.push(c);
    }
    out.trim().to_string()
}

/// What somebody is called and looks like, as they chose. No name is nobody's: the game makes one up.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Face {
    pub name: String,
    pub look: [u8; LOOK],
    /// Their own face, if they wear one: `pic_hash` of its picture (0: none). The picture itself is asked for.
    pub pic: u32,
}

impl Face {
    fn put(&self, b: &mut Vec<u8>) {
        b.extend_from_slice(&self.look);
        put_u32(b, self.pic);
        let name = tidy_name(&self.name);
        put_u8(b, name.len() as u8);
        b.extend_from_slice(name.as_bytes());
    }
    fn read(r: &mut Reader) -> Option<Face> {
        let mut look = [0u8; LOOK];
        for l in &mut look {
            *l = r.u8()?;
        }
        let pic = r.u32()?;
        let n = r.u8()? as usize;
        if n > NAME_MOST {
            return None;
        }
        let bytes = (0..n).map(|_| r.u8()).collect::<Option<Vec<u8>>>()?;
        let name = String::from_utf8(bytes).ok()?;
        Some(Face { name: tidy_name(&name), look, pic })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum FromClient {
    /// How much of what was done to the ground they have, all of it up to there, and where the next of it that
    /// has come begins (`have` again if none has: between the two is what was lost); and the inputs not yet
    /// known to have been taken, `first` the number of the first.
    Say {
        have: u32,
        next: u32,
        first: u32,
        inputs: Vec<Input>,
    },
    Bye,
    /// Who they are to look at. Said again every so often: one may be lost, and they may change their mind.
    Me(Face),
    /// A piece of the picture of their own face: of the picture `hash` stands for, `total` bytes long, the
    /// bytes from `at`. Sent on from where the server says it has it to (`FromServer::PicHas`).
    PicUp { hash: u32, total: u16, at: u16, data: Vec<u8> },
    /// Asks for somebody's picture (the one `hash` stands for), from `at`.
    PicAsk { id: u16, hash: u32, at: u16 },
    /// Something said. Sent a few times over, in case one is lost: `n` tells the server which it has had.
    Talk { n: u32, words: String },
}

fn piece(r: &mut Reader) -> Option<Vec<u8>> {
    let n = r.u16()? as usize;
    if n > PIC_PIECE {
        return None;
    }
    (0..n).map(|_| r.u8()).collect()
}

impl FromClient {
    pub fn encode(&self) -> Vec<u8> {
        let mut b = Vec::new();
        match self {
            FromClient::Say { have, next, first, inputs } => {
                put_u8(&mut b, SAY);
                put_u32(&mut b, *have);
                put_u32(&mut b, *next);
                put_u32(&mut b, *first);
                put_u8(&mut b, inputs.len() as u8);
                inputs.iter().for_each(|i| i.put(&mut b));
            }
            FromClient::Bye => put_u8(&mut b, BYE),
            FromClient::Me(f) => {
                put_u8(&mut b, ME);
                f.put(&mut b);
            }
            FromClient::PicUp { hash, total, at, data } => {
                put_u8(&mut b, PIC_UP);
                put_u32(&mut b, *hash);
                put_u16(&mut b, *total);
                put_u16(&mut b, *at);
                put_u16(&mut b, data.len() as u16);
                b.extend_from_slice(data);
            }
            FromClient::PicAsk { id, hash, at } => {
                put_u8(&mut b, PIC_ASK);
                put_u16(&mut b, *id);
                put_u32(&mut b, *hash);
                put_u16(&mut b, *at);
            }
            FromClient::Talk { n, words } => {
                let words = tidy_talk(words);
                put_u8(&mut b, TALK);
                put_u32(&mut b, *n);
                put_u8(&mut b, words.len() as u8);
                b.extend_from_slice(words.as_bytes());
            }
        }
        b
    }
    pub fn decode(bytes: &[u8]) -> Option<FromClient> {
        let mut r = Reader::new(bytes);
        match r.u8()? {
            SAY => {
                let (have, next, first, n) = (r.u32()?, r.u32()?, r.u32()?, r.u8()? as usize);
                if n > INPUTS_MOST {
                    return None;
                }
                let inputs = (0..n).map(|_| Input::read(&mut r)).collect::<Option<Vec<_>>>()?;
                Some(FromClient::Say { have, next, first, inputs })
            }
            BYE => Some(FromClient::Bye),
            ME => Face::read(&mut r).map(FromClient::Me),
            PIC_UP => Some(FromClient::PicUp { hash: r.u32()?, total: r.u16()?, at: r.u16()?, data: piece(&mut r)? }),
            PIC_ASK => Some(FromClient::PicAsk { id: r.u16()?, hash: r.u32()?, at: r.u16()? }),
            TALK => {
                let (n, long) = (r.u32()?, r.u8()? as usize);
                if long > TALK_MOST {
                    return None;
                }
                let bytes = (0..long).map(|_| r.u8()).collect::<Option<Vec<u8>>>()?;
                Some(FromClient::Talk { n, words: tidy_talk(&String::from_utf8(bytes).ok()?) })
            }
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Other {
    pub id: u16,
    pub pos: Vec3,
    pub yaw: u16,
    pub pitch: i16,
    pub crouching: bool,
    pub swimming: bool,
    pub lamp: bool,
    /// What they are doing to be seen (`Input::emote`).
    pub emote: u8,
}

const OTHER_BYTES: usize = 20;
/// The most people in one world for now: everybody is told of everybody, in one packet.
pub const PEOPLE_MOST: usize = 32;

/// Where somebody is and who is near, with the next part of what was done to the ground near them: `bytes` of
/// it from `at`. Until they have it all as far as `ready` they are not in the world yet.
#[derive(Clone, Debug, PartialEq)]
pub struct State {
    pub tick: u32,
    pub done: u32,
    pub body: Body,
    pub ready: u32,
    pub at: u32,
    pub bytes: Vec<u8>,
    pub others: Vec<Other>,
    pub bag: [u16; BAG],
    /// How they are, of a hundred: none is fallen, and lying where they fell until they wake where they began.
    pub health: u8,
}

pub const BAG: usize = terrain::demo::MATERIALS;

#[derive(Clone, Debug, PartialEq)]
pub enum FromServer {
    State(State),
    /// Who the others are to look at, by their number, and what of the things to wear is theirs (`Kit::owns`: what
    /// they say they have on and do not own is not drawn). Told every so often, apart from where they are.
    Who(Vec<(u16, Face, u32)>),
    /// How much of the picture they are sending up has come, all of it up to there.
    PicHas { hash: u32, have: u16 },
    /// A piece of somebody's picture, as asked for.
    Pic { id: u16, hash: u32, total: u16, at: u16, data: Vec<u8> },
}

fn flags(on: [bool; 4]) -> u8 {
    on.iter().enumerate().map(|(i, b)| (*b as u8) << i).sum()
}

impl FromServer {
    /// How many bytes of the ground's changes fit beside that many other people.
    pub fn room(others: usize) -> usize {
        MOST - (9 + 25 + 28 + 11 + BAG * 2 + 1) - others * OTHER_BYTES
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut b = Vec::new();
        match self {
            FromServer::State(s) => {
                put_u8(&mut b, STATE);
                put_u32(&mut b, s.tick);
                put_u32(&mut b, s.done);
                put_u8(&mut b, flags([s.body.on_ground, s.body.crouching, s.body.swimming, s.body.climb.is_some()]));
                put_vec(&mut b, s.body.pos);
                put_vec(&mut b, s.body.vel);
                if let Some(c) = s.body.climb {
                    put_vec(&mut b, c.from);
                    put_vec(&mut b, c.to);
                    put_f32(&mut b, c.t);
                }
                s.bag.iter().for_each(|n| put_u16(&mut b, *n));
                put_u8(&mut b, s.health);
                put_u32(&mut b, s.ready);
                put_u32(&mut b, s.at);
                put_u16(&mut b, s.bytes.len() as u16);
                b.extend_from_slice(&s.bytes);
                put_u8(&mut b, s.others.len() as u8);
                for o in &s.others {
                    put_u16(&mut b, o.id);
                    put_vec(&mut b, o.pos);
                    put_u16(&mut b, o.yaw);
                    put_u16(&mut b, o.pitch as u16);
                    put_u8(&mut b, flags([o.crouching, o.swimming, o.lamp, false]));
                    put_u8(&mut b, o.emote);
                }
            }
            FromServer::Who(all) => {
                put_u8(&mut b, WHO);
                put_u8(&mut b, all.len() as u8);
                for (id, f, owns) in all {
                    put_u16(&mut b, *id);
                    put_u32(&mut b, *owns);
                    f.put(&mut b);
                }
            }
            FromServer::PicHas { hash, have } => {
                put_u8(&mut b, PIC_HAS);
                put_u32(&mut b, *hash);
                put_u16(&mut b, *have);
            }
            FromServer::Pic { id, hash, total, at, data } => {
                put_u8(&mut b, PIC);
                put_u16(&mut b, *id);
                put_u32(&mut b, *hash);
                put_u16(&mut b, *total);
                put_u16(&mut b, *at);
                put_u16(&mut b, data.len() as u16);
                b.extend_from_slice(data);
            }
        }
        debug_assert!(b.len() <= MOST, "{} bytes", b.len());
        b
    }

    pub fn decode(bytes: &[u8]) -> Option<FromServer> {
        let mut r = Reader::new(bytes);
        match r.u8()? {
            STATE => {
                let (tick, done, f) = (r.u32()?, r.u32()?, r.u8()?);
                let (pos, vel) = (vec_of(&mut r)?, vec_of(&mut r)?);
                let climb = if f & 8 != 0 { Some(Climb { from: vec_of(&mut r)?, to: vec_of(&mut r)?, t: f32_of(&mut r)? }) } else { None };
                let body = Body { pos, vel, on_ground: f & 1 != 0, crouching: f & 2 != 0, swimming: f & 4 != 0, climb };
                let mut bag = [0u16; BAG];
                for n in &mut bag {
                    *n = r.u16()?;
                }
                let health = r.u8()?;
                let (ready, at, n) = (r.u32()?, r.u32()?, r.u16()? as usize);
                let stream = (0..n).map(|_| r.u8()).collect::<Option<Vec<u8>>>()?;
                let n = r.u8()?;
                let mut others = Vec::new();
                for _ in 0..n {
                    let (id, pos, yaw, pitch, f, emote) = (r.u16()?, vec_of(&mut r)?, r.u16()?, r.u16()? as i16, r.u8()?, r.u8()?);
                    others.push(Other { id, pos, yaw, pitch, crouching: f & 1 != 0, swimming: f & 2 != 0, lamp: f & 4 != 0, emote });
                }
                Some(FromServer::State(State { tick, done, body, ready, at, bytes: stream, others, bag, health }))
            }
            PIC_HAS => Some(FromServer::PicHas { hash: r.u32()?, have: r.u16()? }),
            PIC => Some(FromServer::Pic { id: r.u16()?, hash: r.u32()?, total: r.u16()?, at: r.u16()?, data: piece(&mut r)? }),
            WHO => {
                let n = r.u8()? as usize;
                (0..n).map(|_| Some((r.u16()?, r.u32()?, Face::read(&mut r)?)).map(|(id, owns, f)| (id, f, owns))).collect::<Option<Vec<_>>>().map(FromServer::Who)
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_fullest_state_fits_a_packet_and_comes_back_as_it_was() {
        let others = vec![Other { id: 9, pos: [1.5, -2.0, 3.25], yaw: 40000, pitch: -900, crouching: true, swimming: false, lamp: true, emote: 41 }; PEOPLE_MOST - 1];
        let room = FromServer::room(others.len());
        assert!(room > 10 * OP_BYTES);
        let body = Body { pos: [1.0, 2.0, 3.0], vel: [0.5, 0.0, -2.0], on_ground: true, climb: Some(Climb { from: [0.0; 3], to: [1.0; 3], t: 0.5 }), ..Default::default() };
        let s = FromServer::State(State { tick: 7, done: 6, body, ready: 99, at: 12, bytes: vec![7; room], others, bag: [65535; BAG], health: 77 });
        let bytes = s.encode();
        assert!(bytes.len() <= MOST);
        assert_eq!(FromServer::decode(&bytes), Some(s));
        for cut in 0..bytes.len() {
            assert_eq!(FromServer::decode(&bytes[..cut]), None, "cut at {cut}");
        }
    }

    #[test]
    fn who_everybody_is_fits_a_packet_and_a_name_is_made_fit_to_show() {
        let long = Face { name: "W".repeat(NAME_MOST), look: [1, 2, 3, 4, 5, 6, 7, 8], pic: 0xdead_beef };
        let talk = FromClient::Talk { n: 9, words: "anybody seen any bronze? é".into() };
        assert_eq!(FromClient::decode(&talk.encode()), Some(talk));
        let wordy = FromClient::Talk { n: 1, words: "x".repeat(400) };
        assert_eq!(FromClient::decode(&wordy.encode()), Some(FromClient::Talk { n: 1, words: "x".repeat(TALK_MOST) }));
        let mut said = Vec::new();
        Frame::Said(3, "  over here\n ".into()).put(&mut said);
        assert_eq!(Frame::take(&said), Ok(Some((Frame::Said(3, "over here".into()), said.len()))));
        assert_eq!(Frame::take(&said[..said.len() - 1]), Ok(None));
        let up = FromClient::PicUp { hash: 7, total: 2000, at: 900, data: vec![3; PIC_PIECE] };
        assert_eq!(FromClient::decode(&up.encode()), Some(up));
        let down = FromServer::Pic { id: 4, hash: 7, total: 2000, at: 900, data: vec![3; PIC_PIECE] };
        assert!(down.encode().len() <= MOST);
        assert_eq!(FromServer::decode(&down.encode()), Some(down));
        let all = FromServer::Who(vec![(7, long.clone(), 0x01ff_ffff); WHO_MOST]);
        let bytes = all.encode();
        assert!(bytes.len() <= MOST);
        assert_eq!(FromServer::decode(&bytes), Some(all));
        assert_eq!(FromClient::decode(&FromClient::Me(long.clone()).encode()), Some(FromClient::Me(long)));
        assert_eq!(tidy_name("  Nia\n\u{7} of the  hill and far beyond it "), "Nia of the  hill and");
        assert_eq!(tidy_name("éééééééééééé"), "éééééééééé"); // cut between letters, never through one
        let odd = FromClient::Me(Face { name: " x\ty ".into(), look: [0; LOOK], pic: 0 });
        assert_eq!(FromClient::decode(&odd.encode()), Some(FromClient::Me(Face { name: "xy".into(), look: [0; LOOK], pic: 0 })));
    }

    #[test]
    fn what_a_client_says_comes_back_as_it_was() {
        let i = Input { keys: key::AHEAD | key::DIG, yaw: pack_yaw(-1.0), pitch: pack_pitch(0.7), brush: 6, material: 1, emote: 3 };
        assert!((yaw_of(i.yaw) - (TAU - 1.0)).abs() < 1e-3 && (pitch_of(i.pitch) - 0.7).abs() < 1e-3);
        let s = FromClient::Say { have: 4, next: 9, first: 100, inputs: vec![i; INPUTS_MOST] };
        assert_eq!(FromClient::decode(&s.encode()), Some(s.clone()));
        let mut too_many = s.encode();
        too_many[13] = 200;
        assert_eq!(FromClient::decode(&too_many), None);
        // A number that is not one is not let in.
        let mut op = Vec::new();
        Op { what: 0, at: [f32::NAN, 0.0, 0.0], radius: 1.0, material: 0, much: 255 }.put(&mut op);
        assert_eq!(Op::read(&mut Reader::new(&op)), None);
    }

    #[test]
    fn what_was_done_to_the_ground_comes_out_of_its_bytes_whole_or_not_at_all() {
        let frames = [
            Frame::Op(Op::edit(Kind::Dig, [4.0, 5.0, 6.5], 2.25, 0, 1.0)),
            Frame::Chunk((3, -4, 5), vec![1, 2, 3, 4, 5]),
            Frame::Chunk((0, 0, 0), Vec::new()),
            Frame::Felled(0xdead_beef, 2),
            Frame::Kit(terrain::craft::Kit { made: [1, 2, 500, 9, 0, 7, 3], known: 5, ever: 0x803, owns: 0x0100_2001, skill: [40, 0, 8400, 7] }),
            Frame::Op(Op::fell([1.0, 2.0, 3.0], 4.0, true)),
        ];
        let mut bytes = Vec::new();
        frames.iter().for_each(|f| f.put(&mut bytes));
        let mut at = 0;
        for f in &frames {
            // Short of its end it is not there yet, and is never taken for something else.
            let (got, long) = Frame::take(&bytes[at..]).unwrap().unwrap();
            for cut in at..at + long {
                assert_eq!(Frame::take(&bytes[at..cut]), Ok(None));
            }
            assert_eq!(&got, f);
            at += long;
        }
        assert_eq!(at, bytes.len());
        assert_eq!(Frame::take(&[9, 9, 9]), Err(()));
    }
}
