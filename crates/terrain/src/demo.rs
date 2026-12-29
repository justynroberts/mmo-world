//! A test landscape: rolling hills, a sandy hollow, a crag with an overhang and a cave that runs in
//! from a hillside, down through a chamber and back out. Something to walk, dig and measure on
//! before there is a world. The same seed gives the same ground.

use crate::world::World;
use crate::CHUNK;

pub const GRASS: u8 = 0;
pub const SOIL: u8 = 1;
pub const ROCK: u8 = 2;
pub const SAND: u8 = 3;
/// What is mined: seams and pockets in the rock, each lying deeper than the last.
pub const COAL: u8 = 4;
pub const BRONZE: u8 = 5;
pub const SILVER: u8 = 6;
pub const GOLD: u8 = 7;
pub const DIAMOND: u8 = 8;
/// What is felled, not dug: carried like the rest, and not yet a thing the ground can be made of.
pub const WOOD: u8 = 9;
/// What is made and built with: stone cut to blocks, and sawn wood. Laid as blocks (`Kind::Block`), they stand
/// as they are laid.
pub const BRICK: u8 = 10;
pub const TIMBER: u8 = 11;
/// What ore is sold for and goods are bought with (`craft::TRADES`): carried, never ground.
pub const COIN: u8 = 12;
/// How many materials there are.
pub const MATERIALS: usize = 13;
pub const NAMES: [&str; MATERIALS] = ["grass", "soil", "rock", "sand", "coal", "bronze", "silver", "gold", "diamond", "wood", "brick", "timber", "coin"];
/// What a unit of each is worth, in coin: the plain ground nothing.
pub const WORTH: [u32; MATERIALS] = [0, 0, 0, 0, 1, 3, 8, 20, 60, 1, 1, 1, 1];

/// Whether the ground can be made of it by building.
pub fn buildable(material: u8) -> bool {
    material <= DIAMOND || built(material)
}

/// Whether it is laid in blocks.
pub fn built(material: u8) -> bool {
    material == BRICK || material == TIMBER
}

/// Where each seam lies: the material, how far under the surface its middle is, how far that wanders up and
/// down, half how thick it is, and how much of the country has it (0 everywhere, 1 nowhere).
const SEAMS: [(u8, f32, f32, f32, f32); 4] = [
    (COAL, 9.0, 3.5, 0.9, 0.62),
    (BRONZE, 16.0, 4.5, 0.7, 0.68),
    (SILVER, 24.0, 5.0, 0.55, 0.71),
    (GOLD, 32.0, 5.0, 0.42, 0.74),
];

/// The ore, if any, in rock at `p`, which lies `depth` under the surface. Seams are beds: thin, wide, following
/// the lie of the land above with a wander of their own, there in some stretches of country and not in others.
/// Diamonds are small pockets far down, near the bottom of the world.
pub fn ore(p: [f32; 3], depth: f32, seed: u32) -> Option<u8> {
    if let Some(m) = seam(p, depth, seed) {
        return Some(m);
    }
    if p[2] < 9.0 && depth > 18.0 && pocket(p, seed) {
        return Some(DIAMOND);
    }
    None
}

/// Whether there is a pocket of diamonds at `p`, where they are found at all.
pub(crate) fn pocket(p: [f32; 3], seed: u32) -> bool {
    let s = seed + 400;
    noise(p[0] / 3.2 + p[2] * 0.37, p[1] / 3.2 - p[2] * 0.29, s) * noise(p[0] / 17.0, p[1] / 17.0, s + 1) > 0.8
}

