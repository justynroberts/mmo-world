//! `TerrainWorld`: the `terrain` crate for Godot. Smooth ground with caves and overhangs that can
//! be dug and filled, meshed here so the editor needs no engine module.
//!
//! Godot is y up and the engine z up, so every point crosses as (x, up, y). That swap also turns the
//! crate's counter-clockwise triangles into the clockwise ones Godot draws, so indices go across as they are.

use godot::classes::{IRefCounted, RefCounted};
use godot::prelude::*;
use terrain::{Edit, Key, World};

use terrain::demo::{GRASS, ROCK, SAND, SOIL};

#[derive(GodotClass)]
#[class(base = RefCounted)]
struct TerrainWorld {
    base: Base<RefCounted>,
    w: World,
}

#[inline]
fn to_engine(p: Vector3) -> [f32; 3] {
    [p.x, p.z, p.y]
}
#[inline]
fn to_godot(p: [f32; 3]) -> Vector3 {
    Vector3::new(p[0], p[2], p[1])
}
#[inline]
fn key_to_godot(k: Key) -> Vector3i {
    Vector3i::new(k.0, k.2, k.1)
}
#[inline]
fn key_to_engine(k: Vector3i) -> Key {
    (k.x, k.z, k.y)
}

#[godot_api]
impl IRefCounted for TerrainWorld {
    fn init(base: Base<RefCounted>) -> Self {
        Self { base, w: World::new(0.5) }
    }
}

#[godot_api]
impl TerrainWorld {
    /// Starts an empty world with voxels of this size in world units (0.5 by default).
    #[func]
    fn reset(&mut self, voxel: f64) {
        self.w = World::new((voxel as f32).max(0.05));
    }

    /// The voxel size in world units.
    #[func]
    fn voxel(&self) -> f64 {
        self.w.voxel as f64
    }

    /// How wide one chunk is in world units.
    #[func]
    fn chunk_size(&self) -> f64 {
        (self.w.voxel * terrain::CHUNK as f32) as f64
    }

    /// Fills `across` x `across` chunks of ground, `up` chunks high, with a test landscape: rolling
    /// hills, a sandy hollow, a crag with an overhang and a cave that runs in from a hillside, down
    /// and back out. The same `seed` gives the same ground.
    #[func]
    fn fill_demo(&mut self, across: i64, up: i64, seed: i64) {
        terrain::demo::fill(&mut self.w, across.clamp(1, 64) as i32, up.clamp(1, 16) as i32, seed as u32);
    }

    /// Every chunk that holds ground or surface, as (x, up, y) in whole chunks.
    #[func]
    fn chunks(&self) -> Array<Vector3i> {
        let mut out = Array::new();
        for k in self.w.keys() {
            out.push(key_to_godot(k));
        }
        out
    }

    /// One chunk's surface, ready for `ArrayMesh.add_surface_from_arrays`: `vertices`, `normals`,
    /// `colors` and `indices`. A colour's four channels are how much of grass, soil, rock and sand
    /// the vertex is (one of them 1), so the shader blends between neighbours. Empty where there is no surface.
    #[func]
    fn mesh(&self, chunk: Vector3i) -> VarDictionary {
        let m = terrain::mesh_chunk(&self.w, key_to_engine(chunk));
        let mut d = VarDictionary::new();
        if m.is_empty() {
            return d;
        }
        let mut vertices = PackedVector3Array::new();
        let mut normals = PackedVector3Array::new();
        let mut colors = PackedColorArray::new();
        let mut indices = PackedInt32Array::new();
        for i in 0..m.positions.len() {
            vertices.push(to_godot(m.positions[i]));
            normals.push(to_godot(m.normals[i]));
            let k = m.materials[i];
            colors.push(Color::from_rgba(
                (k == GRASS) as u8 as f32,
                (k == SOIL) as u8 as f32,
                (k == ROCK || k > SAND) as u8 as f32,
                (k == SAND) as u8 as f32,
            ));
        }
        for i in &m.indices {
            indices.push(*i as i32);
        }
        d.set("vertices", &vertices);
        d.set("normals", &normals);
        d.set("colors", &colors);
        d.set("indices", &indices);
        d.set("triangles", m.triangles() as i64);
        d
    }

    fn changed(keys: Vec<Key>) -> Array<Vector3i> {
        let mut out = Array::new();
        for k in keys {
            out.push(key_to_godot(k));
        }
        out
    }

    /// Takes a ball of ground away. Returns the chunks to mesh again.
    #[func]
    fn dig(&mut self, at: Vector3, radius: f64) -> Array<Vector3i> {
        Self::changed(self.w.apply(&Edit::dig(to_engine(at), radius as f32)))
    }

