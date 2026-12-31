//! Where a country's water goes. Rain runs downhill: the land is sampled coarsely, every hollow is filled to
//! where it would spill (those deep enough are lakes, each at its own level), every square is given the one
//! neighbour its water leaves by, and where enough has gathered there is a river, which therefore rises in high
//! ground, never climbs, crosses lakes at their level and ends in the sea. It is worked out once from the seed,
//! with whole-number choices and no trigonometry, so every machine has the same rivers.

use crate::demo::{hash, noise};
use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashMap};

/// Squares along each side of the country that the water is worked out on.
const N: usize = 512;
/// How many squares must drain through one for it to be a river.
const RIVER: f32 = 260.0;
/// A hollow shallower than this when full is only wet ground.
const LAKE: f32 = 16.0;
/// A river shapes the ground this far either side of its middle.
pub const REACH: f32 = 48.0;
const BUCKET: f32 = 64.0;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Wet {
    Dry,
    Sea,
    Lake,
}

/// A stretch of river: a curve from `a` to `b` bent toward `c`, its surface falling from `za` to `zb`.
#[derive(Clone, Copy, Debug)]
pub struct Piece {
    pub a: [f32; 2],
    pub c: [f32; 2],
    pub b: [f32; 2],
    pub za: f32,
    pub zb: f32,
    pub wide: f32,
    pub deep: f32,
}

/// The nearest river to somewhere: how far its middle is, its surface there, how wide and deep it is, and which
/// way it runs.
#[derive(Clone, Copy, Debug)]
pub struct Near {
    pub far: f32,
    pub level: f32,
    pub wide: f32,
    pub deep: f32,
    pub way: [f32; 2],
}

pub struct Hydro {
    seed: u32,
    cell: f32,
    level: Vec<f32>,
    /// How far under its lip each dry square lies: hollows too shallow for lakes, which have silted up level.
    silt: Vec<f32>,
    /// 1 for a dry square, 0 for one under a lake or the sea: silting gives way to open water across a square.
    dry: Vec<f32>,
    wet: Vec<Wet>,
    pub pieces: Vec<Piece>,
    buckets: HashMap<(i32, i32), Vec<u32>>,
}

const STEPS: usize = 6;

impl Piece {
    fn at(&self, t: f32) -> [f32; 2] {
        let u = 1.0 - t;
        [u * u * self.a[0] + 2.0 * u * t * self.c[0] + t * t * self.b[0], u * u * self.a[1] + 2.0 * u * t * self.c[1] + t * t * self.b[1]]
    }

    /// How far a point is from the curve, how far along it that is (0 to 1), and which way the curve runs there.
    fn near(&self, p: [f32; 2]) -> (f32, f32, [f32; 2]) {
        let mut best = (f32::MAX, 0.0, [1.0, 0.0]);
        let mut from = self.a;
        for k in 0..STEPS {
            let to = self.at((k + 1) as f32 / STEPS as f32);
            let (ab, ap) = ([to[0] - from[0], to[1] - from[1]], [p[0] - from[0], p[1] - from[1]]);
            let len2 = (ab[0] * ab[0] + ab[1] * ab[1]).max(1e-6);
            let t = ((ap[0] * ab[0] + ap[1] * ab[1]) / len2).clamp(0.0, 1.0);
            let d = ((ap[0] - ab[0] * t).powi(2) + (ap[1] - ab[1] * t).powi(2)).sqrt();
            if d < best.0 {
                let len = len2.sqrt();
                best = (d, (k as f32 + t) / STEPS as f32, [ab[0] / len, ab[1] / len]);
            }
            from = to;
        }
        best
    }
}