/// The seam, if any, that rock at `p` lies in.
pub(crate) fn seam(p: [f32; 3], depth: f32, seed: u32) -> Option<u8> {
    for (k, (material, down, wander, half, rare)) in SEAMS.into_iter().enumerate() {
        let s = seed + 300 + k as u32 * 11;
        if (depth - down).abs() > wander + half + 1.0 {
            continue;
        }
        let bed = down + (noise(p[0] / 31.0, p[1] / 31.0, s) - 0.5) * 2.0 * wander;
        // Thinner toward the edge of where it is, and pinched here and there along it.
        let there = smooth(rare, rare + 0.12, noise(p[0] / 26.0 + 40.0, p[1] / 26.0, s + 1));
        let pinch = 0.55 + noise(p[0] / 5.0, p[1] / 5.0, s + 2) * 0.75;
        if (depth - bed).abs() < half * there * pinch {
            return Some(material);
        }
    }
    None
}

/// The steepest each of the demo's materials will stand, as rise over run: sand at 33 degrees, soil
/// at 40, turf at 50. Rock holds at any angle.
pub fn repose(material: u8) -> Option<f32> {
    match material {
        SAND => Some(0.65),
        SOIL => Some(0.84),
        GRASS => Some(1.19),
        _ => None,
    }
}

/// A repeatable number from 0 to 1 for a grid point.
pub(crate) fn hash(x: i32, y: i32, seed: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x9E37_79B1) ^ (y as u32).wrapping_mul(0x85EB_CA77) ^ seed.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

/// Smooth noise from 0 to 1.
pub(crate) fn noise(x: f32, y: f32, seed: u32) -> f32 {
    let (fx, fy) = (x.floor(), y.floor());
    let (ix, iy) = (fx as i32, fy as i32);
    let (tx, ty) = (x - fx, y - fy);
    let (sx, sy) = (tx * tx * (3.0 - 2.0 * tx), ty * ty * (3.0 - 2.0 * ty));
    let a = hash(ix, iy, seed) + (hash(ix + 1, iy, seed) - hash(ix, iy, seed)) * sx;
    let b = hash(ix, iy + 1, seed) + (hash(ix + 1, iy + 1, seed) - hash(ix, iy + 1, seed)) * sx;
    a + (b - a) * sy
}

/// Several scales of noise laid over each other, about -1 to 1.
pub(crate) fn hills(x: f32, y: f32, seed: u32) -> f32 {
    let (mut sum, mut amp, mut freq) = (0.0, 1.0, 1.0);
    for octave in 0..5 {
        sum += (noise(x * freq, y * freq, seed + octave) - 0.5) * 2.0 * amp;
        amp *= 0.5;
        freq *= 2.03;
    }
    sum / 1.94
}

/// Distance from a point to the line between two others.
pub(crate) fn to_segment(p: [f32; 3], a: [f32; 3], b: [f32; 3]) -> f32 {
    let (ab, ap) = ([b[0] - a[0], b[1] - a[1], b[2] - a[2]], [p[0] - a[0], p[1] - a[1], p[2] - a[2]]);
    let t = ((ap[0] * ab[0] + ap[1] * ab[1] + ap[2] * ab[2]) / (ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2])).clamp(0.0, 1.0);
    let d = [ap[0] - ab[0] * t, ap[1] - ab[1] * t, ap[2] - ab[2] * t];
    (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt()
}

/// Where things are in a demo landscape, for whoever wants to stand a player by them.
#[derive(Clone, Copy, Debug)]
pub struct Layout {
    /// Edge of the square of ground, and how high the filled space goes, in world units.
    pub size: f32,
    pub top: f32,
    /// The cave's line: its west mouth, two bends in the chamber, its east mouth.
    pub cave: [[f32; 3]; 4],
    /// The foot of the crag, which leans east (+x) over the ground beside it.
    pub crag: [f32; 3],
    /// The middle of the sandy hollow.
    pub hollow: [f32; 2],
}

/// Ridged noise, 0 to 1: sharp crests where the plain kind crosses its middle, each finer layer strongest on
/// the crests of the one before, so spurs run off ridges and the valleys between stay smooth.
pub(crate) fn ridges(x: f32, y: f32, seed: u32) -> f32 {
    let (mut sum, mut amp, mut freq, mut on) = (0.0, 0.55, 1.0, 1.0);
    for octave in 0..5 {
        let crest = 1.0 - (noise(x * freq, y * freq, seed + 40 + octave) * 2.0 - 1.0).abs();
        let crest = crest * crest * on;
        sum += crest * amp;
        on = (crest * 1.8).clamp(0.0, 1.0);
        amp *= 0.5;
        freq *= 2.1;
    }
    sum.min(1.0)
}

