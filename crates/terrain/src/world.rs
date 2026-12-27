//! The chunks of a map, and the questions movement and tools ask of them.

use crate::chunk::{dq, index, q, Chunk, Key, AIR, CHUNK, SOLID};
use crate::Vec3;
use std::collections::HashMap;

/// A map's ground. A chunk nobody has filled is open air.
#[derive(Clone)]
pub struct World {
    /// Edge of one voxel in world units.
    pub voxel: f32,
    chunks: HashMap<Key, Chunk>,
    /// Chunks lower than this many chunks up that nobody has filled are solid ground of this
    /// material, not air: the world has a floor, and no underside to mesh.
    bedrock: Option<(i32, u8)>,
}

/// A sample position split into its chunk and its place inside it.
#[inline]
fn split(i: i32) -> (i32, usize) {
    (i.div_euclid(CHUNK), i.rem_euclid(CHUNK) as usize)
}

impl World {
    pub fn new(voxel: f32) -> World {
        assert!(voxel > 0.0, "voxel size must be positive");
        World { voxel, chunks: HashMap::new(), bedrock: None }
    }

    /// Makes every unfilled chunk below `level` (in whole chunks, up) solid ground of `material`.
    pub fn set_bedrock(&mut self, level: i32, material: u8) {
        self.bedrock = Some((level, material));
    }

    /// What a chunk is before anybody fills or edits it.
    fn untouched(&self, key: Key) -> Chunk {
        match self.bedrock {
            Some((level, material)) if key.2 < level => Chunk::Uniform { solid: true, material },
            _ => Chunk::AIR,
        }
    }

    /// The chunk a sample is in.
    #[inline]
    pub fn key_of(x: i32, y: i32, z: i32) -> Key {
        (x.div_euclid(CHUNK), y.div_euclid(CHUNK), z.div_euclid(CHUNK))
    }

    /// The stored distance and the material at a sample.
    #[inline]
    pub fn sample(&self, x: i32, y: i32, z: i32) -> (i16, u8) {
        let ((cx, lx), (cy, ly), (cz, lz)) = (split(x), split(y), split(z));
        match self.chunks.get(&(cx, cy, cz)) {
            Some(c) => c.get(index(lx, ly, lz)),
            None => match self.bedrock {
                Some((level, material)) if cz < level => (SOLID, material),
                _ => (AIR, 0),
            },
        }
    }

    /// The distance at a sample, in voxels.
    #[inline]
    pub fn voxels_at(&self, x: i32, y: i32, z: i32) -> f32 {
        dq(self.sample(x, y, z).0)
    }

    /// Writes one sample.
    pub fn set(&mut self, x: i32, y: i32, z: i32, dist: i16, material: u8) {
        let ((cx, lx), (cy, ly), (cz, lz)) = (split(x), split(y), split(z));
        let fresh = self.untouched((cx, cy, cz));
        let (d, m) = self.chunks.entry((cx, cy, cz)).or_insert(fresh).dense_mut();
        let i = index(lx, ly, lz);
        d[i] = dist;
        m[i] = material;
    }

    /// Fills whole chunks, `lo` to `hi` inclusive, from a function of world position that gives
    /// the distance to the surface in world units (negative in the ground) and the material.
    /// Chunks that turn out to be all air or all one ground are kept as a single value.
    pub fn fill(&mut self, lo: Key, hi: Key, f: impl Fn(Vec3) -> (f32, u8)) {
        let n = CHUNK as usize;
        for cz in lo.2..=hi.2 {
            for cy in lo.1..=hi.1 {
                for cx in lo.0..=hi.0 {
                    let mut c = Chunk::dense_of(AIR, 0);
                    {
                        let (dist, mat) = c.dense_mut();
                        for z in 0..n {
                            for y in 0..n {
                                for x in 0..n {
                                    let p = [
                                        (cx * CHUNK + x as i32) as f32 * self.voxel,
                                        (cy * CHUNK + y as i32) as f32 * self.voxel,
                                        (cz * CHUNK + z as i32) as f32 * self.voxel,
                                    ];
                                    let (d, m) = f(p);
                                    let i = index(x, y, z);
                                    dist[i] = q(d / self.voxel);
                                    mat[i] = m;
                                }
                            }
                        }
                    }
                    c.compact();
                    self.chunks.insert((cx, cy, cz), c);
                }
            }
        }
    }

