//! Loose ground that will not stand steeper than it can: sand, soil and turf slump to their angle
//! of repose, and rock holds. A dug pit's sides fall in, a heap spreads, and none of it is lost:
//! what leaves one column of ground arrives in the next.
//!
//! It works on what is open to the sky above it, column by column: the top surface of each column
//! within reach of a point. Where one column stands higher over its neighbour than its material
//! allows, some of the difference moves across. Roofs of loose ground over a hollow are not found
//! by this and stay up; that is a later piece of work.

use crate::chunk::{dq, q, Key, CHUNK};
use crate::world::World;
use crate::Vec3;
use std::collections::BTreeSet;

/// Share of an excess that moves to one neighbour in a round. With eight neighbours, a ninth each
/// is the most that cannot overshoot.
const RATE: f32 = 0.11;
/// A column is left alone once it has less than this to move, in voxels.
const STILL: f32 = 0.004;

impl World {
    /// Lets loose ground within `radius` of `center` slump for `rounds` rounds. `repose` gives, for
    /// a material, the steepest rise over run it will stand at, or `None` if it holds at any angle.
    /// Returns the chunks to mesh again, in a fixed order; none once the ground has come to rest.
    pub fn settle(&mut self, center: Vec3, radius: f32, rounds: u32, repose: &dyn Fn(u8) -> Option<f32>) -> Vec<Key> {
        let v = self.voxel;
        let r = ((radius / v).ceil() as i32).clamp(2, 40);
        let (cx, cy, cz) = ((center[0] / v).round() as i32, (center[1] / v).round() as i32, (center[2] / v).round() as i32);
        let n = (2 * r + 1) as usize; // columns each way
        let (z0, nz) = (cz - r - 2, (2 * r + 5) as usize); // samples up each column
        let at = |x: usize, y: usize, z: usize| (y * n + x) * nz + z;

        let mut dist = vec![0.0f32; n * n * nz];
        let mut mat = vec![0u8; n * n * nz];
        for y in 0..n {
            for x in 0..n {
                for z in 0..nz {
                    let (d, m) = self.sample(cx - r + x as i32, cy - r + y as i32, z0 + z as i32);
                    dist[at(x, y, z)] = dq(d);
                    mat[at(x, y, z)] = m;
                }
            }
        }

        // Each column's top surface: how high (in samples up the column, with a fraction), what it
        // is made of, and how much loose ground lies under it before something that holds.
        let mut height = vec![f32::NAN; n * n];
        let mut top = vec![0u8; n * n];
        let mut loose = vec![0.0f32; n * n];
        for y in 0..n {
            for x in 0..n {
                for z in (0..nz - 1).rev() {
                    let (below, above) = (dist[at(x, y, z)], dist[at(x, y, z + 1)]);
                    if below < 0.0 && above >= 0.0 {
                        let c = y * n + x;
                        height[c] = z as f32 + below / (below - above);
                        top[c] = mat[at(x, y, z)];
                        let mut deep = 0.0;
                        for k in (0..=z).rev() {
                            if dist[at(x, y, k)] >= 0.0 || repose(mat[at(x, y, k)]).is_none() {
                                break;
                            }
                            deep += 1.0;
                        }
                        // The lowest half sample stays, so the column never loses its surface from this window.
                        loose[c] = (deep - 0.5f32).max(0.0).min(height[c] - 1.0);
                        break;
                    }
                }
            }
        }

        // Rounds of slumping. `moved` is how far each column's top has gone up (or, negative, down).
        let mut moved = vec![0.0f32; n * n];
        let mut gift = vec![None::<u8>; n * n]; // the material a column was last given
        // All eight neighbours, the corner ones further off, so a heap comes out round and not square.
        const R2: f32 = std::f32::consts::SQRT_2;
        let steps: [(i32, i32, f32); 8] = [(1, 0, 1.0), (-1, 0, 1.0), (0, 1, 1.0), (0, -1, 1.0), (1, 1, R2), (-1, 1, R2), (1, -1, R2), (-1, -1, R2)];
        for _ in 0..rounds {
            let mut out = vec![[0.0f32; 8]; n * n];
            let mut any = false;
            for y in 1..n - 1 {
                for x in 1..n - 1 {
                    let c = y * n + x;
                    if height[c].is_nan() {
                        continue;
                    }
                    // What it is made of now: what it was given if it has been built up, else its own.
                    let stuff = if moved[c] > 0.0 { gift[c].unwrap_or(top[c]) } else { top[c] };
                    let Some(steep) = repose(stuff) else { continue };
                    let room = loose[c] + moved[c]; // how much more it can lose
                    if room <= 0.0 {
                        continue;
                    }
                    let mut total = 0.0;
                    for (k, (dx, dy, far)) in steps.iter().enumerate() {
                        let (nx, ny) = ((x as i32 + dx) as usize, (y as i32 + dy) as usize);
                        // Nothing moves onto the window's rim, or into a column with no surface in view.
                        if nx == 0 || ny == 0 || nx == n - 1 || ny == n - 1 || height[ny * n + nx].is_nan() {
                            continue;
                        }
                        let o = ny * n + nx;
                        let over = (height[c] + moved[c]) - (height[o] + moved[o]) - steep * far;
                        if over > STILL {
                            out[c][k] = over * RATE;
                            total += out[c][k];
                        }
                    }
                    if total > room {
                        for k in 0..8 {
                            out[c][k] *= room / total;
                        }
                    }
                    any |= total > 0.0;
                }
            }
            if !any {
                break;
            }
            for y in 1..n - 1 {
                for x in 1..n - 1 {
                    let c = y * n + x;
                    let stuff = if moved[c] > 0.0 { gift[c].unwrap_or(top[c]) } else { top[c] };
                    for (k, (dx, dy, _)) in steps.iter().enumerate() {
                        if out[c][k] > 0.0 {
                            let o = (y as i32 + dy) as usize * n + (x as i32 + dx) as usize;
                            moved[c] -= out[c][k];
                            moved[o] += out[c][k];
                            gift[o] = Some(stuff);
                        }
                    }
                }
            }
        }

        // Write the columns that changed: cut down to their new top, or built up to it.
        let mut dirty: BTreeSet<Key> = BTreeSet::new();
        for y in 1..n - 1 {
            for x in 1..n - 1 {
                let c = y * n + x;
                if height[c].is_nan() || moved[c].abs() < STILL {
                    continue;
                }
                let (was, now) = (height[c], height[c] + moved[c]);
                let (gx, gy) = (cx - r + x as i32, cy - r + y as i32);
                for z in 1..nz - 1 {
                    let (old, old_m) = (dist[at(x, y, z)], mat[at(x, y, z)]);
                    let level = z as f32 - now; // height over the new top: the distance field of a floor
                    let (new, new_m) = if moved[c] < 0.0 {
                        // Lower: nothing stands above the new top.
                        (old.max(level), old_m)
                    } else if z as f32 > was - 1.5 {
                        // Higher: ground up to the new top, from the old surface up (never into a hollow below).
                        (old.min(level), if level < old && old >= 0.0 { gift[c].unwrap_or(old_m) } else { old_m })
                    } else {
                        (old, old_m)
                    };
                    let (new_q, old_q) = (q(new), q(old));
                    if new_q == old_q && new_m == old_m {
                        continue;
                    }
                    let gz = z0 + z as i32;
                    self.set(gx, gy, gz, new_q, new_m);
                    let side = |i: i32| -> [Option<i32>; 3] {
                        let (k, l) = (i.div_euclid(CHUNK), i.rem_euclid(CHUNK));
                        [Some(k), if l <= 1 { Some(k - 1) } else { None }, if l >= CHUNK - 2 { Some(k + 1) } else { None }]
                    };
                    for kx in side(gx).into_iter().flatten() {
                        for ky in side(gy).into_iter().flatten() {
                            for kz in side(gz).into_iter().flatten() {
                                dirty.insert((kx, ky, kz));
                            }
                        }
                    }
                }
            }
        }
        dirty.into_iter().collect()
    }
}
