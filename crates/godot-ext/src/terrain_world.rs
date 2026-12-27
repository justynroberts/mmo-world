//! `TerrainWorld`: the `terrain` crate for Godot. Smooth ground with caves and overhangs that can
//! be dug and filled, meshed here so the editor needs no engine module.
//!
//! Godot is y up and the engine z up, so every point crosses as (x, up, y). That swap also turns the
//! crate's counter-clockwise triangles into the clockwise ones Godot draws, so indices go across as they are.

use godot::classes::{IRefCounted, RefCounted};
use godot::prelude::*;
use terrain::{Edit, Key, World};

use terrain::body::{Body, Climb, Felt, Place, Pool, Wish};
use terrain::demo::{GRASS, ROCK, SAND, SOIL};
use voxel_net::client::{looks, Client, Stage};
use voxel_net::msg::{pack_pitch, pack_yaw, Input};

#[derive(GodotClass)]
#[class(base = RefCounted)]
struct TerrainWorld {
    base: Base<RefCounted>,
    w: World,
    /// The demo's pond, and how high its land goes.
    pool: Option<Pool>,
    top: f32,
    body: Body,
    net: Option<Client>,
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
        Self { base, w: World::new(0.5), pool: None, top: 64.0, body: Body::default(), net: None }
    }
}

impl TerrainWorld {
    /// A body as Godot is given it, shown at `shown`.
    fn told(b: &Body, shown: [f32; 3], felt: Felt) -> VarDictionary {
        let mut d = VarDictionary::new();
        d.set("pos", to_godot(shown));
        d.set("vel", to_godot(b.vel));
        d.set("on_ground", b.on_ground);
        d.set("crouching", b.crouching);
        d.set("swimming", b.swimming);
        d.set("climbing", b.climb.is_some());
        if let Some(c) = b.climb {
            d.set("climb_from", to_godot(c.from));
            d.set("climb_to", to_godot(c.to));
            d.set("climb_t", c.t as f64);
        }
        d.set("landed", felt.landed as f64);
        d.set("splashed", felt.splashed as f64);
        d.set("climbed", felt.climbed);
        d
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
        let l = terrain::demo::layout(self.w.voxel, across.clamp(1, 64) as i32, up.clamp(1, 16) as i32, seed as u32);
        self.top = l.top;
        self.pool = Some(Pool::find(&self.w, l.hollow, l.top));
    }