    pub fn chunk(&self, key: Key) -> Option<&Chunk> {
        self.chunks.get(&key)
    }

    /// A copy of only these chunks, for work on another thread.
    pub fn only(&self, keys: &[Key]) -> World {
        let chunks = keys.iter().filter_map(|k| Some((*k, self.chunks.get(k)?.clone()))).collect();
        World { voxel: self.voxel, chunks, bedrock: self.bedrock }
    }

    /// A chunk as it stands, whether or not anything has been written there.
    pub(crate) fn held(&self, key: Key) -> Chunk {
        self.chunks.get(&key).cloned().unwrap_or_else(|| self.untouched(key))
    }

    pub(crate) fn chunk_mut(&mut self, key: Key) -> &mut Chunk {
        let fresh = self.untouched(key);
        self.chunks.entry(key).or_insert(fresh)
    }

    /// Every chunk held, in a fixed order.
    pub fn keys(&self) -> Vec<Key> {
        let mut k: Vec<Key> = self.chunks.keys().copied().collect();
        k.sort_unstable();
        k
    }

    /// How many chunks are full grids (the ones that cost memory).
    pub fn dense_count(&self) -> usize {
        self.chunks.values().filter(|c| !c.is_uniform()).count()
    }

    /// Distance to the surface at a point, in world units, negative in the ground. It is exact
    /// near the surface and no more than `BAND` voxels either way away from it.
    pub fn distance(&self, p: Vec3) -> f32 {
        let g = [p[0] / self.voxel, p[1] / self.voxel, p[2] / self.voxel];
        let f = [g[0].floor(), g[1].floor(), g[2].floor()];
        let (x, y, z) = (f[0] as i32, f[1] as i32, f[2] as i32);
        let (tx, ty, tz) = (g[0] - f[0], g[1] - f[1], g[2] - f[2]);
        let d = |dx: i32, dy: i32, dz: i32| self.voxels_at(x + dx, y + dy, z + dz);
        let lerp = |a: f32, b: f32, t: f32| a + (b - a) * t;
        let x00 = lerp(d(0, 0, 0), d(1, 0, 0), tx);
        let x10 = lerp(d(0, 1, 0), d(1, 1, 0), tx);
        let x01 = lerp(d(0, 0, 1), d(1, 0, 1), tx);
        let x11 = lerp(d(0, 1, 1), d(1, 1, 1), tx);
        lerp(lerp(x00, x10, ty), lerp(x01, x11, ty), tz) * self.voxel
    }

    /// Which way is out of the ground at a point: a unit vector, straight up where the field is flat.
    pub fn gradient(&self, p: Vec3) -> Vec3 {
        let h = 0.5 * self.voxel;
        let g = [
            self.distance([p[0] + h, p[1], p[2]]) - self.distance([p[0] - h, p[1], p[2]]),
            self.distance([p[0], p[1] + h, p[2]]) - self.distance([p[0], p[1] - h, p[2]]),
            self.distance([p[0], p[1], p[2] + h]) - self.distance([p[0], p[1], p[2] - h]),
        ];
        let len = (g[0] * g[0] + g[1] * g[1] + g[2] * g[2]).sqrt();
        if len < 1e-6 {
            [0.0, 0.0, 1.0]
        } else {
            [g[0] / len, g[1] / len, g[2] / len]
        }
    }

