//! The chunks of a map, and the questions movement and tools ask of them.

use crate::chunk::{dq, index, q, Chunk, Key, AIR, CHUNK, SOLID};
use crate::Vec3;
use crate::land::Land;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;

/// A map's ground. A chunk nobody has filled is open air.
#[derive(Clone)]
pub struct World {
    /// Edge of one voxel in world units.
    pub voxel: f32,
    chunks: HashMap<Key, Chunk>,
    /// Chunks lower than this many chunks up that nobody has filled are solid ground of this
    /// material, not air: the world has a floor, and no underside to mesh.
    bedrock: Option<(i32, u8)>,
    /// A country too big to hold: the ground is made from this a column of chunks at a time, where somebody is,
    /// and let go of behind them. Only what has been changed is the world's own to keep.
    land: Option<Arc<Land>>,
    /// The columns of the country held now, each with the chunk level its open air starts at: a chunk of such a
    /// column that is not held is solid rock below that and air from there up.
    columns: HashMap<(i32, i32), i32>,
    /// Chunks of the country somebody has changed.
    edited: HashSet<Key>,
    /// What has just come down of what was built, for whoever draws it falling: where each block of it was,
    /// and what it was of. Taken with `take_fell`; no more than `FELL_MOST` are kept (a server never asks).
    fell: Vec<(Vec3, u8)>,
}

/// The most fallen blocks kept for drawing.
pub const FELL_MOST: usize = 120;

/// A sample position split into its chunk and its place inside it.
#[inline]
fn split(i: i32) -> (i32, usize) {
    (i.div_euclid(CHUNK), i.rem_euclid(CHUNK) as usize)
}

impl World {
    pub fn new(voxel: f32) -> World {
        assert!(voxel > 0.0, "voxel size must be positive");
        World { voxel, chunks: HashMap::new(), bedrock: None, land: None, columns: HashMap::new(), edited: HashSet::new(), fell: Vec::new() }
    }

    /// What has come down since this was last asked: see `fell`.
    pub fn take_fell(&mut self) -> Vec<(Vec3, u8)> {
        std::mem::take(&mut self.fell)
    }

    pub(crate) fn note_fell(&mut self, at: Vec3, material: u8) {
        if self.fell.len() < FELL_MOST {
            self.fell.push((at, material));
        }
    }

    /// Makes every unfilled chunk below `level` (in whole chunks, up) solid ground of `material`.
    pub fn set_bedrock(&mut self, level: i32, material: u8) {
        self.bedrock = Some((level, material));
    }

    /// A world that is a country: nothing of it held yet.
    pub fn of(land: Land) -> World {
        let mut w = World::new(land.voxel);
        w.bedrock = Some((0, crate::demo::ROCK));
        w.land = Some(Arc::new(land));
        w
    }

    pub fn land(&self) -> Option<&Land> {
        self.land.as_deref()
    }

    /// Makes a column of the country and holds it. Chunks changed before and still held are left as they are.
    pub fn load_column(&mut self, cx: i32, cy: i32) {
        let Some(land) = self.land.clone() else { return };
        if self.columns.contains_key(&(cx, cy)) {
            return;
        }
        let (made, top) = land.column_chunks(cx, cy);
        self.put_column(cx, cy, made, top);
    }

    /// Holds a column of the country made elsewhere (`Land::column_chunks`, on another thread).
    pub fn put_column(&mut self, cx: i32, cy: i32, made: Vec<(i32, Chunk)>, top: i32) {
        if self.land.is_none() || self.columns.contains_key(&(cx, cy)) {
            return;
        }
        for (cz, c) in made {
            self.chunks.entry((cx, cy, cz)).or_insert(c);
        }
        self.columns.insert((cx, cy), top);
    }

    pub fn has_column(&self, cx: i32, cy: i32) -> bool {
        self.columns.contains_key(&(cx, cy))
    }

    /// The levels of a column that hold anything.
    pub fn levels(&self, cx: i32, cy: i32) -> Vec<i32> {
        self.chunks.keys().filter(|k| (k.0, k.1) == (cx, cy)).map(|k| k.2).collect()
    }

    /// The columns held.
    pub fn columns(&self) -> Vec<(i32, i32)> {
        self.columns.keys().copied().collect()
    }

    pub fn columns_held(&self) -> usize {
        self.columns.len()
    }

    /// Lets go of a column: all of it but what somebody has changed, which is not to be had again from the seed.
    pub fn drop_column(&mut self, cx: i32, cy: i32) {
        if self.columns.remove(&(cx, cy)).is_some() {
            let edited = &self.edited;
            self.chunks.retain(|k, _| (k.0, k.1) != (cx, cy) || edited.contains(k));
        }
    }

    /// Lets go of a column and of what was changed in it too: for those who are told what has been changed by
    /// somebody who keeps it.
    pub fn forget_column(&mut self, cx: i32, cy: i32) {
        self.columns.remove(&(cx, cy));
        self.chunks.retain(|k, _| (k.0, k.1) != (cx, cy));
        self.edited.retain(|k| (k.0, k.1) != (cx, cy));
    }

    /// Puts a chunk of a country back as the land made it. (A world held whole has no land to ask, and is
    /// left alone: it is as it was made until it is told otherwise.)
    pub fn reset(&mut self, key: Key) {
        if self.land.is_none() {
            return;
        }
        self.edited.remove(&key);
        if self.columns.contains_key(&(key.0, key.1)) {
            let fresh = self.untouched(key);
            self.chunks.insert(key, fresh);
        } else {
            self.chunks.remove(&key);
        }
    }

    /// Whether anything has been done to a chunk of a country.
    pub fn is_edited(&self, key: Key) -> bool {
        self.edited.contains(&key)
    }

