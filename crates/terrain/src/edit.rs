//! Changes to the ground. Each is a small command that gives the same result wherever it is applied.

use crate::chunk::{dq, q, Key, BAND, CHUNK};
use crate::world::World;
use crate::Vec3;
use std::collections::BTreeSet;

/// How wide, in voxels, the rounding is where a dig or a fill meets the ground that was there. A
/// hard join leaves slivers thinner than a voxel where a ball only grazes a surface, which no mesh
/// of this grid can draw; a rounded one does not. A dig repeated on one spot widens by at most this.
pub const BLEND: f32 = 0.75;

/// The larger of two distances, with the corner where they cross rounded off over `k`.
#[inline]
fn smooth_max(a: f32, b: f32, k: f32) -> f32 {
    let h = (0.5 + 0.5 * (a - b) / k).clamp(0.0, 1.0);
    b + (a - b) * h + k * h * (1.0 - h)
}

/// What an edit does inside its ball.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    /// Takes ground away.
    Dig,
    /// Adds ground of `material`.
    Fill,
    /// Changes what the ground is made of, not its shape.
    Paint,
    /// Eases lumps and edges; `strength` 0 to 1.
    Smooth,
    /// Draws the ground towards level at the height of the ball's middle, most at the middle and
    /// less towards its edge; `strength` 0 to 1. For floors, paths and foundations.
    Flatten,
    /// Lays a block of `material`: a cube with its sides along the grid, `radius` from its middle to each face.
    Block,
}

/// How wide the rounding is where a block meets what was there: little, so its faces are flat and its edges
/// as sharp as this grid draws.
const BLOCK_BLEND: f32 = 0.2;

/// Where a block goes for somebody looking along `dir` at the ground at `hit` with a brush of `brush`: its middle
/// and how far from there to each face. Blocks of a size lie on one lattice, so those laid side by side or one on
/// another meet face to face and make a wall; the block is the empty place of the lattice that was looked into.
/// A brush under 2 lays blocks a unit across, and each unit more of brush is another unit of block. `turned`
/// blocks lie on a lattice an eighth of a turn round, for walls that run across the grid.
pub fn block_at(hit: Vec3, dir: Vec3, brush: f32, voxel: f32, turned: bool) -> (Vec3, f32) {
    let half = ((brush * 0.5 / voxel).floor().clamp(1.0, 4.0)) * voxel;
    let size = half * 2.0;
    let from: Vec3 = std::array::from_fn(|k| hit[k] - dir[k] * size * 0.25);
    let snap = |c: f32| ((c / size).floor() + 0.5) * size;
    let middle = if turned {
        let (u, v) = (snap((from[0] + from[1]) * TURN), snap((from[1] - from[0]) * TURN));
        [(u - v) * TURN, (u + v) * TURN, snap(from[2])]
    } else {
        [snap(from[0]), snap(from[1]), snap(from[2])]
    };
    (middle, half)
}

/// An eighth of a turn: the sine and cosine of it.
const TURN: f32 = std::f32::consts::FRAC_1_SQRT_2;
/// The `strength` of a block that is turned.
pub const TURNED: f32 = 0.5;

/// One change: a ball at `center` (world units) of `radius`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Edit {
    pub kind: Kind,
    pub center: Vec3,
    pub radius: f32,
    pub material: u8,
    pub strength: f32,
}

impl Edit {
    pub fn dig(center: Vec3, radius: f32) -> Edit {
        Edit { kind: Kind::Dig, center, radius, material: 0, strength: 1.0 }
    }
    pub fn fill(center: Vec3, radius: f32, material: u8) -> Edit {
        Edit { kind: Kind::Fill, center, radius, material, strength: 1.0 }
    }
    pub fn paint(center: Vec3, radius: f32, material: u8) -> Edit {
        Edit { kind: Kind::Paint, center, radius, material, strength: 1.0 }
    }
    pub fn smooth(center: Vec3, radius: f32, strength: f32) -> Edit {
        Edit { kind: Kind::Smooth, center, radius, material: 0, strength }
    }
    pub fn block(center: Vec3, half: f32, material: u8, turned: bool) -> Edit {
        Edit { kind: Kind::Block, center, radius: half, material, strength: if turned { TURNED } else { 1.0 } }
    }
    pub fn flatten(center: Vec3, radius: f32, material: u8, strength: f32) -> Edit {
        Edit { kind: Kind::Flatten, center, radius, material, strength }
    }
}

