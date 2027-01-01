//! What is built must be held up. Blocks stand on the ground, on one another, and out from what holds them
//! as far as a lintel or a floor may span; cut away what they stand on and they come down, as loose earth
//! where they land. (Natural ground is not asked the same: a cave's roof stays up.)
//!
//! It is worked out in a box about where something was dug, sample by sample: a built sample resting on or
//! against natural ground is held outright, what is over a held sample is held as well as it is, and each
//! step sideways or down from one costs one of `SPAN`. What is reached by none of it falls. The sides and the
//! bottom of the box count as holding (what is built out there is not looked at), the top does not.
//! The box is `REACH` to each side of the dig, `DOWN` under it and `UP` over it.

use crate::chunk::{Key, AIR, CHUNK, SOLID};
use crate::demo::{built, SOIL};
use crate::world::World;
use crate::Vec3;
use std::collections::BTreeSet;

/// How many samples out from what holds it a built sample may be: three units of wall, a floor six across.
pub const SPAN: u8 = 6;
/// How far out a fall is looked for from a dig (`World::fall`'s `radius`), and how far up and down.
pub const REACH: f32 = 8.0;
pub const UP: f32 = 12.0;
pub const DOWN: f32 = 4.0;

impl World {
    /// Whether anything built is within `radius` of `center`: only then is a dig followed by `fall`.
    pub fn built_near(&self, center: Vec3, radius: f32) -> bool {
        let v = self.voxel;
        let r = (radius / v).ceil() as i32;
        let c = [(center[0] / v).round() as i32, (center[1] / v).round() as i32, (center[2] / v).round() as i32];
        for z in c[2] - r..=c[2] + r {
            for y in c[1] - r..=c[1] + r {
                for x in c[0] - r..=c[0] + r {
                    let (d, m) = self.sample(x, y, z);
                    if d < 0 && built(m) {
                        return true;
                    }
                }
            }
        }
        false
    }