    /// Lets go of chunks made only to be looked at, in columns that are not held.
    pub fn tidy(&mut self) {
        if self.land.is_some() {
            let (columns, edited) = (&self.columns, &self.edited);
            self.chunks.retain(|k, _| columns.contains_key(&(k.0, k.1)) || edited.contains(k));
        }
    }

    /// Whether a chunk is the same here as in another world, held in either or not.
    pub fn same_at(&self, other: &World, key: Key) -> bool {
        self.held(key) == other.held(key)
    }

    /// The columns a change of `radius` at `center` can touch.
    pub fn columns_of(&self, center: Vec3, radius: f32) -> [[i32; 2]; 2] {
        let reach = radius / self.voxel + crate::chunk::BAND + 2.0;
        let lo = |k: usize| (((center[k] / self.voxel) - reach).floor() as i32).div_euclid(CHUNK);
        let hi = |k: usize| (((center[k] / self.voxel) + reach).ceil() as i32).div_euclid(CHUNK);
        [[lo(0), lo(1)], [hi(0), hi(1)]]
    }

    /// Holds every chunk a change of `radius` at `center` can touch as the country really is there, ore and
    /// all: deep rock is not made until something is about to be done to it.
    pub fn realise(&mut self, center: Vec3, radius: f32) {
        let Some(land) = self.land.clone() else { return };
        let reach = radius / self.voxel + crate::chunk::BAND + 2.0;
        let c = [center[0] / self.voxel, center[1] / self.voxel, center[2] / self.voxel];
        let lo: [i32; 3] = std::array::from_fn(|i| ((c[i] - reach).floor() as i32).div_euclid(CHUNK));
        let hi: [i32; 3] = std::array::from_fn(|i| ((c[i] + reach).ceil() as i32).div_euclid(CHUNK));
        for cz in lo[2].max(0)..=hi[2] {
            for cy in lo[1]..=hi[1] {
                for cx in lo[0]..=hi[0] {
                    self.chunks.entry((cx, cy, cz)).or_insert_with(|| land.chunk((cx, cy, cz)));
                }
            }
        }
    }

    /// Everything that has been done to the country, as bytes: each changed chunk whole. With the seed it is
    /// the whole world.
    pub fn changed_bytes(&self) -> Vec<u8> {
        let mut out = Vec::new();
        for key in self.edited() {
            let Some(c) = self.chunks.get(&key) else { continue };
            for k in [key.0, key.1, key.2] {
                out.extend(k.to_le_bytes());
            }
            match c {
                Chunk::Uniform { solid, material } => out.extend([0, *solid as u8, *material]),
                Chunk::Dense { dist, mat } => {
                    out.push(1);
                    out.extend(dist.iter().flat_map(|d| d.to_le_bytes()));
                    out.extend(mat.iter());
                }
            }
        }
        out
    }

    /// Puts back what `changed_bytes` gave. Says how many chunks, or nothing if the bytes are not that.
    pub fn restore_changed(&mut self, bytes: &[u8]) -> Option<usize> {
        let volume = crate::chunk::VOLUME;
        let (mut at, mut made) = (0, Vec::new());
        while at < bytes.len() {
            let head = bytes.get(at..at + 13)?;
            let k = |i: usize| i32::from_le_bytes(head[i * 4..i * 4 + 4].try_into().unwrap());
            let key = (k(0), k(1), k(2));
            at += 13;
            let chunk = match head[12] {
                0 => {
                    let b = bytes.get(at..at + 2)?;
                    at += 2;
                    Chunk::Uniform { solid: b[0] != 0, material: b[1] }
                }
                1 => {
                    let d = bytes.get(at..at + volume * 2)?;
                    let m = bytes.get(at + volume * 2..at + volume * 3)?;
                    at += volume * 3;
                    Chunk::Dense {
                        dist: d.chunks(2).map(|b| i16::from_le_bytes([b[0], b[1]])).collect(),
                        mat: m.to_vec().into_boxed_slice(),
                    }
                }
                _ => return None,
            };
            made.push((key, chunk));
        }
        let n = made.len();
        for (key, chunk) in made {
            self.chunks.insert(key, chunk);
            self.edited.insert(key);
        }
        Some(n)
    }

    /// The chunks of the country that have been changed, in a fixed order.
    pub fn edited(&self) -> Vec<Key> {
        let mut k: Vec<Key> = self.edited.iter().copied().collect();
        k.sort_unstable();
        k
    }

    /// What a chunk is before anybody fills or edits it.
    fn untouched(&self, key: Key) -> Chunk {
        if let (Some(land), true) = (&self.land, key.2 >= 0) {
            return land.chunk(key);
        }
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
                _ => match self.columns.get(&(cx, cy)) {
                    Some(&top) if cz < top => (SOLID, crate::demo::ROCK),
                    _ => (AIR, 0),
                },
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
        let (d, m) = self.chunk_mut((cx, cy, cz)).dense_mut();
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
        World { voxel: self.voxel, chunks, bedrock: self.bedrock, land: self.land.clone(), columns: self.columns.clone(), edited: HashSet::new(), fell: Vec::new() }
    }

    /// A chunk as it stands, whether or not anything has been written there.
    pub(crate) fn held(&self, key: Key) -> Chunk {
        self.chunks.get(&key).cloned().unwrap_or_else(|| self.untouched(key))
    }

    pub(crate) fn chunk_mut(&mut self, key: Key) -> &mut Chunk {
        if !self.chunks.contains_key(&key) {
            let fresh = self.untouched(key);
            self.chunks.insert(key, fresh);
        }
        if self.land.is_some() {
            self.edited.insert(key);
        }
        self.chunks.get_mut(&key).unwrap()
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
            if if self.land.is_some() { !self.edited.contains(&key) } else { *c == self.untouched(key) } {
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
