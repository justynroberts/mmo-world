//! The weather: how much cloud, rain, wind and mist there is at a moment, and when lightning strikes.
//!
//! It is worked out from a seed and the time alone, so nothing of it is sent: the server and everybody playing
//! ask the same question and get the same answer, and all stand under the same sky. Plain arithmetic only, as in
//! `demo`, so every kind of computer agrees.
//!
//! Fronts come over every few minutes. Most of the time it is fair; a front that builds far enough brings rain,
//! and the heaviest of those a storm.

/// The air at a moment, each from 0 to 1.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Sky {
    /// How much of the sky is cloud: under a half there is blue between, at 1 none.
    pub cloud: f32,
    /// How hard it rains.
    pub rain: f32,
    /// How hard it blows.
    pub wind: f32,
    /// Mist lying on the ground, most in still air after rain.
    pub mist: f32,
    /// Weather there is none of in this world, which comes seldom and one at a time. Fallout: a sick green sky,
    /// glowing ash coming down and settling.
    pub fallout: f32,
    /// And the ethereal: lights in the sky, the air and the ground alight, motes rising.
    pub ether: f32,
    /// How cold it is: a snap that comes now and then. Past a third what falls is sleet, past two thirds snow,
    /// down to the sea (on the heights it is snow whatever this says).
    pub cold: f32,
}

/// How long a day is, in seconds, and how many days the moon takes to go from new to new.
pub const DAY: f64 = 1200.0;
pub const MOON_DAYS: f64 = 8.0;

/// The hour `secs` seconds in, as a share of a day (0 midnight, 0.25 sunrise, 0.5 noon), for a world whose
/// clock began at the hour `began`; and the moon then, as a share of its round (0 new, 0.5 full).
pub fn hour(began: f64, secs: f64) -> (f64, f64) {
    let days = began + secs / DAY;
    (days - days.floor(), (days / MOON_DAYS + 0.42) - (days / MOON_DAYS + 0.42).floor())
}

/// A stroke of lightning.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Strike {
    /// When, in the same seconds as `at`.
    pub when: f64,
    /// Which way it is, as a share of a full turn, and how far off, in units.
    pub bearing: f32,
    pub far: f32,
}

/// Seconds a front takes to come and go, about.
const FRONT: f64 = 420.0;
/// Rain begins at this much front, and is a storm from here.
const RAIN_FROM: f32 = 0.62;
const STORM_FROM: f32 = 0.82;

fn hash(n: i64, seed: u32) -> f32 {
    let mut h = (n as u32).wrapping_mul(0x9E37_79B1) ^ ((n >> 32) as u32).wrapping_mul(0x85EB_CA77) ^ seed.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

/// Smooth noise along a line, 0 to 1.
fn noise(x: f64, seed: u32) -> f32 {
    let f = x.floor();
    let t = (x - f) as f32;
    let s = t * t * (3.0 - 2.0 * t);
    let (a, b) = (hash(f as i64, seed), hash(f as i64 + 1, seed));
    a + (b - a) * s
}

fn smooth(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// How far a front has built, 0 to 1: a slow swell with a quicker one on it.
fn front(seed: u32, secs: f64) -> f32 {
    let wide = noise(secs / FRONT, seed ^ 0x51);
    let quick = noise(secs / (FRONT * 0.37), seed ^ 0x52);
    // Noise sits about its middle most of the time: drawn out, so both fair days and storms come.
    ((wide * 0.72 + quick * 0.28 - 0.5) * 1.6 + 0.41).clamp(0.0, 1.0)
}

/// The air `secs` seconds in.
pub fn at(seed: u32, secs: f64) -> Sky {
    let f = front(seed, secs);
    let rain = smooth(RAIN_FROM, 0.92, f);
    let gusts = noise(secs / 47.0, seed ^ 0x53);
    // Mist after rain, when the front has gone over and the air is still: by what it was doing two minutes ago.
    let before = smooth(RAIN_FROM, 0.92, front(seed, secs - 120.0));
    // A gale: wind of its own, rain or none. Fog: a still, thick air on a dry day, which a wind clears.
    let gale = smooth(0.78, 0.92, noise(secs / 430.0, seed ^ 0x56));
    let wind = (0.12 + gusts * 0.33 + smooth(0.45, 0.95, f) * 0.55).clamp(0.0, 1.0).max(gale);
    let fog = smooth(0.78, 0.92, noise(secs / 640.0, seed ^ 0x55)) * (1.0 - rain) * (1.0 - smooth(0.45, 0.8, wind));
    Sky {
        cloud: smooth(0.18, 0.66, f),
        rain,
        wind,
        mist: (((before - rain).max(0.0) * 1.2 + noise(secs / 610.0, seed ^ 0x54) * 0.25).clamp(0.0, 1.0) * (1.0 - wind * 0.6)).max(fog),
        cold: smooth(0.6, 0.9, noise(secs / 900.0, seed ^ 0x57)),
        fallout: strange(seed, secs).0,
        ether: strange(seed, secs).1,
    }
}

/// The two strange weathers, each a slow swell of its own that seldom rises far enough to show; fallout has the
/// sky to itself when both would come.
fn strange(seed: u32, secs: f64) -> (f32, f32) {
    let fallout = smooth(0.84, 0.94, noise(secs / 520.0, seed ^ 0x71));
    let ether = smooth(0.84, 0.94, noise(secs / 520.0 + 0.5, seed ^ 0x72)) * (1.0 - fallout);
    (fallout, ether)
}

/// The stroke of lightning in second number `second`, if there is one: in a storm, one second in six or so.
pub fn strike(seed: u32, second: i64) -> Option<Strike> {
    let f = front(seed, second as f64);
    if f < STORM_FROM {
        return None;
    }
    let often = 0.06 + smooth(STORM_FROM, 1.0, f) * 0.16;
    if hash(second, seed ^ 0x61) >= often {
        return None;
    }
    Some(Strike {
        when: second as f64 + hash(second, seed ^ 0x62) as f64,
        bearing: hash(second, seed ^ 0x63),
        far: 250.0 + hash(second, seed ^ 0x64) * hash(second, seed ^ 0x65) * 2600.0,
    })
}

/// Whether it is a storm.
pub fn storm(seed: u32, secs: f64) -> bool {
    front(seed, secs) >= STORM_FROM
}

/// The first moment from `from` on, looked for a minute at a time over a day, when the air is as asked: for
/// starting a game in fair weather, and for looking at each kind.
pub fn find(seed: u32, from: f64, fits: impl Fn(&Sky, bool) -> bool) -> Option<f64> {
    (0..1440).map(|k| from + k as f64 * 60.0).find(|t| fits(&at(seed, *t), storm(seed, *t)))
}
