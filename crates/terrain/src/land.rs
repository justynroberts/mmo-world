//! A country too big to hold in memory: sixteen kilometres across, sea all round it, downs, meres, dry
//! country and mountains. Nothing of it is stored. Any chunk of it can be made alone, from the seed, the same
//! on every machine, so each player's machine and the server make only the ground somebody is standing near
//! (`World::load_column`) and keep only what has been dug or built.

use crate::chunk::{index, q, Chunk, Key, AIR, CHUNK, SOLID};
use crate::demo::{hash, hills, noise, pocket, ridges, seam, smooth, to_segment, DIAMOND, GRASS, ROCK, SAND, SOIL};

/// How high the sea stands, in world units.
pub const SEA: f32 = 48.0;
/// No ground is higher than this.
pub const TOP: f32 = 448.0;
/// Caves are laid out one to a square of country this wide, in some squares and not others.
const CAVE_CELL: f32 = 256.0;
/// Ways a cave can run, as unit vectors: there is no trigonometry in anything that makes ground.
const WAYS: [[f32; 2]; 8] =
    [[1.0, 0.0], [0.8, 0.6], [0.6, 0.8], [0.0, 1.0], [-0.6, 0.8], [-0.8, 0.6], [0.28, 0.96], [0.96, -0.28]];

#[derive(Clone, Copy, Debug)]
pub struct Land {
    pub seed: u32,
    /// Edge of one voxel, and of the whole country, in world units.
    pub voxel: f32,
    pub size: f32,
}

/// What every chunk of one column is made from: the height of the ground at each of its samples and one past
/// them, and the caves that come near.
struct Column {
    heights: Vec<f32>,
    lowest: f32,
    highest: f32,
    steepest: f32,
    caves: Vec<[[f32; 3]; 4]>,
}

const WIDE: usize = CHUNK as usize + 1;

impl Land {
    pub fn new(seed: u32) -> Land {
        Land { seed, voxel: 0.5, size: 16384.0 }
    }

    /// How much of somewhere is mountain country, 0 to 1.
    pub fn mountain(&self, x: f32, y: f32) -> f32 {
        smooth(0.52, 0.72, noise(x / 2300.0, y / 2300.0, self.seed + 510))
    }

    /// Whether somewhere is dry country, where sand lies in place of turf.
    pub fn dry(&self, x: f32, y: f32) -> bool {
        noise(x / 1900.0 + 7.0, y / 1900.0, self.seed + 520) > 0.72 && self.mountain(x, y) < 0.2
    }

    /// The height of the ground.
    pub fn height(&self, x: f32, y: f32) -> f32 {
        let s = self.seed;
        let (u, v) = (x / self.size - 0.5, y / self.size - 0.5);
        // The coast: a ragged round, with bays and headlands.
        let out = (u * u + v * v).sqrt() * 2.0 + (noise(x / 1400.0, y / 1400.0, s + 500) - 0.5) * 0.35 + (noise(x / 350.0, y / 350.0, s + 501) - 0.5) * 0.08;
        let shore = 1.0 - smooth(0.86, 1.05, out);
        let inland = 1.0 - smooth(0.70, 0.92, out);
        let mount = self.mountain(x, y) * inland;
        let downs = (noise(x / 520.0, y / 520.0, s + 511) - 0.5) * 2.0;
        let roll = hills(x / 60.0, y / 60.0, s);
        let peaks = ridges(x / 640.0, y / 640.0, s + 7);
        let spurs = ridges(x / 150.0, y / 150.0, s + 13);
        let h = SEA - 30.0 + 34.0 * shore
            + inland * (10.0 + downs * 16.0 + roll * 12.0)
            + roll * 2.0
            + mount * (peaks * 290.0 + spurs * 45.0 * (0.3 + peaks));
        h.clamp(4.0, TOP - 8.0)
    }

    /// What lies on top of the ground somewhere `h` high that slopes so much (rise over run).
    pub fn cover(&self, x: f32, y: f32, h: f32, slope: f32) -> u8 {
        if h < SEA + 2.2 || self.dry(x, y) {
            SAND
        } else if slope > 0.9 || (h > SEA + 170.0 && slope > 0.55) || h > SEA + 300.0 {
            ROCK
        } else {
            GRASS
        }
    }

