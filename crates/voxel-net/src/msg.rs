//! What client and server say to each other, inside a session. Little endian throughout.

use proto::wire::{put_u16, put_u32, put_u64, put_u8, Reader};
use std::f32::consts::{FRAC_PI_2, TAU};
use terrain::body::{Body, Climb, Wish};
use terrain::{Edit, Key, Kind, Vec3, World};

/// The largest message, sealed, that goes in one packet.
pub const MOST: usize = proto::wire::MAX_PACKET - proto::secure::DATA_OVERHEAD;

const SAY: u8 = 0x40;
const BYE: u8 = 0x41;
const STATE: u8 = 0x50;
const GROUND: u8 = 0x51;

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
    }
    fn read(r: &mut Reader) -> Option<Input> {
        Some(Input { keys: r.u16()?, yaw: r.u16()?, pitch: r.u16()? as i16, brush: r.u8()?, material: r.u8()? })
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
const KINDS: [Kind; 5] = [Kind::Dig, Kind::Fill, Kind::Paint, Kind::Smooth, Kind::Flatten];
const OP_BYTES: usize = 19;

impl Op {
    pub fn edit(kind: Kind, at: Vec3, radius: f32, material: u8, strength: f32) -> Op {
        let what = KINDS.iter().position(|k| *k == kind).unwrap() as u8;
        Op { what, at, radius, material, much: (strength * 255.0).round() as u8 }
    }
    /// Makes the change. Returns the chunks to mesh again.
    pub fn apply(&self, w: &mut World) -> Vec<Key> {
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
        (op.what <= SLUMP && op.radius > 0.0 && op.radius < 32.0 && op.at.iter().all(|v| v.abs() < 1e6)).then_some(op)
    }
}

/// How many steps' inputs one packet carries at most: this many can be lost in a row and none is missed.
pub const INPUTS_MOST: usize = 20;
/// Bytes of the ground's state to a packet, and how many packets may be on the way at once.
pub const PIECE: usize = 1100;
pub const WINDOW: u32 = 64;

#[derive(Clone, Debug, PartialEq)]
pub enum FromClient {
    Say {
        /// Changes to the ground made so far, counted from the server's first.
        ops: u32,
        /// Pieces of the ground's state held: all before `pieces`, and bit k of `more` for piece `pieces + 1 + k`.
        pieces: u32,
        more: u64,
        /// The number of the first of `inputs`; the rest follow on.
        first: u32,
        inputs: Vec<Input>,
    },
    Bye,
}

impl FromClient {
    pub fn encode(&self) -> Vec<u8> {
        let mut b = Vec::new();
        match self {
            FromClient::Say { ops, pieces, more, first, inputs } => {
                put_u8(&mut b, SAY);
                put_u32(&mut b, *ops);
                put_u32(&mut b, *pieces);
                put_u64(&mut b, *more);
                put_u32(&mut b, *first);
                put_u8(&mut b, inputs.len() as u8);
                inputs.iter().for_each(|i| i.put(&mut b));
            }
            FromClient::Bye => put_u8(&mut b, BYE),
        }
        b
    }
    pub fn decode(bytes: &[u8]) -> Option<FromClient> {
        let mut r = Reader::new(bytes);
        match r.u8()? {
            SAY => {
                let (ops, pieces, more, first, n) = (r.u32()?, r.u32()?, r.u64()?, r.u32()?, r.u8()? as usize);
                if n > INPUTS_MOST {
                    return None;
                }
                let inputs = (0..n).map(|_| Input::read(&mut r)).collect::<Option<Vec<_>>>()?;
                Some(FromClient::Say { ops, pieces, more, first, inputs })
            }
            BYE => Some(FromClient::Bye),
            _ => None,
        }
    }
}

/// Somebody else, as they are shown.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Other {
    pub id: u16,
    pub pos: Vec3,
    pub yaw: u16,
    pub pitch: i16,
    pub crouching: bool,
    pub swimming: bool,
    pub lamp: bool,
}

const OTHER_BYTES: usize = 19;
/// The most people in one world for now: everybody is told of everybody, in one packet.
pub const PEOPLE_MOST: usize = 32;

#[derive(Clone, Debug, PartialEq)]
pub struct State {
    pub tick: u32,
    /// The last of this client's inputs the body has been stepped by.
    pub done: u32,
    pub body: Body,
    /// The number of the first of `ops`; the rest follow on.
    pub first: u32,
    pub ops: Vec<Op>,
    pub others: Vec<Other>,
    /// What this player carries of each material, in whole cubic units.
    pub bag: [u16; BAG],
}

/// How many materials a bag has room for.
pub const BAG: usize = terrain::demo::MATERIALS;