    /// How far along a ray the ground is, if it is within `max`. `dir` must be a unit vector.
    /// A ray that starts in the ground hits at 0.
    pub fn raycast(&self, origin: Vec3, dir: Vec3, max: f32) -> Option<f32> {
        let (near, least) = (0.02 * self.voxel, 0.2 * self.voxel);
        let mut t = 0.0f32;
        let mut last = f32::MAX;
        while t <= max {
            let d = self.distance([origin[0] + dir[0] * t, origin[1] + dir[1] * t, origin[2] + dir[2] * t]);
            if d <= near {
                // Stepped past the surface: go back along the last step to where it was crossed.
                return Some(if d < 0.0 && last != f32::MAX && last > 0.0 { (t - least * (-d) / (last - d)).max(0.0) } else { t });
            }
            last = if d < least { d } else { f32::MAX };
            t += d.max(least);
        }
        None
    }

    /// Moves a ball of radius `r` at `p` out of the ground, if it is in it: the least it needs to
    /// go, along the way out. What a body's collision is built from.
    pub fn push_out(&self, mut p: Vec3, r: f32) -> Vec3 {
        for _ in 0..4 {
            let d = self.distance(p);
            if d >= r {
                break;
            }
            let n = self.gradient(p);
            let push = r - d;
            p = [p[0] + n[0] * push, p[1] + n[1] * push, p[2] + n[2] * push];
        }
        p
    }

    /// What the ground is made of under a point: the first ground met going down from it, within
    /// `reach`. `None` over a drop deeper than that.
    pub fn material_under(&self, p: Vec3, reach: f32) -> Option<u8> {
        let (x, y) = ((p[0] / self.voxel).round() as i32, (p[1] / self.voxel).round() as i32);
        let z0 = (p[2] / self.voxel).ceil() as i32;
        let steps = (reach / self.voxel).ceil() as i32;
        for z in (z0 - steps..=z0).rev() {
            let (d, m) = self.sample(x, y, z);
            if d < 0 {
                return Some(m);
            }
        }
        None
    }

    /// How shut in a point is: of nine ways out (straight up, the four sides and the four corners
    /// overhead), the share that meet ground within `reach`, and how far away it is on average
    /// along those that do. Open ground is near 0, a hollow or a hillside a little more, a cave 1.
    /// The ground underfoot is not counted: everywhere has that. What reverb and the sound of the
    /// open air are set from.
    pub fn enclosure(&self, p: Vec3, reach: f32) -> (f32, f32) {
        const D: f32 = 0.577_350_26;
        const WAYS: [[f32; 3]; 9] = [
            [0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, -1.0, 0.0],
            [D, D, D], [-D, D, D], [D, -D, D], [-D, -D, D],
        ];
        let (mut hits, mut sum) = (0.0f32, 0.0f32);
        for way in WAYS {
            if let Some(t) = self.raycast(p, way, reach) {
                hits += 1.0;
                sum += t;
            }
        }
        (hits / WAYS.len() as f32, if hits > 0.0 { sum / hits } else { reach })
    }

    /// A number that is the same for two worlds exactly when their ground is the same.
    pub fn digest(&self) -> u64 {
        let mut h = 0xcbf2_9ce4_8422_2325u64;
        let mut eat = |bytes: &[u8]| {
            for &b in bytes {
                h ^= b as u64;
                h = h.wrapping_mul(0x0000_0100_0000_01b3);
            }
        };
        if let Some((level, material)) = self.bedrock {
            eat(&level.to_le_bytes());
            eat(&[material]);
        }
        for key in self.keys() {
            let c = &self.chunks[&key];
            // A chunk that is as it would be untouched says nothing, held or not.
            if *c == self.untouched(key) {
                continue;
            }
            eat(&key.0.to_le_bytes());
            eat(&key.1.to_le_bytes());
            eat(&key.2.to_le_bytes());
            match c {
                Chunk::Uniform { solid, material } => eat(&[0, *solid as u8, *material]),
                Chunk::Dense { dist, mat } => {
                    eat(&[1]);
                    for d in dist.iter() {
                        eat(&d.to_le_bytes());
                    }
                    eat(mat);
                }
            }
        }
        h
    }
}