    /// Somewhere to begin: gentle ground a little above the sea, as near the middle of the country as there is.
    pub fn start(&self) -> [f32; 3] {
        let mid = self.size * 0.5;
        for ring in 0..200 {
            for k in 0..8 {
                let (x, y) = (mid + WAYS[k][0] * ring as f32 * 40.0, mid + WAYS[k][1] * ring as f32 * 40.0);
                let h = self.height(x, y);
                let tilt = (self.height(x + 4.0, y) - h).abs().max((self.height(x, y + 4.0) - h).abs());
                if h > SEA + 5.0 && h < SEA + 45.0 && tilt < 0.8 {
                    return [x, y, h];
                }
            }
        }
        [mid, mid, self.height(mid, mid)]
    }

    /// The caves that come near a column of chunks. Each runs in from a hillside, down through a chamber and
    /// out again somewhere else.
    fn caves(&self, cx: i32, cy: i32) -> Vec<[[f32; 3]; 4]> {
        let edge = CHUNK as f32 * self.voxel;
        let (x0, y0) = (cx as f32 * edge, cy as f32 * edge);
        let (ci, cj) = ((x0 / CAVE_CELL).floor() as i32, (y0 / CAVE_CELL).floor() as i32);
        let s = self.seed + 600;
        let mut out = Vec::new();
        for j in cj - 1..=cj + 1 {
            for i in ci - 1..=ci + 1 {
                if hash(i, j, s) > 0.45 {
                    continue;
                }
                let mid = [(i as f32 + 0.3 + 0.4 * hash(i, j, s + 1)) * CAVE_CELL, (j as f32 + 0.3 + 0.4 * hash(i, j, s + 2)) * CAVE_CELL];
                let way = WAYS[(hash(i, j, s + 3) * 8.0) as usize % 8];
                let side = [-way[1], way[0]];
                let half = 45.0 + 25.0 * hash(i, j, s + 4);
                // Nowhere near this column: not worth the heights at its mouths.
                let near = half + 16.0;
                if mid[0] < x0 - near || mid[0] > x0 + edge + near || mid[1] < y0 - near || mid[1] > y0 + edge + near {
                    continue;
                }
                let west = [mid[0] - way[0] * half, mid[1] - way[1] * half];
                let east = [mid[0] + way[0] * half + side[0] * half * 0.1, mid[1] + way[1] * half + side[1] * half * 0.1];
                let (hw, he) = (self.height(west[0], west[1]), self.height(east[0], east[1]));
                // Not one whose mouth the sea would come in at.
                if hw.min(he) < SEA + 3.0 {
                    continue;
                }
                let floor = (hw.min(he) - 9.0 - 8.0 * hash(i, j, s + 5)).max(6.0);
                out.push([
                    [west[0], west[1], hw + 1.0],
                    [mid[0] - way[0] * half * 0.3 + side[0] * half * 0.12, mid[1] - way[1] * half * 0.3 + side[1] * half * 0.12, floor],
                    [mid[0] + way[0] * half * 0.25 - side[0] * half * 0.08, mid[1] + way[1] * half * 0.25 - side[1] * half * 0.08, floor - 1.5],
                    [east[0], east[1], he + 1.0],
                ]);
            }
        }
        out
    }

    fn column(&self, cx: i32, cy: i32) -> Column {
        let mut heights = vec![0.0f32; WIDE * WIDE];
        let (mut lowest, mut highest) = (f32::MAX, f32::MIN);
        for iy in 0..WIDE {
            for ix in 0..WIDE {
                let h = self.height((cx * CHUNK + ix as i32) as f32 * self.voxel, (cy * CHUNK + iy as i32) as f32 * self.voxel);
                heights[iy * WIDE + ix] = h;
                lowest = lowest.min(h);
                highest = highest.max(h);
            }
        }
        let mut steepest = 0.0f32;
        for iy in 0..WIDE - 1 {
            for ix in 0..WIDE - 1 {
                let h = heights[iy * WIDE + ix];
                let (hx, hy) = (heights[iy * WIDE + ix + 1], heights[(iy + 1) * WIDE + ix]);
                steepest = steepest.max((((hx - h) / self.voxel).powi(2) + ((hy - h) / self.voxel).powi(2)).sqrt());
            }
        }
        Column { heights, lowest, highest, steepest, caves: self.caves(cx, cy) }
    }

    /// One chunk of the country, as it is before anybody touches it.
    pub fn chunk(&self, key: Key) -> Chunk {
        self.chunk_of(&self.column(key.0, key.1), key)
    }