impl Hydro {
    /// Works out the water of a country `size` across whose ground, before any river has cut it, is `base`
    /// high, with the sea at `sea`.
    pub fn new(seed: u32, size: f32, sea: f32, base: impl Fn(f32, f32) -> f32) -> Hydro {
        let cell = size / N as f32;
        let mid = |i: usize| ((i % N) as f32 + 0.5, (i / N) as f32 + 0.5);
        let ground: Vec<f32> = (0..N * N).map(|i| base(mid(i).0 * cell, mid(i).1 * cell)).collect();
        // Fill every hollow to its lip, from the edge of the country inward, lowest first. Each square learns
        // the neighbour its water leaves by: the one it was reached from.
        let mut level = vec![0.0f32; N * N];
        let mut to = vec![u32::MAX; N * N];
        let mut seen = vec![false; N * N];
        let mut heap = BinaryHeap::new();
        // Across level ground (a filled hollow, the sea) the water has no reason to go one way before another:
        // which square is taken first is by lot, or every river over a flat would run dead straight.
        let tie = |i: usize| (hash((i % N) as i32, (i / N) as i32, seed + 690) * 65536.0) as u32;
        let mut order = Vec::with_capacity(N * N);
        for i in 0..N * N {
            let (x, y) = (i % N, i / N);
            if x == 0 || y == 0 || x == N - 1 || y == N - 1 {
                level[i] = ground[i].max(sea);
                seen[i] = true;
                heap.push(Reverse((level[i].to_bits(), tie(i), i as u32)));
            }
        }
        while let Some(Reverse((_, _, c))) = heap.pop() {
            let c = c as usize;
            order.push(c);
            let (x, y) = ((c % N) as i32, (c / N) as i32);
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                let (nx, ny) = (x + dx, y + dy);
                if nx < 0 || ny < 0 || nx >= N as i32 || ny >= N as i32 {
                    continue;
                }
                let n = ny as usize * N + nx as usize;
                if !seen[n] {
                    seen[n] = true;
                    level[n] = ground[n].max(level[c]);
                    to[n] = c as u32;
                    heap.push(Reverse((level[n].to_bits(), tie(n), n as u32)));
                }
            }
        }
        // A lake is where a hollow is deep, taken over the squares round it too: one deep square alone is a
        // pool in wet ground and one shallow square in a lake is still lake, so lakes are whole and rounded.
        let deep_round = |i: usize| {
            let (x, y) = ((i % N) as i32, (i / N) as i32);
            let (mut sum, mut of) = (0.0, 0.0);
            for dy in -1..=1 {
                for dx in -1..=1 {
                    let (nx, ny) = ((x + dx).clamp(0, N as i32 - 1), (y + dy).clamp(0, N as i32 - 1));
                    let n = ny as usize * N + nx as usize;
                    let weight = if dx == 0 && dy == 0 { 4.0 } else if dx == 0 || dy == 0 { 2.0 } else { 1.0 };
                    sum += (level[n] - ground[n]) * weight;
                    of += weight;
                }
            }
            sum / of
        };
        let wet: Vec<Wet> = (0..N * N)
            .map(|i| if level[i] <= sea { Wet::Sea } else if level[i] - ground[i] > 3.0 && deep_round(i) > LAKE { Wet::Lake } else { Wet::Dry })
            .collect();
        // How much drains through each: itself and all that lies upstream of it.
        let mut rain = vec![1.0f32; N * N];
        for &c in order.iter().rev() {
            if to[c] != u32::MAX {
                rain[to[c] as usize] += rain[c];
            }
        }
        let river = |i: usize| wet[i] == Wet::Dry && rain[i] >= RIVER;
        // Where each square's river runs: not through its middle, or every river would run on a grid.
        let place = |i: usize| {
            let (x, y) = (i % N, i / N);
            let off = |k: u32| if wet[i] == Wet::Dry { (hash(x as i32, y as i32, seed + 700 + k) - 0.5) * 0.62 } else { 0.0 };
            [(x as f32 + 0.5 + off(0)) * cell, (y as f32 + 0.5 + off(1)) * cell]
        };
        // A river's surface lies a little under the lip of the ground it runs over.
        let top = |i: usize| {
            if wet[i] == Wet::Dry && to[i] != u32::MAX {
                // Never below what it runs into: water does not climb.
                (level[i] - 0.45).max(level[to[i] as usize])
            } else {
                level[i]
            }
        };
        let half = |a: [f32; 2], b: [f32; 2]| [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5];
        let mut fed = vec![false; N * N];
        for i in 0..N * N {
            if river(i) && to[i] != u32::MAX {
                fed[to[i] as usize] = true;
            }
        }
        let mut pieces = Vec::new();
        for u in 0..N * N {
            if !river(u) || to[u] == u32::MAX {
                continue;
            }
            let c = to[u] as usize;
            let wide = (1.6 + 0.11 * rain[u].sqrt()).min(16.0);
            let deep = (0.6 + wide * 0.12).min(2.4);
            let (pu, pc) = (place(u), place(c));
            let between = half(pu, pc);
            let z_between = (top(u) + top(c)) * 0.5;
            // A spring: from where it rises to half way to the next square.
            if !fed[u] {
                pieces.push(Piece { a: pu, c: half(pu, between), b: between, za: top(u), zb: z_between, wide, deep });
            }
            if river(c) && to[c] != u32::MAX {
                // Round the bend at the next square, to half way beyond it.
                let d = to[c] as usize;
                pieces.push(Piece { a: between, c: pc, b: half(pc, place(d)), za: z_between, zb: (top(c) + top(d)) * 0.5, wide, deep });
            } else {
                // Into a lake or the sea.
                pieces.push(Piece { a: between, c: half(between, pc), b: pc, za: z_between, zb: top(c), wide, deep });
            }
        }
        let mut buckets: HashMap<(i32, i32), Vec<u32>> = HashMap::new();
        for (k, p) in pieces.iter().enumerate() {
            let lo = [p.a[0].min(p.b[0]).min(p.c[0]) - REACH, p.a[1].min(p.b[1]).min(p.c[1]) - REACH];
            let hi = [p.a[0].max(p.b[0]).max(p.c[0]) + REACH, p.a[1].max(p.b[1]).max(p.c[1]) + REACH];
            for by in (lo[1] / BUCKET).floor() as i32..=(hi[1] / BUCKET).floor() as i32 {
                for bx in (lo[0] / BUCKET).floor() as i32..=(hi[0] / BUCKET).floor() as i32 {
                    buckets.entry((bx, by)).or_default().push(k as u32);
                }
            }
        }
        let silt = (0..N * N).map(|i| level[i] - ground[i]).collect();
        let dry = wet.iter().map(|w| (*w == Wet::Dry) as u8 as f32).collect();
        Hydro { seed, cell, level, silt, dry, wet, pieces, buckets }
    }

    /// How many squares of the coarse map are lake, and how wide a square is.
    pub fn lakes(&self) -> (usize, f32) {
        (self.wet.iter().filter(|w| **w == Wet::Lake).count(), self.cell)
    }

    /// The river that shapes the ground at a point, if one runs within `REACH` of it.
    pub fn river(&self, x: f32, y: f32) -> Option<Near> {
        let list = self.buckets.get(&((x / BUCKET).floor() as i32, (y / BUCKET).floor() as i32))?;
        let mut best: Option<Near> = None;
        for &k in list {
            let p = &self.pieces[k as usize];
            let (far, t, way) = p.near([x, y]);
            if far < REACH && best.map_or(true, |b| far - p.wide * 0.5 < b.far - b.wide * 0.5) {
                best = Some(Near { far, level: p.za + (p.zb - p.za) * t, wide: p.wide, deep: p.deep, way });
            }
        }
        best
    }

    /// Where on the coarse map somewhere is looked up: a little way off, differently everywhere, so that what
    /// was worked out in squares (a lake's edge, a silted floor's) does not lie in straight lines.
    fn shifted(&self, x: f32, y: f32) -> (f32, f32) {
        let far = self.cell * 0.8;
        (x + (noise(x / 75.0, y / 75.0, self.seed + 710) - 0.5) * far, y + (noise(x / 75.0, y / 75.0, self.seed + 711) - 0.5) * far)
    }

    /// Where a hollow has silted up: the level its floor has been brought to, and how sure that is (0 where
    /// there was no hollow, 1 well inside one).
    pub fn floor(&self, x: f32, y: f32) -> (f32, f32) {
        let (x, y) = self.shifted(x, y);
        let (gx, gy) = ((x / self.cell - 0.5).clamp(0.0, N as f32 - 1.001), (y / self.cell - 0.5).clamp(0.0, N as f32 - 1.001));
        let (ix, iy) = (gx.floor() as usize, gy.floor() as usize);
        let (tx, ty) = (gx - ix as f32, gy - iy as f32);
        let mix = |v: &Vec<f32>| {
            let at = |dx: usize, dy: usize| v[(iy + dy) * N + ix + dx];
            let (a, b) = (at(0, 0) + (at(1, 0) - at(0, 0)) * tx, at(0, 1) + (at(1, 1) - at(0, 1)) * tx);
            a + (b - a) * ty
        };
        (mix(&self.level), ((mix(&self.silt) - 0.3) / 1.2).clamp(0.0, 1.0) * mix(&self.dry))
    }

    /// The level of the lake or sea that somewhere lies in or beside, if any: whether there is water there
    /// depends on whether the ground is under it.
    pub fn still(&self, x: f32, y: f32) -> Option<(f32, Wet)> {
        let (x, y) = self.shifted(x, y);
        let (gx, gy) = (x / self.cell - 0.5, y / self.cell - 0.5);
        let mut best: Option<(f32, Wet)> = None;
        for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            let (ix, iy) = (gx.floor() as i32 + dx, gy.floor() as i32 + dy);
            // Past the edge of the country it is all sea.
            let (level, wet) = if ix < 0 || iy < 0 || ix >= N as i32 || iy >= N as i32 {
                (self.level[0], Wet::Sea)
            } else {
                let i = iy as usize * N + ix as usize;
                (self.level[i], self.wet[i])
            };
            if wet != Wet::Dry && best.map_or(true, |b| level > b.0) {
                best = Some((level, wet));
            }
        }
        best
    }
}