    /// Brings down what is built and no longer held up within `radius` (to each side) of `center`. Returns the
    /// chunks to mesh again, in a fixed order: none when everything stands.
    pub fn fall(&mut self, center: Vec3, radius: f32) -> Vec<Key> {
        let v = self.voxel;
        let r = ((radius / v).ceil() as i32).clamp(4, 40);
        let (cx, cy, cz) = ((center[0] / v).round() as i32, (center[1] / v).round() as i32, (center[2] / v).round() as i32);
        let n = (2 * r + 1) as usize;
        let (z0, nz) = (cz - (DOWN / v) as i32, ((DOWN + UP) / v) as usize + 1);
        let at = |x: usize, y: usize, z: usize| (y * n + x) * nz + z;
        // 0 air, 1 natural ground, 2 built.
        let mut what = vec![0u8; n * n * nz];
        let mut any = false;
        // (Read a chunk at a time: the chunk is looked up once for each run of a column inside it.)
        let part = |i: i32| (i.div_euclid(CHUNK), i.rem_euclid(CHUNK) as usize);
        for y in 0..n {
            let (ky, ly) = part(cy - r + y as i32);
            for x in 0..n {
                let (kx, lx) = part(cx - r + x as i32);
                let mut held: Option<(i32, Option<&crate::Chunk>)> = None;
                for z in 0..nz {
                    let (kz, lz) = part(z0 + z as i32);
                    let chunk = match held {
                        Some((k, c)) if k == kz => c,
                        _ => {
                            let c = self.chunk((kx, ky, kz));
                            held = Some((kz, c));
                            c
                        }
                    };
                    let (d, m) = match chunk {
                        Some(c) => c.get(crate::chunk::index(lx, ly, lz)),
                        None => self.sample(cx - r + x as i32, cy - r + y as i32, z0 + z as i32),
                    };
                    if d < 0 {
                        what[at(x, y, z)] = if built(m) { 2 } else { 1 };
                        any |= built(m);
                    }
                }
            }
        }
        if !any {
            return Vec::new();
        }
        // How well each built sample is held: SPAN outright, less by one for each step out, 0 not at all.
        let mut held = vec![0u8; n * n * nz];
        let mut turn: Vec<Vec<(usize, usize, usize)>> = vec![Vec::new(); SPAN as usize + 1];
        for y in 0..n {
            for x in 0..n {
                for z in 0..nz {
                    if what[at(x, y, z)] != 2 {
                        continue;
                    }
                    let edge = x == 0 || y == 0 || x == n - 1 || y == n - 1 || z == 0;
                    let rests = edge
                        || what[at(x, y, z - 1)] == 1
                        || what[at(x - 1, y, z)] == 1
                        || what[at(x + 1, y, z)] == 1
                        || what[at(x, y - 1, z)] == 1
                        || what[at(x, y + 1, z)] == 1;
                    if rests {
                        held[at(x, y, z)] = SPAN;
                        turn[SPAN as usize].push((x, y, z));
                    }
                }
            }
        }
        for b in (1..=SPAN).rev() {
            while let Some((x, y, z)) = turn[b as usize].pop() {
                if held[at(x, y, z)] != b {
                    continue; // reached better since
                }
                // Up costs nothing; to the sides and down, one.
                if z + 1 < nz && what[at(x, y, z + 1)] == 2 && held[at(x, y, z + 1)] < b {
                    held[at(x, y, z + 1)] = b;
                    turn[b as usize].push((x, y, z + 1));
                }
                if b == 1 {
                    continue;
                }
                let mut out = |x: usize, y: usize, z: usize, held: &mut Vec<u8>, turn: &mut Vec<Vec<(usize, usize, usize)>>| {
                    if what[at(x, y, z)] == 2 && held[at(x, y, z)] < b - 1 {
                        held[at(x, y, z)] = b - 1;
                        turn[b as usize - 1].push((x, y, z));
                    }
                };
                if x > 0 {
                    out(x - 1, y, z, &mut held, &mut turn);
                }
                if x + 1 < n {
                    out(x + 1, y, z, &mut held, &mut turn);
                }
                if y > 0 {
                    out(x, y - 1, z, &mut held, &mut turn);
                }
                if y + 1 < n {
                    out(x, y + 1, z, &mut held, &mut turn);
                }
                if z > 0 {
                    out(x, y, z - 1, &mut held, &mut turn);
                }
            }
        }
        // Column by column, what is not held goes, and half as much loose earth lies where it lands.
        let mut dirty: BTreeSet<Key> = BTreeSet::new();
        let mut put = |w: &mut World, x: usize, y: usize, z: usize, dist: i16, material: u8| {
            let (wx, wy, wz) = (cx - r + x as i32, cy - r + y as i32, z0 + z as i32);
            w.set(wx, wy, wz, dist, material);
            let side = |i: i32| -> [Option<i32>; 3] {
                let (k, l) = (i.div_euclid(CHUNK), i.rem_euclid(CHUNK));
                [Some(k), if l <= 1 { Some(k - 1) } else { None }, if l >= CHUNK - 2 { Some(k + 1) } else { None }]
            };
            for kx in side(wx).into_iter().flatten() {
                for ky in side(wy).into_iter().flatten() {
                    for kz in side(wz).into_iter().flatten() {
                        dirty.insert((kx, ky, kz));
                    }
                }
            }
        };
        for y in 0..n {
            for x in 0..n {
                let gone: Vec<usize> = (0..nz).filter(|z| what[at(x, y, *z)] == 2 && held[at(x, y, *z)] == 0).collect();
                let Some(&lowest) = gone.first() else { continue };
                for &z in &gone {
                    what[at(x, y, z)] = 0;
                    // One to draw falling for each block of it (a block is two samples each way).
                    let (wx, wy, wz) = (cx - r + x as i32, cy - r + y as i32, z0 + z as i32);
                    if wx & 1 == 0 && wy & 1 == 0 && wz & 1 == 0 {
                        let m = self.sample(wx, wy, wz).1;
                        self.note_fell([wx as f32 * v, wy as f32 * v, wz as f32 * v], m);
                    }
                    put(self, x, y, z, AIR, 0);
                }
                // Down to what it lands on; through the bottom of the box it is lost.
                let Some(floor) = (0..lowest).rev().find(|z| what[at(x, y, *z)] != 0) else { continue };
                for z in floor + 1..(floor + 1 + (gone.len() + 1) / 2).min(nz) {
                    if what[at(x, y, z)] != 0 {
                        break;
                    }
                    what[at(x, y, z)] = 1;
                    put(self, x, y, z, SOLID, SOIL);
                }
            }
        }
        dirty.into_iter().collect()
    }
}

