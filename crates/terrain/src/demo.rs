//! A test landscape: rolling hills, a sandy hollow, a crag with an overhang and a cave that runs in
//! from a hillside, down through a chamber and back out. Something to walk, dig and measure on
//! before there is a world. The same seed gives the same ground.

use crate::world::World;
use crate::CHUNK;

pub const GRASS: u8 = 0;
pub const SOIL: u8 = 1;
pub const ROCK: u8 = 2;
pub const SAND: u8 = 3;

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
fn hash(x: i32, y: i32, seed: u32) -> f32 {
    let mut h = (x as u32).wrapping_mul(0x9E37_79B1) ^ (y as u32).wrapping_mul(0x85EB_CA77) ^ seed.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 24) as f32
}

/// Smooth noise from 0 to 1.
fn noise(x: f32, y: f32, seed: u32) -> f32 {
    let (fx, fy) = (x.floor(), y.floor());
    let (ix, iy) = (fx as i32, fy as i32);
    let (tx, ty) = (x - fx, y - fy);
    let (sx, sy) = (tx * tx * (3.0 - 2.0 * tx), ty * ty * (3.0 - 2.0 * ty));
    let a = hash(ix, iy, seed) + (hash(ix + 1, iy, seed) - hash(ix, iy, seed)) * sx;
    let b = hash(ix, iy + 1, seed) + (hash(ix + 1, iy + 1, seed) - hash(ix, iy + 1, seed)) * sx;
    a + (b - a) * sy
}

/// Several scales of noise laid over each other, about -1 to 1.
fn hills(x: f32, y: f32, seed: u32) -> f32 {
    let (mut sum, mut amp, mut freq) = (0.0, 1.0, 1.0);
    for octave in 0..5 {
        sum += (noise(x * freq, y * freq, seed + octave) - 0.5) * 2.0 * amp;
        amp *= 0.5;
        freq *= 2.03;
    }
    sum / 1.94
}

/// Distance from a point to the line between two others.
fn to_segment(p: [f32; 3], a: [f32; 3], b: [f32; 3]) -> f32 {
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

fn ground(x: f32, y: f32, size: f32, top: f32, seed: u32) -> f32 {
    let base = top * 0.4 + hills(x / 60.0, y / 60.0, seed) * top * 0.22;
    let (hx, hy) = (x - size * 0.72, y - size * 0.3);
    let hollow = (-(hx * hx + hy * hy) / (size * size * 0.012)).exp() * top * 0.12;
    base - hollow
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
        let mut m = if depth > 4.0 {
            ROCK
        } else if depth > 1.0 {
            SOIL
        } else if h < top * 0.33 {
            SAND
        } else if slope > 0.9 {
            ROCK
        } else {
            GRASS
        };
        // The crag, joined on: it leans east and is wider at its head than its foot.
        let rise = p[2] - l.crag[2];
        let lean = [l.crag[0] + rise * 0.45, l.crag[1]];
        let girth = 5.0 + (rise * 0.35).clamp(0.0, 5.0);
        let stone = (((p[0] - lean[0]).powi(2) + (p[1] - lean[1]).powi(2)).sqrt() - girth).max(rise - 16.0);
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
        if -tunnel > d {
            d = -tunnel;
        }
        if tunnel < 2.0 && depth > 1.5 {
            m = ROCK;
        }
        (d, m)
    });
}