impl World {
    /// Applies an edit and says which chunks now need meshing again, in a fixed order. That
    /// includes neighbours whose mesh reads the samples that changed along a shared face.
    pub fn apply(&mut self, e: &Edit) -> Vec<Key> {
        let v = self.voxel;
        // A block's corners are further from its middle than its faces.
        let reach = e.radius / v * if e.kind == Kind::Block { 1.75 } else { 1.0 } + BAND + 1.0;
        let c = [e.center[0] / v, e.center[1] / v, e.center[2] / v];
        let lo = [(c[0] - reach).floor() as i32, (c[1] - reach).floor() as i32, (c[2] - reach).floor() as i32];
        let hi = [(c[0] + reach).ceil() as i32, (c[1] + reach).ceil() as i32, (c[2] + reach).ceil() as i32];
        let r = e.radius / v;

        // Smoothing reads its neighbours as they were, so they are taken before anything is written.
        let before: Vec<i16> = if e.kind == Kind::Smooth {
            let mut b = Vec::with_capacity(((hi[0] - lo[0] + 3) * (hi[1] - lo[1] + 3) * (hi[2] - lo[2] + 3)) as usize);
            for z in lo[2] - 1..=hi[2] + 1 {
                for y in lo[1] - 1..=hi[1] + 1 {
                    for x in lo[0] - 1..=hi[0] + 1 {
                        b.push(self.sample(x, y, z).0);
                    }
                }
            }
            b
        } else {
            Vec::new()
        };
        let (bw, bh) = ((hi[0] - lo[0] + 3) as usize, (hi[1] - lo[1] + 3) as usize);
        let was = |x: i32, y: i32, z: i32| -> f32 {
            dq(before[((z - lo[2] + 1) as usize * bh + (y - lo[1] + 1) as usize) * bw + (x - lo[0] + 1) as usize])
        };
        let strength = e.strength.clamp(0.0, 1.0);

        let mut dirty: BTreeSet<Key> = BTreeSet::new();
        for z in lo[2]..=hi[2] {
            for y in lo[1]..=hi[1] {
                for x in lo[0]..=hi[0] {
                    let (dx, dy, dz) = (x as f32 - c[0], y as f32 - c[1], z as f32 - c[2]);
                    // Distance to the ball's surface in voxels, negative inside it.
                    let s = (dx * dx + dy * dy + dz * dz).sqrt() - r;
                    let (old_q, old_m) = self.sample(x, y, z);
                    let old = dq(old_q);
                    let (new_q, new_m) = match e.kind {
                        Kind::Dig => (q(smooth_max(old, -s, BLEND)), old_m),
                        Kind::Fill => (q(-smooth_max(-old, -s, BLEND)), if s < old { e.material } else { old_m }),
                        Kind::Block => {
                            // A quarter of a voxel proud of its place in the lattice: the faces of blocks side by
                            // side fall on the same samples, and ground that is exactly at its surface there
                            // would be a crack between them.
                            let (du, dv) = if e.strength == TURNED { ((dx + dy) * TURN, (dy - dx) * TURN) } else { (dx, dy) };
                            let s = du.abs().max(dv.abs()).max(dz.abs()) - r - 0.25;
                            (q(-smooth_max(-old, -s, BLOCK_BLEND)), if s < old { e.material } else { old_m })
                        }
                        Kind::Flatten => {
                            if s <= 0.0 {
                                // Height over the level, in voxels: the distance field of a floor.
                                let level = z as f32 - c[2];
                                let w = strength * (-s / (0.5 * r)).clamp(0.0, 1.0);
                                let new = old + (level - old) * w;
                                // Ground raised where there was air takes the edit's material.
                                (q(new), if new < 0.0 && old >= 0.0 { e.material } else { old_m })
                            } else {
                                (old_q, old_m)
                            }
                        }
                        Kind::Paint => (old_q, if s <= 0.0 { e.material } else { old_m }),
                        Kind::Smooth => {
                            if s <= 0.0 {
                                let mean = (was(x, y, z)
                                    + was(x - 1, y, z)
                                    + was(x + 1, y, z)
                                    + was(x, y - 1, z)
                                    + was(x, y + 1, z)
                                    + was(x, y, z - 1)
                                    + was(x, y, z + 1))
                                    / 7.0;
                                (q(old + (mean - old) * strength), old_m)
                            } else {
                                (old_q, old_m)
                            }
                        }
                    };
                    if new_q == old_q && new_m == old_m {
                        continue;
                    }
                    self.set(x, y, z, new_q, new_m);
                    // This chunk, and any neighbour whose mesh reaches this sample over a face.
                    let side = |i: i32| -> [Option<i32>; 3] {
                        let (k, l) = (i.div_euclid(CHUNK), i.rem_euclid(CHUNK));
                        [Some(k), if l <= 1 { Some(k - 1) } else { None }, if l >= CHUNK - 2 { Some(k + 1) } else { None }]
                    };
                    for kx in side(x).into_iter().flatten() {
                        for ky in side(y).into_iter().flatten() {
                            for kz in side(z).into_iter().flatten() {
                                dirty.insert((kx, ky, kz));
                            }
                        }
                    }
                }
            }
        }
        // A chunk dug right out, or filled right in, goes back to costing nothing.
        for z in lo[2].div_euclid(CHUNK)..=hi[2].div_euclid(CHUNK) {
            for y in lo[1].div_euclid(CHUNK)..=hi[1].div_euclid(CHUNK) {
                for x in lo[0].div_euclid(CHUNK)..=hi[0].div_euclid(CHUNK) {
                    if self.chunk((x, y, z)).is_some() {
                        self.chunk_mut((x, y, z)).compact();
                    }
                }
            }
        }
        dirty.into_iter().collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Blocks of a size lie on one lattice, turned or not: looked at from anywhere inside one place of it, the
    /// same block is laid, and the next place along is a block's width on.
    #[test]
    fn blocks_lie_on_a_lattice_square_or_turned() {
        let down = [0.0, 0.0, -1.0];
        for turned in [false, true] {
            let (a, half) = block_at([10.2, 20.3, 5.1], down, 1.5, 0.5, turned);
            assert_eq!(half, 0.5);
            // A little way off in the same place of the lattice is the same block.
            let along: Vec3 = if turned { [TURN, TURN, 0.0] } else { [1.0, 0.0, 0.0] };
            let (b, _) = block_at([a[0] + along[0] * 0.3, a[1] + along[1] * 0.3, 5.1], down, 1.5, 0.5, turned);
            assert_eq!(a, b, "turned {turned}");
            // A block's width along the wall is the next, exactly that far off.
            let (c, _) = block_at([a[0] + along[0], a[1] + along[1], 5.1], down, 1.5, 0.5, turned);
            let far = ((c[0] - a[0]).powi(2) + (c[1] - a[1]).powi(2)).sqrt();
            assert!((far - 1.0).abs() < 1e-3 && c[2] == a[2], "turned {turned}: {a:?} then {c:?}");
        }
        // A turned block is a square across the grid: as wide corner to corner as a square one is side to
        // side and half as much again.
        let mut w = World::new(0.5);
        let at = [8.0, 8.0, 8.0];
        w.apply(&Edit::block(at, 1.0, crate::demo::BRICK, true));
        let solid = |w: &World, x: f32, y: f32| w.distance([x, y, 8.0]) < 0.0;
        assert!(solid(&w, 8.0 + 1.2, 8.0) && !solid(&w, 8.0 + 1.0, 8.0 + 1.0), "its corner is not along the grid");
        let mut w = World::new(0.5);
        w.apply(&Edit::block(at, 1.0, crate::demo::BRICK, false));
        assert!(!solid(&w, 8.0 + 1.5, 8.0) && solid(&w, 8.0 + 0.9, 8.0 + 0.9));
    }
}