/// e to the `x`, for `x` at or below about 1, by arithmetic alone. The system's own differs in its last digits from
/// one kind of machine to another, and then so would the ground.
pub(crate) fn exp(x: f32) -> f32 {
    let mut v = (1.0 + x / 1024.0).max(0.0);
    for _ in 0..10 {
        v *= v;
    }
    v
}

pub(crate) fn smooth(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn ground(x: f32, y: f32, size: f32, top: f32, seed: u32) -> f32 {
    let base = top * 0.4 + hills(x / 60.0, y / 60.0, seed) * top * 0.22;
    let (hx, hy) = (x - size * 0.72, y - size * 0.3);
    let hollow = exp(-(hx * hx + hy * hy) / (size * size * 0.012)) * top * 0.12;
    // High ground round the outside, but for the corner the evening sun comes in at.
    let (u, v) = (x / size, y / size);
    let out = smooth(0.62, 1.0, (u - 0.5).abs().max((v - 0.5).abs()) * 2.0);
    let open = smooth(0.35, 0.8, ((1.0 - u).powi(2) + v * v).sqrt());
    let high = out * open * (top * 0.05 + ridges(x / 62.0, y / 62.0, seed) * top * 0.5);
    let h = base - hollow + high;
    // Never up through the top of the filled space.
    let lid = top * 0.86;
    if h > lid { lid + (h - lid) * 0.2 } else { h }
}

/// Where the cave, the crag and the hollow of `fill`'s landscape are.
pub fn layout(voxel: f32, across: i32, up: i32, seed: u32) -> Layout {
    let size = across as f32 * CHUNK as f32 * voxel;
    let top = up as f32 * CHUNK as f32 * voxel;
    let mid = size * 0.5;
    let g = |x: f32, y: f32| ground(x, y, size, top, seed);
    let west = [mid - size * 0.2, mid];
    let east = [mid + size * 0.2, mid + size * 0.04];
    // The chamber lies under whichever mouth is lower, so the cave always goes down into the hill.
    let floor = g(west[0], west[1]).min(g(east[0], east[1])) - top * 0.13;
    Layout {
        size,
        top,
        cave: [
            [west[0], west[1], g(west[0], west[1]) + 1.0],
            [mid - size * 0.08, mid + size * 0.03, floor],
            [mid + size * 0.06, mid - size * 0.02, floor - top * 0.02],
            [east[0], east[1], g(east[0], east[1]) + 1.0],
        ],
        crag: [size * 0.3, size * 0.7, g(size * 0.3, size * 0.7)],
        hollow: [size * 0.72, size * 0.3],
    }
}

/// Fills `across` x `across` chunks of ground, `up` chunks high, with the test landscape.
pub fn fill(w: &mut World, across: i32, up: i32, seed: u32) {
    let l = layout(w.voxel, across, up, seed);
    let (size, top) = (l.size, l.top);
    // Rock all the way down, so there is no underside to draw or fall out of.
    w.set_bedrock(0, ROCK);
    // The ground's height at every column once, not once for every sample up it.
    let n = (across * CHUNK) as usize + 1;
    let voxel = w.voxel;
    let mut heights = vec![0.0f32; n * n];
    for iy in 0..n {
        for ix in 0..n {
            heights[iy * n + ix] = ground(ix as f32 * voxel, iy as f32 * voxel, size, top, seed);
        }
    }
    w.fill((0, 0, 0), (across - 1, across - 1, up - 1), move |p| {
        let (ix, iy) = ((p[0] / voxel).round() as usize, (p[1] / voxel).round() as usize);
        let h = heights[iy * n + ix];
        // On a slope the surface is nearer than the height above the ground says.
        let (hx, hy) = (heights[iy * n + (ix + 1).min(n - 1)], heights[(iy + 1).min(n - 1) * n + ix]);
        let slope = (((hx - h) / voxel).powi(2) + ((hy - h) / voxel).powi(2)).sqrt();
        let mut d = (p[2] - h) / (1.0 + slope * slope).sqrt();
        let depth = h - p[2];
        let high_up = h > top * 0.62;
        let mut m = if depth > 4.0 {
            ROCK
        } else if depth > 1.0 {
            SOIL
        } else if h < top * 0.33 {
            SAND
        } else if slope > 0.9 || (high_up && slope > 0.62) {
            ROCK
        } else {
            GRASS
        };
        // The crag, joined on: it leans east and is wider at its head than its foot.
        let rise = p[2] - l.crag[2];
        let lean = [l.crag[0] + rise * 0.45, l.crag[1]];
        // It spreads at the foot, wherever the slope puts that, so it stands in the hill and not on it.
        let foot = 3.4 * exp(-(p[2] - h).max(-1.0) / 1.3).min(1.6);
        let girth = 5.0 + (rise * 0.35).clamp(0.0, 5.0) + foot;
        let stone = (((p[0] - lean[0]).powi(2) + (p[1] - lean[1]).powi(2)).sqrt() - girth).max(rise - 16.0);
        // Weathered: beds of harder and softer stone standing out and cut back all round it, and hollows and
        // buttresses that are not the same on any two sides.
        let (ox, oy) = (p[0] - lean[0], p[1] - lean[1]);
        let out = (ox * ox + oy * oy).sqrt().max(1e-4);
        let bed = ridges(rise * 0.42 + noise(p[0] * 0.2, p[1] * 0.2, 91) * 0.7, 3.7, 77) - 0.5;
        let lump = noise(ox / out * 2.2 + 9.0, oy / out * 2.2 + rise * 0.16, 78) - 0.5;
        let chip = noise(p[0] * 0.55 + rise * 0.7, p[1] * 0.55 - rise * 0.5, 79) - 0.5;
        // Less of it low down, where it is not to be cut in under.
        let worn = smooth(0.0, 4.0, p[2] - h);
        let stone = if stone < 6.0 { stone + (bed * 1.5 + lump * 1.8) * (0.25 + 0.75 * worn) + chip * 0.5 } else { stone };
        // What has come off it lies round it: bare earth and stones, not turf.
        if stone > 0.0 && stone < 2.2 + lump * 3.0 && depth.abs() < 1.5 && m == GRASS {
            m = SOIL;
        }
        if stone < d {
            d = stone;
            m = ROCK;
        }
        // The cave, cut out: wider in the middle.
        let mut tunnel = f32::MAX;
        for k in 0..3 {
            let wide = if k == 1 { 5.5 } else { 3.2 };
            tunnel = tunnel.min(to_segment(p, l.cave[k], l.cave[k + 1]) - wide);
        }
        // Not bored: it opens into hollows and draws in again, and its walls are shelved and pitted, so no
        // stretch of it is like the last. It never draws in further than a person needs to walk through.
        if tunnel < 6.0 {
            let hollow = noise(p[0] * 0.19 + p[2] * 0.12, p[1] * 0.19 - p[2] * 0.10, 83);
            let pitted = noise(p[0] * 0.52 - p[2] * 0.31, p[1] * 0.52 + p[2] * 0.37, 89) - 0.5;
            let shelf = noise(p[0] * 0.07 + p[1] * 0.05, p[2] * 0.85, 97) - 0.5;
            tunnel -= hollow * hollow * 3.4 + pitted * 1.1 + shelf * 0.7 - 0.35;
        }
        if -tunnel > d {
            d = -tunnel;
        }
        if tunnel < 2.0 && depth > 1.5 {
            m = ROCK;
        }
        if m == ROCK && depth > 4.0 {
            m = ore(p, depth, seed).unwrap_or(ROCK);
        }
        (d, m)
    });
}