    /// Adds a ball of ground of a material (0 grass, 1 soil, 2 rock, 3 sand). Returns the chunks to mesh again.
    #[func]
    fn fill(&mut self, at: Vector3, radius: f64, material: i64) -> Array<Vector3i> {
        Self::changed(self.w.apply(&Edit::fill(to_engine(at), radius as f32, material.clamp(0, 255) as u8)))
    }

    /// Changes what the ground in a ball is made of. Returns the chunks to mesh again.
    #[func]
    fn paint(&mut self, at: Vector3, radius: f64, material: i64) -> Array<Vector3i> {
        Self::changed(self.w.apply(&Edit::paint(to_engine(at), radius as f32, material.clamp(0, 255) as u8)))
    }

    /// Eases lumps and edges in a ball, `strength` 0 to 1. Returns the chunks to mesh again.
    #[func]
    fn smooth(&mut self, at: Vector3, radius: f64, strength: f64) -> Array<Vector3i> {
        Self::changed(self.w.apply(&Edit::smooth(to_engine(at), radius as f32, strength as f32)))
    }

    /// Draws the ground in a ball towards level at the height of its middle, `strength` 0 to 1; ground
    /// raised where there was air is `material`. Returns the chunks to mesh again.
    #[func]
    fn flatten(&mut self, at: Vector3, radius: f64, material: i64, strength: f64) -> Array<Vector3i> {
        Self::changed(self.w.apply(&Edit::flatten(to_engine(at), radius as f32, material.clamp(0, 255) as u8, strength as f32)))
    }

    /// Lets loose ground within `radius` of a point slump towards its angle of repose for `rounds`
    /// rounds: sand, soil and turf fall in, rock holds. Call it again each tick or so after an edit
    /// until it returns nothing, which is the ground come to rest. Returns the chunks to mesh again.
    #[func]
    fn settle(&mut self, at: Vector3, radius: f64, rounds: i64) -> Array<Vector3i> {
        Self::changed(self.w.settle(to_engine(at), radius as f32, rounds.clamp(1, 32) as u32, &terrain::demo::repose))
    }

    /// Makes every unfilled chunk below `level` chunks up solid ground of `material`: a floor to the world.
    #[func]
    fn set_bedrock(&mut self, level: i64, material: i64) {
        self.w.set_bedrock(level as i32, material.clamp(0, 255) as u8);
    }

    /// What the ground is made of under a point, within `reach` below it (0 grass, 1 soil, 2 rock,
    /// 3 sand), or -1 over a drop deeper than that.
    #[func]
    fn material_under(&self, at: Vector3, reach: f64) -> i64 {
        match self.w.material_under(to_engine(at), reach as f32) {
            Some(m) => m as i64,
            None => -1,
        }
    }

    /// How shut in a point is: x is the share of nine ways out (up, the sides and overhead) that meet
    /// ground within `reach` (near 0 on open ground, 1 in a cave), y how far away that ground is on average.
    #[func]
    fn enclosure(&self, at: Vector3, reach: f64) -> Vector2 {
        let (share, near) = self.w.enclosure(to_engine(at), reach as f32);
        Vector2::new(share, near)
    }

    /// Distance from a point to the surface, negative in the ground. No more than 4 voxels either way.
    #[func]
    fn distance(&self, at: Vector3) -> f64 {
        self.w.distance(to_engine(at)) as f64
    }

    /// Which way is out of the ground at a point.
    #[func]
    fn normal(&self, at: Vector3) -> Vector3 {
        to_godot(self.w.gradient(to_engine(at)))
    }

    /// How far along a ray the ground is, or -1 if it is not within `reach`. `direction` need not be a unit vector.
    #[func]
    fn raycast(&self, from: Vector3, direction: Vector3, reach: f64) -> f64 {
        let len = direction.length();
        if len < 1e-6 {
            return -1.0;
        }
        match self.w.raycast(to_engine(from), to_engine(direction / len), reach as f32) {
            Some(t) => t as f64,
            None => -1.0,
        }
    }

    /// Where a ball of this radius ends up once it is moved out of the ground.
    #[func]
    fn push_out(&self, at: Vector3, radius: f64) -> Vector3 {
        to_godot(self.w.push_out(to_engine(at), radius as f32))
    }

    /// How many chunks are full grids, the ones that cost memory.
    #[func]
    fn dense_chunks(&self) -> i64 {
        self.w.dense_count() as i64
    }

    /// The same for two worlds exactly when their ground is the same.
    #[func]
    fn digest(&self) -> GString {
        GString::from(&format!("{:016x}", self.w.digest()))
    }
}