    /// The pond in the demo's hollow: `at`, its middle at the surface, and `shore`, how far out the shore is along
    /// each of its spokes, the first towards +x and the rest round towards +z.
    #[func]
    fn pond(&self) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some(p) = &self.pool {
            d.set("at", to_godot(p.at));
            d.set("shore", &PackedFloat32Array::from(p.shore.as_slice()));
        }
        d
    }

    /// Moves a body on by `delta` seconds: the same code the server moves it by. `state` is what this gave last
    /// time (`pos` and `vel` are enough to begin with); `keys` as for `net_step`; `rocks` are what stands in the
    /// way besides the ground, as (middle, top, middle, how wide). Gives back the state, and what was felt: how fast
    /// it `landed` or `splashed` into water, and whether it has just `climbed` a ledge.
    #[func]
    fn step_body(&mut self, state: VarDictionary, keys: i64, yaw: f64, pitch: f64, rocks: PackedVector4Array, delta: f64) -> VarDictionary {
        let vec = |k: &str| state.get(k).and_then(|v| v.try_to::<Vector3>().ok()).map_or([0.0; 3], to_engine);
        let on = |k: &str| state.get(k).and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false);
        self.body = Body { pos: vec("pos"), vel: vec("vel"), on_ground: on("on_ground"), crouching: on("crouching"), swimming: on("swimming"), climb: None };
        if on("climbing") {
            let t = state.get("climb_t").and_then(|v| v.try_to::<f64>().ok()).unwrap_or(1.0) as f32;
            self.body.climb = Some(Climb { from: vec("climb_from"), to: vec("climb_to"), t });
        }
        let rocks: Vec<[f32; 4]> = rocks.as_slice().iter().map(|r| [r.x, r.z, r.y, r.w]).collect();
        let wish = Wish { yaw: yaw as f32, pitch: pitch as f32, ..Input { keys: keys as u16, ..Default::default() }.wish() };
        let felt = self.body.step(&Place { world: &self.w, pool: self.pool.as_ref(), rocks: &rocks, top: self.top }, &wish, delta as f32);
        Self::told(&self.body, self.body.pos, felt)
    }

    /// Joins the world a `voxel-server` keeps at `server` ("host:port"). The ground must be as `fill_demo(16, 4, 7)`
    /// made it, with nothing done to it since. `server_key` is the key the server prints, to be sure it is that one
    /// ("" takes whoever answers). Returns what is wrong, or "".
    #[func]
    fn join(&mut self, server: GString, server_key: GString) -> GString {
        let pinned = match server_key.to_string().trim() {
            "" => None,
            k => match proto::secure::from_hex32(k) {
                Some(k) => Some(k),
                None => return "that is not a server's key".into(),
            },
        };
        match Client::new(server.to_string().as_str(), pinned, &self.w) {
            Ok(c) => {
                self.net = Some(c);
                "".into()
            }
            Err(e) => GString::from(&format!("cannot reach {server}: {e}")),
        }
    }

    /// Leaves it, and says so to the server.
    #[func]
    fn leave(&mut self) {
        if let Some(mut c) = self.net.take() {
            c.leave();
        }
    }

    /// One step in a joined world: call it 60 times a second. `keys` are the sum of: 1 ahead, 2 back, 4 left,
    /// 8 right, 16 jump, 32 crouch, 64 run, 128 dig, 256 fill, 512 smooth, 1024 flatten, 2048 lamp.
    /// Gives `stage` ("joining", "loading", "playing" or "lost"), `why` it was lost, how much has `loaded`, `changed`
    /// (chunks to mesh again), `ops` (what was done to the ground, each {what, at, radius, material}), and once
    /// playing, `body` as from `step_body`, `others` (each {id, pos, yaw, pitch, crouching, swimming, lamp}), `id`
    /// and `round_trip` in steps.
    #[func]
    fn net_step(&mut self, keys: i64, yaw: f64, pitch: f64, brush: f64, material: i64) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(c) = &mut self.net else {
            d.set("stage", "lost");
            d.set("why", "not joined");
            return d;
        };
        let input = Input {
            keys: keys as u16,
            yaw: pack_yaw(yaw as f32),
            pitch: pack_pitch(pitch as f32),
            brush: (brush * 4.0).round().clamp(0.0, 255.0) as u8,
            material: material.clamp(0, 255) as u8,
        };
        let news = c.step(&mut self.w, self.pool.as_ref(), self.top, input);
        d.set("changed", &Self::changed(news.changed));
        let mut ops = VarArray::new();
        for o in &news.ops {
            let mut e = VarDictionary::new();
            e.set("what", o.what as i64);
            e.set("at", to_godot(o.at));
            e.set("radius", o.radius as f64);
            e.set("material", o.material as i64);
            ops.push(&e.to_variant());
        }
        d.set("ops", &ops);
        match &c.stage {
            Stage::Joining => d.set("stage", "joining"),
            Stage::Loading(share) => {
                d.set("stage", "loading");
                d.set("loaded", *share as f64);
            }
            Stage::Lost(why) => {
                d.set("stage", "lost");
                d.set("why", why.as_str());
            }
            Stage::Playing => {
                d.set("stage", if c.placed() { "playing" } else { "joining" });
                d.set("body", &Self::told(&c.body, c.shown(), news.felt));
                d.set("id", c.id as i64);
                d.set("round_trip", c.tally.round_trip as i64);
                d.set("corrected", c.tally.corrected as i64);
                d.set("worst", c.tally.worst as f64);
                let mut others = VarArray::new();
                for o in c.others() {
                    let mut e = VarDictionary::new();
                    let (yaw, pitch) = looks(&o);
                    e.set("id", o.id as i64);
                    e.set("pos", to_godot(o.pos));
                    e.set("yaw", yaw as f64);
                    e.set("pitch", pitch as f64);
                    e.set("crouching", o.crouching);
                    e.set("swimming", o.swimming);
                    e.set("lamp", o.lamp);
                    others.push(&e.to_variant());
                }
                d.set("others", &others);
            }
        }
        d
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
            let k = m.shares[i];
            colors.push(Color::from_rgba(k[GRASS as usize], k[SOIL as usize], k[ROCK as usize], k[SAND as usize]));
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