#[derive(Clone, Debug, PartialEq)]
pub enum FromServer {
    State(State),
    /// Part of what has been done to the ground before this client came: all changes before `ops`.
    Ground { ops: u32, total: u32, piece: u32, bytes: Vec<u8> },
}

fn flags(on: [bool; 4]) -> u8 {
    on.iter().enumerate().map(|(i, b)| (*b as u8) << i).sum()
}

impl FromServer {
    /// How many changes to the ground fit in a state beside this many other people.
    pub fn ops_room(others: usize) -> usize {
        // The longest head, a body climbing, and the two counts.
        (MOST - (9 + 25 + 28 + 6 + BAG * 2) - others * OTHER_BYTES) / OP_BYTES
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
                put_u32(&mut b, s.first);
                put_u8(&mut b, s.ops.len() as u8);
                s.ops.iter().for_each(|o| o.put(&mut b));
                put_u8(&mut b, s.others.len() as u8);
                for o in &s.others {
                    put_u16(&mut b, o.id);
                    put_vec(&mut b, o.pos);
                    put_u16(&mut b, o.yaw);
                    put_u16(&mut b, o.pitch as u16);
                    put_u8(&mut b, flags([o.crouching, o.swimming, o.lamp, false]));
                }
            }
            FromServer::Ground { ops, total, piece, bytes } => {
                put_u8(&mut b, GROUND);
                put_u32(&mut b, *ops);
                put_u32(&mut b, *total);
                put_u32(&mut b, *piece);
                b.extend_from_slice(bytes);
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
                let (first, n) = (r.u32()?, r.u8()?);
                let ops = (0..n).map(|_| Op::read(&mut r)).collect::<Option<Vec<_>>>()?;
                let n = r.u8()?;
                let mut others = Vec::new();
                for _ in 0..n {
                    let (id, pos, yaw, pitch, f) = (r.u16()?, vec_of(&mut r)?, r.u16()?, r.u16()? as i16, r.u8()?);
                    others.push(Other { id, pos, yaw, pitch, crouching: f & 1 != 0, swimming: f & 2 != 0, lamp: f & 4 != 0 });
                }
                Some(FromServer::State(State { tick, done, body, first, ops, others, bag }))
            }
            GROUND => {
                let (ops, total, piece) = (r.u32()?, r.u32()?, r.u32()?);
                Some(FromServer::Ground { ops, total, piece, bytes: bytes[13..].to_vec() })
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
        let others = vec![Other { id: 9, pos: [1.5, -2.0, 3.25], yaw: 40000, pitch: -900, crouching: true, swimming: false, lamp: true }; PEOPLE_MOST - 1];
        let ops = vec![Op::edit(Kind::Flatten, [4.0, 5.0, 6.5], 2.25, 3, 0.6); FromServer::ops_room(others.len())];
        assert!(ops.len() > 10);
        let body = Body { pos: [1.0, 2.0, 3.0], vel: [0.5, 0.0, -2.0], on_ground: true, climb: Some(Climb { from: [0.0; 3], to: [1.0; 3], t: 0.5 }), ..Default::default() };
        let s = FromServer::State(State { tick: 7, done: 6, body, first: 12, ops, others, bag: [65535; BAG] });
        let bytes = s.encode();
        assert!(bytes.len() <= MOST);
        assert_eq!(FromServer::decode(&bytes), Some(s));
        for cut in 0..bytes.len() {
            assert_eq!(FromServer::decode(&bytes[..cut]), None, "cut at {cut}");
        }
        let g = FromServer::Ground { ops: 3, total: 9000, piece: 2, bytes: vec![7; PIECE] };
        assert!(g.encode().len() <= MOST);
        assert_eq!(FromServer::decode(&g.encode()), Some(g));
    }

    #[test]
    fn what_a_client_says_comes_back_as_it_was() {
        let i = Input { keys: key::AHEAD | key::DIG, yaw: pack_yaw(-1.0), pitch: pack_pitch(0.7), brush: 6, material: 1 };
        assert!((yaw_of(i.yaw) - (TAU - 1.0)).abs() < 1e-3 && (pitch_of(i.pitch) - 0.7).abs() < 1e-3);
        let s = FromClient::Say { ops: 4, pieces: 1, more: 5, first: 100, inputs: vec![i; INPUTS_MOST] };
        assert_eq!(FromClient::decode(&s.encode()), Some(s.clone()));
        let mut too_many = s.encode();
        too_many[21] = 200;
        assert_eq!(FromClient::decode(&too_many), None);
        // A number that is not one is not let in.
        let mut op = Vec::new();
        Op { what: 0, at: [f32::NAN, 0.0, 0.0], radius: 1.0, material: 0, much: 255 }.put(&mut op);
        assert_eq!(Op::read(&mut Reader::new(&op)), None);
    }
}