#[cfg(test)]
mod tests {
    use crate::demo::BRICK;
    use crate::{Edit, World};

    /// A floor of soil with a wall of blocks on it, six blocks long and four high.
    fn wall() -> World {
        let mut w = World::new(0.5);
        for x in 0..24 {
            for y in 0..12 {
                w.apply(&Edit::fill([x as f32 + 0.5, y as f32 + 0.5, 1.0], 1.5, 1));
            }
        }
        for x in 9..15 {
            for z in 0..4 {
                w.apply(&Edit::block([x as f32 + 0.5, 6.5, 2.5 + z as f32], 0.5, BRICK, false));
            }
        }
        w
    }

    fn solid(w: &World, at: [f32; 3]) -> bool {
        w.distance(at) < 0.0
    }

    #[test]
    fn what_is_built_stands_while_it_is_held_and_falls_when_it_is_not() {
        let mut w = wall();
        let middle = [12.0, 6.5, 4.0];
        assert!(w.built_near(middle, 2.0) && !w.built_near([3.0, 3.0, 8.0], 2.0));
        // As built it stands.
        assert!(w.fall(middle, super::REACH).is_empty());
        // A way cut through the foot of it, a block wide: what is over it is held from both sides.
        w.apply(&Edit::dig([12.0, 6.5, 2.6], 0.7));
        assert!(w.fall(middle, super::REACH).is_empty());
        assert!(solid(&w, [12.0, 6.5, 5.0]));
        // The whole bottom course cut away: it does not hang there.
        for x in 16..33 {
            w.apply(&Edit::dig([x as f32 * 0.5, 6.5, 3.0], 1.0));
        }
        assert!(solid(&w, [12.0, 6.5, 5.0]), "it hangs until it is looked at");
        let changed = w.fall(middle, super::REACH);
        assert!(!changed.is_empty());
        // Each block of it that came down is told of once, as brick, from where it was.
        let fell = w.take_fell();
        assert!(fell.len() >= 6 && fell.iter().all(|f| f.1 == BRICK && f.0[2] > 3.0), "{fell:?}");
        assert!(w.take_fell().is_empty());
        assert!(!solid(&w, [12.0, 6.5, 5.0]) && !solid(&w, [10.5, 6.5, 4.6]) && !solid(&w, [14.2, 6.5, 5.5]), "none of it is left in the air");
        // And it lies where it fell, as earth, and stays there.
        assert!(solid(&w, [12.0, 6.5, 2.6]));
        assert_eq!(w.material_under([12.0, 6.5, 2.6], 1.0), Some(crate::demo::SOIL));
        assert!(w.fall(middle, super::REACH).is_empty());
        // Looking costs little: it is done after every blow of a pick near anything built.
        let t = std::time::Instant::now();
        for _ in 0..50 {
            w.fall(middle, super::REACH);
        }
        println!("a look for what should fall: {:.2} ms", t.elapsed().as_secs_f64() * 1000.0 / 50.0);
    }
}