    /// The chunks of a column worth holding (those with a surface in them, and any open hollow underground), and
    /// the level open air starts at: a chunk not among them is solid rock below that and air from there up.
    pub fn column_chunks(&self, cx: i32, cy: i32) -> (Vec<(i32, Chunk)>, i32) {
        let col = self.column(cx, cy);
        let edge = CHUNK as f32 * self.voxel;
        // The field says "ground" and no more this far under a slope, and "air" this far over it.
        let band = crate::chunk::BAND * self.voxel;
        let under = band * (1.0 + col.steepest * col.steepest).sqrt() + self.voxel;
        let cave_low = col.caves.iter().flat_map(|c| c.iter().map(|p| p[2])).fold(f32::MAX, f32::min) - 16.0;
        let lo = (((col.lowest - under).min(cave_low)) / edge).floor().max(0.0) as i32;
        let hi = ((col.highest + band + 16.0) / edge).floor() as i32;
        let mut made = Vec::new();
        let mut top = 0;
        for cz in lo..=hi {
            let c = self.chunk_of(&col, (cx, cy, cz));
            let all = |want: i16| match &c {
                Chunk::Uniform { solid, .. } => *solid == (want == SOLID),
                Chunk::Dense { dist, .. } => dist.iter().all(|&d| d == want),
            };
            if all(SOLID) {
                top = cz + 1;
            } else if !all(AIR) {
                top = cz + 1;
                made.push((cz, c));
            } else {
                made.push((cz, Chunk::AIR));
            }
        }
        // Air over the top of the ground is what an unheld chunk is anyway.
        made.retain(|(cz, _)| *cz < top);
        (made, top)
    }

    fn chunk_of(&self, col: &Column, key: Key) -> Chunk {
        let v = self.voxel;
        let (z0, z1) = (key.2 as f32 * CHUNK as f32 * v, (key.2 + 1) as f32 * CHUNK as f32 * v);
        if z0 > col.highest + crate::chunk::BAND * v + 16.0 {
            return Chunk::AIR;
        }
        let mut c = Chunk::dense_of(AIR, 0);
        let n = CHUNK as usize;
        let caves: Vec<&[[f32; 3]; 4]> = col
            .caves
            .iter()
            .filter(|c| {
                let low = c.iter().map(|p| p[2]).fold(f32::MAX, f32::min) - 16.0;
                let high = c.iter().map(|p| p[2]).fold(f32::MIN, f32::max) + 16.0;
                z1 > low && z0 < high
            })
            .collect();
        {
            let (dist, mat) = c.dense_mut();
            for iy in 0..n {
                for ix in 0..n {
                    let h = col.heights[iy * WIDE + ix];
                    let (hx, hy) = (col.heights[iy * WIDE + ix + 1], col.heights[(iy + 1) * WIDE + ix]);
                    let slope = (((hx - h) / v).powi(2) + ((hy - h) / v).powi(2)).sqrt();
                    let fall = (1.0 + slope * slope).sqrt();
                    let (x, y) = ((key.0 * CHUNK + ix as i32) as f32 * v, (key.1 * CHUNK + iy as i32) as f32 * v);
                    let top = self.cover(x, y, h, slope);
                    let rich = self.mountain(x, y);
                    for iz in 0..n {
                        let p = [x, y, (key.2 * CHUNK + iz as i32) as f32 * v];
                        let mut d = (p[2] - h) / fall;
                        let depth = h - p[2];
                        let mut m = if depth > 4.0 { ROCK } else if depth > 1.0 { SOIL } else { top };
                        let mut tunnel = f32::MAX;
                        for cave in &caves {
                            for k in 0..3 {
                                let wide = if k == 1 { 5.5 } else { 3.2 };
                                tunnel = tunnel.min(to_segment(p, cave[k], cave[k + 1]) - wide);
                            }
                        }
                        if tunnel < 6.0 {
                            let hollow = noise(p[0] * 0.19 + p[2] * 0.12, p[1] * 0.19 - p[2] * 0.10, 83);
                            let pitted = noise(p[0] * 0.52 - p[2] * 0.31, p[1] * 0.52 + p[2] * 0.37, 89) - 0.5;
                            let shelf = noise(p[0] * 0.07 + p[1] * 0.05, p[2] * 0.85, 97) - 0.5;
                            tunnel -= hollow * hollow * 3.4 + pitted * 1.1 + shelf * 0.7 - 0.35;
                            if -tunnel > d {
                                d = -tunnel;
                            }
                            if tunnel < 2.0 && depth > 1.5 {
                                m = ROCK;
                            }
                        }
                        if m == ROCK && depth > 4.0 {
                            // Seams everywhere; diamonds only far down under the mountains.
                            m = seam(p, depth, self.seed).unwrap_or(if depth > 40.0 && rich > 0.5 && pocket(p, self.seed) { DIAMOND } else { ROCK });
                        }
                        let i = index(ix, iy, iz);
                        dist[i] = q(d / v);
                        mat[i] = m;
                    }
                }
            }
        }
        c.compact();
        c
    }
}
