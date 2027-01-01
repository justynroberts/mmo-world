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
    /// Unit squares that water has been let in to, and its level there (`water_again`).
    flooded: std::collections::HashMap<(i32, i32), f32>,
    /// The demo's pond, and how high its land goes.
    pool: Option<Pool>,
    top: f32,
    body: Body,
    net: Option<Client>,
    /// What is carried, alone: see `bag`.
    bag: terrain::bag::Bag,
    /// What has been made and is known, alone: see `kit`. A thing to ask the server to make, and what has come to
    /// be known since `learned` was last asked.
    kit: terrain::craft::Kit,
    make_next: Option<u8>,
    trade_next: Option<u8>,
    news_known: u8,
    news_owned: u32,
    emote: u8,
    /// The country's ground coming in round the player: see `stream`.
    stream: Option<Stream>,
    /// Maps of it being drawn on other threads: see `chart_ask`.
    charter: Option<Charter>,
}

/// Columns of a country being made on other threads, nearest first, and which have been handed over for meshing.
struct Stream {
    jobs: std::sync::Arc<std::sync::Mutex<Vec<(i32, i32)>>>,
    done: std::sync::mpsc::Receiver<(i32, i32, Vec<(i32, terrain::Chunk)>, i32, Vec<f32>, Vec<terrain::land::Tree>)>,
    asked: std::collections::HashSet<(i32, i32)>,
    offered: std::collections::HashSet<(i32, i32)>,
}

/// The surface of the lakes and rivers over one column of chunks, in squares a unit across: for each corner of
/// each square with water in it, where it is (x, up, z) and which way the water runs (2). The sea is not in it:
/// that is one sheet everywhere.
fn water_of(land: &terrain::land::Land, cx: i32, cy: i32) -> Vec<f32> {
    let at = terrain::flood::corners(land, None, cx, cy);
    terrain::flood::sheet(land, &at, cx, cy).chunks(5).flat_map(|v| [v[0], v[2], v[1], v[3], v[4]]).collect()
}

/// A map asked for: which it is, the square of the country it is of and how many dots each way.
type ChartJob = (i64, f32, f32, f32, usize);
/// And one drawn: its heights and its look (`terrain::chart::rows`).
type ChartDone = (ChartJob, Vec<f32>, Vec<u8>);

/// Maps of the country drawn off the game's thread, one at a time, in bands on a few threads at once.
struct Charter {
    jobs: std::sync::Arc<std::sync::Mutex<std::collections::VecDeque<ChartJob>>>,
    done: std::sync::mpsc::Receiver<ChartDone>,
}

impl Charter {
    fn new(land: terrain::land::Land) -> Charter {
        let jobs = std::sync::Arc::new(std::sync::Mutex::new(std::collections::VecDeque::<ChartJob>::new()));
        let (tx, done) = std::sync::mpsc::channel();
        let waiting = std::sync::Arc::downgrade(&jobs);
        std::thread::spawn(move || loop {
            // Gone with the world it was for.
            let Some(jobs) = waiting.upgrade() else { return };
            let job = jobs.lock().unwrap().pop_front();
            drop(jobs);
            let Some(job) = job else {
                std::thread::sleep(std::time::Duration::from_millis(15));
                continue;
            };
            let (_, x0, y0, span, n) = job;
            // The ground coming in round the player has the other threads: a map can wait a moment longer.
            let hands = if n > 600 { 3 } else { 1 };
            let each = n.div_ceil(hands);
            let bands: Vec<(Vec<f32>, Vec<u8>)> = std::thread::scope(|s| {
                let land = &land;
                let going: Vec<_> = (0..hands)
                    .map(|k| s.spawn(move || terrain::chart::rows(land, x0, y0, span, n, (k * each).min(n), ((k + 1) * each).min(n))))
                    .collect();
                going.into_iter().map(|g| g.join().unwrap()).collect()
            });
            let (mut high, mut look) = (Vec::with_capacity(n * n * 2), Vec::with_capacity(n * n * 4));
            for (h, l) in bands {
                high.extend(h);
                look.extend(l);
            }
            if tx.send((job, high, look)).is_err() {
                return;
            }
        });
        Charter { jobs, done }
    }
}

impl Stream {
    fn new(land: terrain::land::Land) -> Stream {
        let jobs = std::sync::Arc::new(std::sync::Mutex::new(Vec::<(i32, i32)>::new()));
        let (tx, done) = std::sync::mpsc::channel();
        let workers = std::thread::available_parallelism().map_or(2, |n| n.get().saturating_sub(2)).clamp(1, 6);
        for _ in 0..workers {
            let (jobs, tx, land) = (jobs.clone(), tx.clone(), land.clone());
            std::thread::spawn(move || loop {
                // The nearest is kept last.
                let job = jobs.lock().unwrap().pop();
                match job {
                    Some((cx, cy)) => {
                        let (made, top) = land.column_chunks(cx, cy);
                        if tx.send((cx, cy, made, top, water_of(&land, cx, cy), land.trees(cx, cy))).is_err() {
                            return; // the world it was for is gone
                        }
                    }
                    None => std::thread::sleep(std::time::Duration::from_millis(4)),
                }
            });
        }
        Stream { jobs, done, asked: Default::default(), offered: Default::default() }
    }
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
        Self { base, w: World::new(0.5), flooded: Default::default(), pool: None, top: 64.0, body: Body::default(), net: None, bag: terrain::bag::starting(), kit: Default::default(), make_next: None, trade_next: None, news_known: 0, news_owned: 0, emote: 0, stream: None, charter: None }
    }
}

impl TerrainWorld {
    /// The level of water let in to a digging at (x, z), if any has been.
    fn let_in(&self, x: f32, z: f32) -> Option<f32> {
        self.flooded.get(&(x.floor() as i32, z.floor() as i32)).copied()
    }

    /// Whether somebody standing at `at` is by the trader.
    fn by_trader(&self, at: Vector3) -> bool {
        let post = self.post();
        post.w != 0.0 && at.distance_to(Vector3::new(post.x, post.y, post.z)) <= terrain::craft::TRADE_REACH
    }

    /// What has been made and is known: the server's word in a joined world.
    fn kit_now(&self) -> terrain::craft::Kit {
        self.net.as_ref().map_or(self.kit, |c| c.kit)
    }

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
        d.set("scaling", felt.scaling);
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

    /// Makes this world a country sixteen kilometres across (`terrain::land`), none of it held yet: `stream` brings
    /// in what is near. The sea stands at `sea_level`.
    #[func]
    fn country(&mut self, seed: i64) {
        let land = terrain::land::Land::new(seed as u32);
        self.w = World::of(land.clone());
        self.top = terrain::land::TOP;
        self.pool = None;
        self.stream = Some(Stream::new(land));
        self.charter = None;
    }

    #[func]
    fn is_country(&self) -> bool {
        self.w.land().is_some()
    }

    #[func]
    fn sea_level(&self) -> f64 {
        terrain::land::SEA as f64
    }

    /// Gentle ground near the middle of the country, to begin on.
    #[func]
    fn country_start(&self) -> Vector3 {
        self.w.land().map_or(Vector3::ZERO, |l| to_godot(l.start()))
    }

    /// What has just come down of what was built, to be drawn falling: [where it was, what it was of] each.
    #[func]
    fn take_fell(&mut self) -> VarArray {
        let mut all = VarArray::new();
        for (at, m) in self.w.take_fell() {
            let mut e = VarArray::new();
            e.push(&to_godot(at).to_variant());
            e.push(&(m as i64).to_variant());
            all.push(&e.to_variant());
        }
        all
    }

    /// What a miner of this kit feels under a place in the country: each seam they are practised enough to
    /// sense (`terrain::craft::SENSED_AT`), as [its name, how far down]. And `unfelt`: how many lie there that
    /// they are not yet miner enough to feel.
    #[func]
    fn prospect(&self, x: f64, z: f64) -> VarDictionary {
        let mut d = VarDictionary::new();
        let mut felt = VarArray::new();
        let mut unfelt = 0i64;
        if let Some(land) = self.w.land() {
            let level = self.kit_now().level(terrain::craft::MINING);
            for (m, depth) in land.seams_under(x as f32, z as f32) {
                let needs = terrain::craft::SENSED_AT.iter().find(|s| s.0 == m).map_or(u8::MAX, |s| s.1);
                if level >= needs {
                    let mut e = VarArray::new();
                    e.push(&GString::from(terrain::demo::NAMES[m as usize]).to_variant());
                    e.push(&(depth as f64).to_variant());
                    felt.push(&e.to_variant());
                } else {
                    unfelt += 1;
                }
            }
        }
        d.set("felt", &felt);
        d.set("unfelt", unfelt);
        d
    }

    /// How high the country's ground is at (x, z) as it was made, whatever has been dug there since.
    #[func]
    fn land_height(&self, x: f64, z: f64) -> f64 {
        self.w.land().map_or(0.0, |l| l.height(x as f32, z as f32) as f64)
    }

    /// A square of the country as it looks from far off: its heights alone, `cells` to a side, with a skirt hung
    /// from its edges so no gap shows against a coarser or finer square beside it. `vertices` are from the
    /// square's own corner (x0, 0, z0); `colors` are how much of grass, soil, rock and sand each is.
    #[func]
    fn far_tile(&self, x0: f64, z0: f64, size: f64, cells: i64) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(l) = self.w.land() else { return d };
        let n = cells.clamp(2, 128) as i32;
        let step = size as f32 / n as f32;
        // Heights one past the skirt each way, for the lie of the ground at the edges.
        let wide = (n + 5) as usize;
        let high: Vec<f32> = (0..wide * wide)
            .map(|k| {
                let (i, j) = ((k % wide) as i32 - 2, (k / wide) as i32 - 2);
                l.height(x0 as f32 + i as f32 * step, z0 as f32 + j as f32 * step)
            })
            .collect();
        let at = |i: i32, j: i32| high[(j + 2) as usize * wide + (i + 2) as usize];
        let (mut vertices, mut normals, mut colors, mut indices) = (PackedVector3Array::new(), PackedVector3Array::new(), PackedColorArray::new(), PackedInt32Array::new());
        let side = n + 3;
        let mut wets = PackedVector2Array::new();
        // How steep the ground is at each corner, and at the steepest of those round it: a cliff is rock to its
        // very edge and a little past, where by its own corners alone it faded out across one square in teeth.
        let mut steeps = PackedVector2Array::new();
        let tilt = |i: i32, j: i32| {
            let (dx, dz) = ((at(i + 1, j) - at(i - 1, j)) / (2.0 * step), (at(i, j + 1) - at(i, j - 1)) / (2.0 * step));
            (dx * dx + dz * dz).sqrt()
        };
        for j in -1..=n + 1 {
            for i in -1..=n + 1 {
                let (ci, cj) = (i.clamp(0, n), j.clamp(0, n));
                let h = at(ci, cj);
                let hung = if ci != i || cj != j { size as f32 * 0.04 + 2.0 } else { 0.0 };
                let (x, y) = (x0 as f32 + ci as f32 * step, z0 as f32 + cj as f32 * step);
                // A lake far off is its surface, level, and not its bed: drawn at the bed's height and in the
                // water's colour, every lake past the near ground was a stretch of blue dunes.
                let lake = l.water(x, y).filter(|w| w.0 > terrain::land::SEA + 0.01).map(|w| w.0);
                vertices.push(Vector3::new(ci as f32 * step, lake.unwrap_or(h) - hung, cj as f32 * step));
                let (dx, dz) = ((at(ci + 1, cj) - at(ci - 1, cj)) / (2.0 * step), (at(ci, cj + 1) - at(ci, cj - 1)) / (2.0 * step));
                normals.push(if lake.is_some() { Vector3::new(0.0, 1.0, 0.0) } else { Vector3::new(-dx, 1.0, -dz).normalized() });
                // Under the sea it is all sand; steep ground shows its rock from afar sooner than close to.
                // A cliff is narrower than these squares are wide: how steep the ground is just here counts too, or a
                // sea cliff far off was a pale ramp of turf running down into sand.
                let here = if h > terrain::land::SEA { (l.height(x + 3.0, y) - h).abs().max((l.height(x, y + 3.0) - h).abs()) / 3.0 } else { 0.0 };
                let m = if h < terrain::land::SEA { SAND } else { l.cover(x, y, h, ((dx * dx + dz * dz).sqrt() * 1.25).max(here)) };
                // Water wide enough to be seen from where this square is seen from.
                let wet = lake.is_some()
                    || l.hydro().river(x, y).is_some_and(|r| r.far < (r.wide * 0.5).max(step * 0.45));
                let mut round = 0.0f32;
                for (oi, oj) in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)] {
                    round = round.max(tilt(ci + oi, cj + oj));
                }
                steeps.push(Vector2::new(tilt(ci, cj).max(here), round));
                wets.push(Vector2::new(wet as u8 as f32, if m == GRASS { l.wooded(x, y) } else { 0.0 }));
                colors.push(Color::from_rgba((m == GRASS) as u8 as f32, (m == SOIL) as u8 as f32, (m == ROCK) as u8 as f32, (m == SAND) as u8 as f32));
            }
        }
        for j in 0..side - 1 {
            for i in 0..side - 1 {
                let a = j * side + i;
                for k in [a, a + 1, a + side, a + 1, a + side + 1, a + side] {
                    indices.push(k);
                }
            }
        }
        d.set("vertices", &vertices);
        d.set("normals", &normals);
        d.set("colors", &colors);
        d.set("wets", &wets);
        d.set("steeps", &steeps);
        d.set("indices", &indices);
        d
    }

    /// The whole country's kinds of ground from above, `n` dots each way, a byte a dot: how much of each is moor
    /// (`terrain::land::Land::kinds`). Empty if this is no country.
    #[func]
    fn land_map(&self, n: i64) -> PackedByteArray {
        self.w.land().map_or(PackedByteArray::new(), |l| PackedByteArray::from(l.kinds(n.clamp(8, 1024) as usize).as_slice()))
    }

    /// Asks for a map of a square of the country `span` across from (x0, z0), `n` dots each way, to be drawn on
    /// another thread: `chart_take` gives it when it is done, under the `id` given here. One asked for again
    /// under an id before it is begun takes the earlier one's place.
    #[func]
    fn chart_ask(&mut self, id: i64, x0: f64, z0: f64, span: f64, n: i64) {
        let Some(land) = self.w.land() else { return };
        let charter = self.charter.get_or_insert_with(|| Charter::new(land.clone()));
        let mut jobs = charter.jobs.lock().unwrap();
        jobs.retain(|j| j.0 != id);
        jobs.push_back((id, x0 as f32, z0 as f32, span as f32, n.clamp(8, 2048) as usize));
    }

    /// A map that has been drawn, if one has: {id, x0, z0, span, n, high: for each dot, row by row, the ground's
    /// height and the depth of still water over it (under 0 on dry ground), look: four bytes a dot, how much it
    /// is rock, sand and wood and how far from a river's edge (`terrain::chart`), tops: the highest ground as
    /// (x, height, z), highest first, lakes: (x, area, z), biggest first}. Empty if none is ready.
    #[func]
    fn chart_take(&mut self) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(((id, x0, y0, span, n), high, look)) = self.charter.as_ref().and_then(|c| c.done.try_recv().ok()) else { return d };
        let (tops, lakes) = terrain::chart::features(&high, x0, y0, span, n, (span * 0.055).max(60.0));
        d.set("id", id);
        d.set("x0", x0);
        d.set("z0", y0);
        d.set("span", span);
        d.set("n", n as i64);
        d.set("high", &PackedFloat32Array::from(high.as_slice()));
        d.set("look", &PackedByteArray::from(look.as_slice()));
        d.set("tops", &tops.iter().map(|t| Vector3::new(t[0], t[2], t[1])).collect::<PackedVector3Array>());
        d.set("lakes", &lakes.iter().map(|t| Vector3::new(t[0], t[2], t[1])).collect::<PackedVector3Array>());
        d
    }

    /// The nearest cave to somewhere in a country: its west mouth, two bends in its chamber and its east mouth.
    /// Empty if there is none near.
    #[func]
    fn cave_near(&self, at: Vector3) -> PackedVector3Array {
        let cave = self.w.land().and_then(|l| l.cave_near(at.x, at.z));
        PackedVector3Array::from_iter(cave.into_iter().flatten().map(to_godot))
    }

    /// Everything dug and built in the country, to keep: `country_restore` puts it back into a country of the
    /// same seed, before or after its ground is held. How many chunks went back, or -1 if the bytes are wrong.
    #[func]
    fn country_changes(&self) -> PackedByteArray {
        PackedByteArray::from(self.w.changed_bytes().as_slice())
    }
    #[func]
    fn country_restore(&mut self, bytes: PackedByteArray) -> i64 {
        self.w.restore_changed(bytes.as_slice()).map_or(-1, |n| n as i64)
    }
    #[func]
    fn country_changed(&self) -> i64 {
        self.w.edited().len() as i64
    }
    #[func]
    fn bag_set(&mut self, bag: PackedFloat32Array) {
        for (k, n) in bag.as_slice().iter().enumerate().take(self.bag.len()) {
            self.bag[k] = n.max(0.0);
        }
    }

    /// The level of the river, lake or sea over (x, z) in a country, where the ground as it was made lies under
    /// one; far below the ground where it does not. `water_way` is which way it runs, if it does.
    #[func]
    fn water_level(&self, x: f64, z: f64) -> f64 {
        self.w.land().and_then(|l| l.water_by(x as f32, z as f32)).map(|w| w.0).or(self.let_in(x as f32, z as f32)).map_or(-1.0e9, |l| l as f64)
    }

    /// The water over a column again, now that ground by it has been dug or has come to rest: let in to what
    /// lies open under its level (`terrain::flood`). As `waters` gives it; no vertices if there is none.
    #[func]
    fn water_again(&mut self, cx: i64, cy: i64) -> VarDictionary {
        let (cx, cy) = (cx as i32, cy as i32);
        let mut one = VarDictionary::new();
        one.set("column", Vector2i::new(cx, cy));
        let Some(land) = self.w.land() else { return one };
        let at = terrain::flood::corners(land, Some(&self.w), cx, cy);
        let wet = terrain::flood::sheet(land, &at, cx, cy);
        let n = (terrain::CHUNK as f32 * land.voxel) as i32;
        // What was let in is kept, for the body to swim in and the eye to be under.
        self.flooded.retain(|k, _| (k.0.div_euclid(n), k.1.div_euclid(n)) != (cx, cy));
        for j in 0..n {
            for i in 0..n {
                if let Some((level, _, false)) = at[(j * (n + 1) + i) as usize] {
                    self.flooded.insert((cx * n + i, cy * n + j), level);
                }
            }
        }
        one.set("vertices", &PackedVector3Array::from_iter(wet.chunks(5).map(|v| Vector3::new(v[0], v[2], v[1]))));
        one.set("ways", &PackedVector2Array::from_iter(wet.chunks(5).map(|v| Vector2::new(v[3], v[4]))));
        one
    }
    #[func]
    fn water_way(&self, x: f64, z: f64) -> Vector2 {
        self.w.land().and_then(|l| l.water(x as f32, z as f32)).map_or(Vector2::ZERO, |w| Vector2::new(w.1[0], w.1[1]))
    }

    /// Keeps the country's ground within `reach` columns of chunks of `at` held, and lets go of what is further
    /// off than that and three more. The making is done on other threads; `wait` holds this one until all that
    /// was asked for has come (for the start). Gives `mesh`, the chunks that can now be meshed (a chunk's mesh
    /// reads the columns east and south of it, so it waits for those), `gone`, the columns let go as (x, z), and
    /// `waiting`, how many columns are still being made.
    #[func]
    fn stream(&mut self, at: Vector3, reach: i64, wait: bool) -> VarDictionary {
        let mut d = VarDictionary::new();
        let (mut mesh, mut gone) = (Array::<Vector3i>::new(), Array::<Vector2i>::new());
        let mut waters = Array::<VarDictionary>::new();
        let mut trees = Array::<VarDictionary>::new();
        let Some(s) = self.stream.as_mut() else { return d };
        let edge = self.w.voxel * terrain::CHUNK as f32;
        let mid = ((at.x / edge).floor() as i32, (at.z / edge).floor() as i32);
        let reach = reach.clamp(1, 40) as i32;
        let far = |c: (i32, i32)| (c.0 - mid.0).pow(2) + (c.1 - mid.1).pow(2);
        let mut fresh = Vec::new();
        for cy in mid.1 - reach..=mid.1 + reach {
            for cx in mid.0 - reach..=mid.0 + reach {
                if far((cx, cy)) <= reach * reach && !self.w.has_column(cx, cy) && s.asked.insert((cx, cy)) {
                    fresh.push((cx, cy));
                }
            }
        }
        if !fresh.is_empty() {
            let mut jobs = s.jobs.lock().unwrap();
            jobs.extend(fresh);
            jobs.sort_unstable_by_key(|c| std::cmp::Reverse(far(*c)));
        }
        let mut came = Vec::new();
        loop {
            while let Ok((cx, cy, made, top, wet, wood)) = s.done.try_recv() {
                s.asked.remove(&(cx, cy));
                // Walked away from while it was being made: not wanted now.
                if far((cx, cy)) <= (reach + 3).pow(2) {
                    self.w.put_column(cx, cy, made, top);
                    if !wood.is_empty() {
                        let mut one = VarDictionary::new();
                        one.set("column", Vector2i::new(cx, cy));
                        // Each: where its foot is (x, up, z) and how big; then which way turned, its kind, its own number.
                        one.set("at", &PackedVector4Array::from_iter(wood.iter().map(|t| Vector4::new(t.at[0], t.at[2], t.at[1], t.size))));
                        one.set("more", &PackedVector3Array::from_iter(wood.iter().map(|t| Vector3::new(t.turn, t.kind as f32, 0.0))));
                        one.set("ids", &PackedInt64Array::from_iter(wood.iter().map(|t| t.id as i64)));
                        trees.push(&one);
                    }
                    if !wet.is_empty() {
                        let mut one = VarDictionary::new();
                        one.set("column", Vector2i::new(cx, cy));
                        one.set("vertices", &PackedVector3Array::from_iter(wet.chunks(5).map(|v| Vector3::new(v[0], v[1], v[2]))));
                        one.set("ways", &PackedVector2Array::from_iter(wet.chunks(5).map(|v| Vector2::new(v[3], v[4]))));
                        waters.push(&one);
                    }
                    came.push((cx, cy));
                }
            }
            if !wait || s.asked.is_empty() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        for (cx, cy) in came {
            for (ox, oy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                let c = (cx - ox, cy - oy);
                let four = [c, (c.0 + 1, c.1), (c.0, c.1 + 1), (c.0 + 1, c.1 + 1)];
                if s.offered.contains(&c) || !four.iter().all(|k| self.w.has_column(k.0, k.1)) {
                    continue;
                }
                s.offered.insert(c);
                let mut levels: Vec<i32> = four.iter().flat_map(|k| self.w.levels(k.0, k.1)).flat_map(|z| [z - 1, z]).filter(|z| *z >= 0).collect();
                levels.sort_unstable();
                levels.dedup();
                for z in levels {
                    mesh.push(key_to_godot((c.0, c.1, z)));
                }
            }
        }
        let held: Vec<(i32, i32)> = s.offered.iter().copied().filter(|c| far(*c) > (reach + 3).pow(2)).collect();
        for c in held {
            s.offered.remove(&c);
            gone.push(Vector2i::new(c.0, c.1));
        }
        for c in self.w.columns() {
            if far(c) > (reach + 3).pow(2) {
                self.w.drop_column(c.0, c.1);
            }
        }
        d.set("mesh", &mesh);
        d.set("gone", &gone);
        d.set("waters", &waters);
        d.set("trees", &trees);
        d.set("waiting", s.asked.len() as i64);
        d
    }

    /// The pond in the demo's hollow: `at`, its middle at the surface, and `shore`, how far out the shore is along
    /// each of its spokes, the first towards +x and the rest round towards +z.
    #[func]
    fn pond(&self) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some(l) = self.w.land() {
            let at = l.start();
            d.set("at", to_godot([at[0], at[1], terrain::land::SEA]));
            d.set("shore", &PackedFloat32Array::from(vec![14000.0f32; terrain::body::SPOKES].as_slice()));
        }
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
        // In a country the sea is wherever the land as it was made lies under it: not in a mine dug below it.
        let sea = self.w.land().and_then(|l| l.water_by(self.body.pos[0], self.body.pos[1])).map(|w| w.0).or(self.let_in(self.body.pos[0], self.body.pos[1])).map(|level| Pool {
            at: [self.body.pos[0], self.body.pos[1], level],
            shore: vec![1e9; terrain::body::SPOKES],
        });
        let felt = self.body.step(&Place { world: &self.w, pool: sea.as_ref().or(self.pool.as_ref()), rocks: &rocks, top: self.top }, &wish, delta as f32);
        Self::told(&self.body, self.body.pos, felt)
    }

    /// Joins the world a `voxel-server` keeps at `server` ("host:port"). The ground must be as `fill_demo(16, 4, 7)`
    /// made it, with nothing done to it since. `server_key` is the key the server prints, to be sure it is that one
    /// ("" takes whoever answers). `identity` is the secret that says who this is (`new_identity`), by which the
    /// server knows them again and puts them back as they left; "" joins as a guest, of whom nothing is kept.
    /// What this player is called and looks like, for the others to see (`voxel_net::msg::Face`).
    #[func]
    fn set_face(&mut self, name: GString, look: PackedByteArray) {
        let mut l = [0u8; voxel_net::msg::LOOK];
        for (k, b) in look.as_slice().iter().take(l.len()).enumerate() {
            l[k] = *b;
        }
        if let Some(c) = &mut self.net {
            c.me = Some(voxel_net::msg::Face { name: voxel_net::msg::tidy_name(&name.to_string()), look: l, pic: 0 });
        }
    }

    /// Points moved as a face's fit moves them (`scripts/face_from_photo.py`): each by the sum of `push`, each
    /// counted by how near its `at` is (a bell `reach` wide). `to` takes the points to where `at` is said (the
    /// body's own space, the head's bone the middle), and what is given back is where they were given.
    #[func]
    fn warp(points: PackedVector3Array, to: Transform3D, at: PackedVector3Array, push: PackedVector3Array, reach: f32) -> PackedVector3Array {
        let back = to.affine_inverse();
        let (at, push) = (at.as_slice(), push.as_slice());
        let far = reach * 4.0;
        let (mut lo, mut hi) = (Vector3::splat(f32::MAX), Vector3::splat(f32::MIN));
        for c in at {
            lo = lo.coord_min(*c);
            hi = hi.coord_max(*c);
        }
        let out: Vec<Vector3> = points
            .as_slice()
            .iter()
            .map(|p| {
                let v = to * *p;
                if v.x < lo.x - far || v.y < lo.y - far || v.z < lo.z - far || v.x > hi.x + far || v.y > hi.y + far || v.z > hi.z + far {
                    return *p;
                }
                let mut d = Vector3::ZERO;
                for (c, a) in at.iter().zip(push) {
                    let r2 = (v - *c).length_squared();
                    d += *a * (-r2 / (2.0 * reach * reach)).exp();
                }
                back * (v + d)
            })
            .collect();
        PackedVector3Array::from(out.as_slice())
    }

    /// This player's own face, a picture file's bytes (none: no face of their own), for the others to see.
    #[func]
    fn set_pic(&mut self, picture: PackedByteArray) {
        if let Some(c) = &mut self.net {
            c.set_pic(picture.to_vec());
        }
    }

    /// The picture of somebody's own face, once all of it has come (`others`' `pic` says which they wear, 0 for
    /// none): empty until then.
    #[func]
    fn pic_of(&self, id: i64) -> PackedByteArray {
        self.net.as_ref().and_then(|c| c.pic_of(id as u16)).map_or(PackedByteArray::new(), |(_, bytes)| PackedByteArray::from(bytes))
    }

    /// Returns what is wrong, or "".
    #[func]
    fn join(&mut self, server: GString, server_key: GString, identity: GString) -> GString {
        let identity = match identity.to_string().trim() {
            "" => None,
            k => match proto::secure::from_hex32(k) {
                Some(k) => Some(k),
                None => return "that is not an identity".into(),
            },
        };
        let pinned = match server_key.to_string().trim() {
            "" => None,
            k => match proto::secure::from_hex32(k) {
                Some(k) => Some(k),
                None => return "that is not a server's key".into(),
            },
        };
        match Client::new(server.to_string().as_str(), pinned, &self.w, identity) {
            Ok(c) => {
                self.net = Some(c);
                "".into()
            }
            Err(e) => GString::from(&format!("cannot reach {server}: {e}")),
        }
    }

    /// A new secret to be somebody by: to keep, and to show nobody.
    #[func]
    fn new_identity(&self) -> GString {
        GString::from(&proto::secure::to_hex(&proto::secure::new_identity()))
    }

    /// The secret an account name and a passphrase give (`proto::secure::identity_from_passphrase`, slow by
    /// design): the same from any computer, and as hard to guess as the passphrase is.
    #[func]
    fn identity_of(&self, name: GString, passphrase: GString) -> GString {
        GString::from(&proto::secure::to_hex(&proto::secure::identity_from_passphrase(name.to_string().trim(), &passphrase.to_string())))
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
    /// `rocks` as for `step_body`. Gives `stage` ("joining", "loading", "playing" or "lost"), `why` it was lost,
    /// how much has `loaded`, `changed` (chunks to mesh again; in a country only those of columns held), `ops`
    /// (what was done to the ground, each {what, at, radius, material}), `fell` (trees that came down just now,
    /// each {at: its foot, away: the way it falls, roots}), `down` (trees found already down: number, then 1 for
    /// a stump left or 2 for none, and so on), and once
    /// playing, `body` as from `step_body`, `others` (each {id, pos, yaw, pitch, crouching, swimming, lamp}), `id`
    /// and `round_trip` in steps.
    #[func]
    fn net_step(&mut self, keys: i64, yaw: f64, pitch: f64, brush: f64, material: i64, rocks: PackedVector4Array) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(c) = &mut self.net else {
            d.set("stage", "lost");
            d.set("why", "not joined");
            return d;
        };
        let make = self.make_next.take();
        // One thing asked at a time: a trade waits a step for a thing being made.
        let trade = if make.is_none() { self.trade_next.take() } else { None };
        let input = Input {
            keys: keys as u16 | if make.is_some() { voxel_net::msg::key::MAKE } else { 0 } | if trade.is_some() { voxel_net::msg::key::TRADE } else { 0 },
            yaw: pack_yaw(yaw as f32),
            pitch: pack_pitch(pitch as f32),
            brush: (brush * 4.0).round().clamp(0.0, 255.0) as u8,
            material: make.or(trade).unwrap_or(material.clamp(0, 255) as u8),
            emote: self.emote,
        };
        let rocks: Vec<[f32; 4]> = rocks.as_slice().iter().map(|r| [r.x, r.z, r.y, r.w]).collect();
        let sea = self.w.land().and_then(|l| l.pool_at(c.body.pos[0], c.body.pos[1])).or_else(|| {
            let level = *self.flooded.get(&(c.body.pos[0].floor() as i32, c.body.pos[1].floor() as i32))?;
            Some(Pool { at: [c.body.pos[0], c.body.pos[1], level], shore: vec![1e9; terrain::body::SPOKES] })
        });
        let mut news = c.step(&mut self.w, sea.as_ref().or(self.pool.as_ref()), &rocks, self.top, input);
        if self.w.land().is_some() {
            // What is far off is meshed when its column comes to be held.
            news.changed.retain(|k| self.w.has_column(k.0, k.1));
        }
        d.set("changed", &Self::changed(news.changed));
        let mut fell = VarArray::new();
        for o in &news.fell {
            let mut e = VarDictionary::new();
            e.set("at", to_godot(o.at));
            e.set("away", to_godot([o.way().cos(), o.way().sin(), 0.0]));
            e.set("roots", o.material != 0);
            fell.push(&e.to_variant());
        }
        d.set("fell", &fell);
        self.news_known |= news.learned;
        self.news_owned |= news.earned;
        // What was said: each [who (their number), the words].
        let mut said = VarArray::new();
        for (id, words) in &news.said {
            let mut e = VarArray::new();
            e.push(&(*id as i64).to_variant());
            e.push(&GString::from(words.as_str()).to_variant());
            said.push(&e.to_variant());
        }
        d.set("said", &said);
        d.set("down", &PackedInt64Array::from_iter(news.down.iter().flat_map(|(id, how)| [*id as i64, *how as i64])));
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
                d.set("health", c.health as i64);
                d.set("tick", c.server_tick() as i64);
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
                    e.set("emote", o.emote as i64);
                    if let Some((f, owns)) = c.faces.get(&o.id) {
                        e.set("owns", *owns as i64);
                        e.set("pic", if c.pic_of(o.id).is_some() { f.pic as i64 } else { 0 });
                        e.set("name", f.name.as_str());
                        e.set("look", &PackedByteArray::from(&f.look[..]));
                    }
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
    /// the vertex is (one of them 1), so the shader blends between neighbours. `covers` is a UV whose x is how
    /// roofed over the vertex is (0 open sky, 1 in a cave). Empty where there is no surface.
    #[func]
    fn mesh(&self, chunk: Vector3i) -> VarDictionary {
        let m = terrain::mesh_chunk(&self.w, key_to_engine(chunk));
        let mut d = VarDictionary::new();
        if m.is_empty() {
            return d;
        }
        // Gathered here and handed over whole: pushed one at a time, each is a call into the engine, and a
        // busy chunk has thousands of corners in six lists (most of what a chunk cost this thread).
        let n = m.positions.len();
        let mut vertices = Vec::with_capacity(n);
        let mut normals = Vec::with_capacity(n);
        let mut colors = Vec::with_capacity(n);
        let mut covers = Vec::with_capacity(n);
        let mut ores: Vec<f32> = Vec::with_capacity(n * 4);
        for i in 0..n {
            // Diamond rides beside the cover; the four metals and coal go in a channel of their own.
            covers.push(Vector2::new(m.cover[i], m.ores[i][4]));
            ores.extend_from_slice(&m.ores[i][..4]);
            vertices.push(to_godot(m.positions[i]));
            normals.push(to_godot(m.normals[i]));
            let k = m.shares[i];
            colors.push(Color::from_rgba(k[GRASS as usize], k[SOIL as usize], k[ROCK as usize], k[SAND as usize]));
        }
        let indices: Vec<i32> = m.indices.iter().map(|i| *i as i32).collect();
        let vertices = PackedVector3Array::from(vertices.as_slice());
        let normals = PackedVector3Array::from(normals.as_slice());
        let colors = PackedColorArray::from(colors.as_slice());
        let covers = PackedVector2Array::from(covers.as_slice());
        let ores = PackedFloat32Array::from(ores.as_slice());
        let indices = PackedInt32Array::from(indices.as_slice());
        d.set("vertices", &vertices);
        d.set("normals", &normals);
        d.set("colors", &colors);
        d.set("covers", &covers);
        d.set("built", &PackedVector2Array::from_iter(m.built.iter().map(|b| Vector2::new(b[0], b[1]))));
        d.set("ores", &ores);
        d.set("indices", &indices);
        d.set("triangles", m.triangles() as i64);
        d
    }

    /// Makes a change, and the bag the richer or poorer by what it took out of the ground or put in.
    fn carried(&mut self, e: Edit) -> Array<Vector3i> {
        let reach = e.radius * if e.kind == terrain::Kind::Block { 1.75 } else { 1.0 };
        self.w.realise(e.center, reach);
        let before = self.w.tally(e.center, reach);
        let mut keys = self.w.apply(&e);
        if e.kind == terrain::Kind::Dig && !keys.is_empty() {
            self.kit.struck();
            // What was built there and is no longer held up comes down (`terrain::support`).
            if self.w.built_near(e.center, e.radius + 1.5) {
                let (up, down) = (terrain::support::UP, terrain::support::DOWN);
                self.w.realise([e.center[0], e.center[1], e.center[2] + (up - down) * 0.5], terrain::support::REACH.max((up + down) * 0.5));
                for k in self.w.fall(e.center, terrain::support::REACH) {
                    if !keys.contains(&k) {
                        keys.push(k);
                    }
                }
            }
        }
        let had = self.bag;
        terrain::bag::carry(&mut self.bag, &before, &self.w.tally(e.center, reach));
        // A block laid makes a builder, and a builder wastes less of each.
        if e.kind == terrain::Kind::Block && !keys.is_empty() {
            let m = e.material as usize;
            self.bag[m] += (had[m] - self.bag[m]).max(0.0) * self.kit.spares();
            self.kit.laid();
        }
        Self::changed(keys)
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
        self.carried(Edit::dig(to_engine(at), radius as f32))
    }

    /// What is carried of each material (`material_names`), in cubic units: what `dig` took out of the ground,
    /// less what `fill` and `flatten` put into it. In a joined world it is what the server says.
    #[func]
    fn bag(&self) -> PackedFloat32Array {
        match &self.net {
            Some(c) => PackedFloat32Array::from_iter(c.bag.iter().map(|n| *n as f32)),
            None => PackedFloat32Array::from(&self.bag[..]),
        }
    }

    /// How long a blow of the pick in hand takes on the ground a dig of `radius` at `center` would strike, in
    /// seconds.
    #[func]
    fn effort(&self, center: Vector3, radius: f64) -> f64 {
        (terrain::bag::effort(&self.w.tally(to_engine(center), radius as f32)) * self.kit_now().pick()) as f64
    }

    /// A blow has been struck at a tree, alone: the axe in hand is the worse for it.
    #[func]
    fn chopped(&mut self) {
        self.kit.chopped();
    }

    /// How many blows fell a tree that takes `blows` with nothing better than the first pick.
    #[func]
    fn tree_blows(&self, blows: i64) -> i64 {
        self.kit_now().blows(blows.max(0) as u32) as i64
    }

    /// What has been made and is known (`terrain::craft`): `made`, a count for each of `things`; `known`, each
    /// {name, known, how: how it is come by}; and `recipes`, each {makes, count, what: what it is for, needs: what
    /// it takes as text, knows: the knowledge it wants, known, can: whether it can be made now, why: why not}.
    #[func]
    fn kit(&self) -> VarDictionary {
        use terrain::craft::{Why, KNOWN_HOW, KNOWN_NAMES, RECIPES, SKILL_BY, SKILL_GIVES, SKILL_NAMES, THING_NAMES};
        let kit = self.kit_now();
        let bag: terrain::bag::Bag = match &self.net {
            Some(c) => c.bag.map(|n| n as f32),
            None => self.bag,
        };
        let mut d = VarDictionary::new();
        d.set("made", &PackedInt32Array::from_iter(kit.made.iter().map(|n| *n as i32)));
        d.set("lasts", &PackedInt32Array::from_iter(terrain::craft::LASTS.iter().map(|n| *n as i32)));
        d.set("things", &PackedStringArray::from_iter(THING_NAMES.iter().map(|n| GString::from(*n))));
        let mut known = VarArray::new();
        for (k, name) in KNOWN_NAMES.iter().enumerate() {
            let mut e = VarDictionary::new();
            e.set("name", *name);
            e.set("known", kit.knows(k as u8));
            e.set("how", KNOWN_HOW[k]);
            known.push(&e.to_variant());
        }
        d.set("known", &known);
        // `skills`, each {name, level, share: how far to the next level (0 to 1), by: how it is come by, gives}.
        let mut skills = VarArray::new();
        for (k, name) in SKILL_NAMES.iter().enumerate() {
            let level = kit.level(k);
            let (from, to) = (terrain::craft::done_for(level) as f32, terrain::craft::done_for(level + 1) as f32);
            let mut e = VarDictionary::new();
            e.set("name", *name);
            e.set("level", level as i64);
            e.set("done", kit.skill[k] as i64);
            e.set("share", if level >= terrain::craft::LEVEL_MOST { 1.0 } else { ((kit.skill[k] as f32 - from) / (to - from)).clamp(0.0, 1.0) as f64 });
            e.set("by", SKILL_BY[k]);
            e.set("gives", SKILL_GIVES[k]);
            skills.push(&e.to_variant());
        }
        d.set("skills", &skills);
        let mut recipes = VarArray::new();
        for (k, r) in RECIPES.iter().enumerate() {
            let mut e = VarDictionary::new();
            let needs: Vec<String> = r.needs.iter().map(|(m, n)| format!("{} {}", *n as i32, terrain::demo::NAMES[*m as usize])).collect();
            let can = kit.can(&bag, k);
            e.set("makes", r.name);
            e.set("count", kit.yields(k) as i64);
            e.set("ever", kit.ever >> k & 1 == 1);
            // (What it makes, for its picture: a material's place, or -1 for a tool.)
            e.set("material", match r.makes {
                terrain::craft::Makes::Stuff(m, _) => m as i64,
                terrain::craft::Makes::Tool(_) => -1,
            });
            e.set("what", r.what);
            e.set("needs", needs.join(", ").as_str());
            e.set("knows", KNOWN_NAMES[r.knows as usize]);
            e.set("known", kit.knows(r.knows));
            e.set("can", can.is_ok());
            e.set("why", match can {
                Ok(()) => String::new(),
                Err(Why::NotKnown) => format!("not known: {}", KNOWN_HOW[r.knows as usize]),
                Err(Why::Lacks(m)) => format!("needs more {}", terrain::demo::NAMES[m as usize]),
                Err(Why::HasOne) => "one is enough".to_string(),
                Err(Why::Wants(t)) => format!("wants a {}: make one", THING_NAMES[t]),
                Err(Why::Skill(skill, level)) => format!("wants {} {}: {}", SKILL_NAMES[skill], level, SKILL_BY[skill]),
                Err(Why::NoSuchThing) | Err(Why::NotSo) => "no such thing".to_string(),
            }.as_str());
            recipes.push(&e.to_variant());
        }
        d.set("recipes", &recipes);
        d
    }

    /// Says something to everybody in a joined world (`net_step`'s `said` brings it back, and what others say).
    #[func]
    fn say(&mut self, words: GString) {
        if let Some(c) = &mut self.net {
            c.talk(&words.to_string());
        }
    }

    /// Makes a recipe (its place in `kit`'s `recipes`) out of the bag. In a joined world the server is asked, and
    /// `kit` shows it when it has. Returns why it cannot be made, or "".
    #[func]
    fn make(&mut self, recipe: i64) -> GString {
        let recipe = recipe.clamp(0, 255) as usize;
        let bag: terrain::bag::Bag = match &self.net {
            Some(c) => c.bag.map(|n| n as f32),
            None => self.bag,
        };
        if let Err(why) = self.kit_now().can(&bag, recipe) {
            return GString::from(&format!("{why:?}"));
        }
        if self.net.is_some() {
            self.make_next = Some(recipe as u8);
        } else {
            let _ = self.kit.make(&mut self.bag, recipe);
        }
        "".into()
    }

    /// The level of the water over a square of the country `n` dots each way from (x0, z0), `step` units to a dot,
    /// row by row: where there is none, the level of water within two dots if there is any (so a shore knows
    /// the water it is the shore of), and far below the ground if not. For the game's shore map: wet sand, and
    /// nothing growing under a lake.
    #[func]
    fn shore_map(&self, x0: f64, z0: f64, n: i64, step: f64) -> PackedFloat32Array {
        const NONE: f32 = -1.0e4;
        let n = n.clamp(1, 512) as usize;
        let Some(l) = self.w.land() else { return PackedFloat32Array::new() };
        let mut levels: Vec<f32> = (0..n * n)
            .map(|k| l.water(x0 as f32 + ((k % n) as f32 + 0.5) * step as f32, z0 as f32 + ((k / n) as f32 + 0.5) * step as f32).map_or(NONE, |w| w.0))
            .collect();
        for _ in 0..2 {
            let was = levels.clone();
            for j in 0..n {
                for i in 0..n {
                    if was[j * n + i] > NONE {
                        continue;
                    }
                    for (dj, di) in [(0i32, 1i32), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                        let (a, b) = (i as i32 + di, j as i32 + dj);
                        if a >= 0 && b >= 0 && (a as usize) < n && (b as usize) < n {
                            levels[j * n + i] = levels[j * n + i].max(was[b as usize * n + a as usize]);
                        }
                    }
                }
            }
        }
        PackedFloat32Array::from(levels.as_slice())
    }

    /// How much of the sky the crowns of trees keep off a square of ground `n` units each way from (x0, z0), a
    /// byte for each unit square, row by row: each of `crowns` is a tree's (x, z, how far its crown reaches, how
    /// thick it is). For the game's canopy map, which the ground, the grass and the light in a wood read.
    #[func]
    fn canopy(&self, crowns: PackedVector4Array, x0: f64, z0: f64, n: i64) -> PackedByteArray {
        let n = n.clamp(1, 1024) as usize;
        let mut sum = vec![0.0f32; n * n];
        for c in crowns.as_slice() {
            let (x, z, r) = (c.x - x0 as f32, c.y - z0 as f32, c.z.max(0.5));
            let (i0, i1) = (((x - r).floor().max(0.0)) as usize, ((x + r).ceil().min(n as f32 - 1.0)).max(-1.0) as i64);
            let (j0, j1) = (((z - r).floor().max(0.0)) as usize, ((z + r).ceil().min(n as f32 - 1.0)).max(-1.0) as i64);
            for j in j0 as i64..=j1 {
                for i in i0 as i64..=i1 {
                    let d = ((i as f32 + 0.5 - x).powi(2) + (j as f32 + 0.5 - z).powi(2)) / (r * r);
                    if d < 1.0 {
                        sum[j as usize * n + i as usize] += c.w * (1.0 - d) * (1.0 - d * 0.5);
                    }
                }
            }
        }
        PackedByteArray::from_iter(sum.iter().map(|s| (s.min(1.0) * 255.0) as u8))
    }

    /// Where the trader stands in a country, and whether there is one (`w` is 1).
    #[func]
    fn post(&self) -> Vector4 {
        self.w.land().map_or(Vector4::ZERO, |l| {
            let p = to_godot(l.post());
            Vector4::new(p.x, p.y, p.z, 1.0)
        })
    }

    /// What this player is doing to be seen, told to the others in a joined world: 0 for nothing.
    #[func]
    fn set_emote(&mut self, which: i64) {
        self.emote = which.clamp(0, 255) as u8;
    }

    /// Whether a change reaching `reach` from `at` would touch the ground kept round the trader, which nobody
    /// may dig, heap or shape (`terrain::craft::kept`).
    #[func]
    fn kept(&self, at: Vector3, reach: f64) -> bool {
        self.w.land().is_some_and(|l| terrain::craft::kept(l.post(), to_engine(at), reach as f32))
    }

    /// What the trader will do (`terrain::craft::TRADES`), each {name, takes, gives: as text, what, can: whether
    /// the bag holds what it takes}.
    #[func]
    fn trades(&self) -> Array<VarDictionary> {
        let bag = self.bag();
        let said = |(m, n): (u8, f32)| format!("{} {}", n as i32, terrain::demo::NAMES[m as usize]);
        let mut out = Array::new();
        for t in &terrain::craft::TRADES {
            let mut e = VarDictionary::new();
            e.set("name", t.name);
            e.set("takes", &GString::from(&said(t.takes)));
            e.set("gives", &GString::from(&said(t.gives)));
            e.set("what", t.what);
            e.set("can", bag.get(t.takes.0 as usize).unwrap_or(0.0) >= t.takes.1);
            out.push(&e);
        }
        out
    }

    /// Makes a trade (its place in `trades`), by somebody standing at `at`: by the trader, with what it takes
    /// in the bag. In a joined world the server is asked, and `bag` shows it when it has. Returns why not, or "".
    #[func]
    fn trade(&mut self, which: i64, at: Vector3) -> GString {
        use terrain::craft::{TRADES, TRADE_REACH};
        let which = which.clamp(0, 255) as usize;
        let Some(t) = TRADES.get(which) else { return "no such trade".into() };
        let post = self.post();
        if post.w == 0.0 || at.distance_to(Vector3::new(post.x, post.y, post.z)) > TRADE_REACH {
            return "the trader is not here".into();
        }
        if self.bag().get(t.takes.0 as usize).unwrap_or(0.0) < t.takes.1 {
            return GString::from(&format!("not enough {}", terrain::demo::NAMES[t.takes.0 as usize]));
        }
        if self.net.is_some() {
            self.trade_next = Some(which as u8);
        } else {
            let _ = terrain::craft::trade(&mut self.bag, which);
        }
        "".into()
    }

    /// The names of what has come to be known since this was last asked: found out from what is carried and
    /// made, or in a joined world as the server says (which also teaches by standing near somebody making).
    #[func]
    fn learned(&mut self) -> PackedStringArray {
        if self.net.is_none() {
            self.news_known |= self.kit.discover(&self.bag);
        }
        let new = std::mem::take(&mut self.news_known);
        PackedStringArray::from_iter(terrain::craft::KNOWN_NAMES.iter().enumerate().filter(|(k, _)| new >> k & 1 == 1).map(|(_, n)| GString::from(*n)))
    }

    /// The things to wear that are come by (`terrain::craft::WEARS`), as somebody standing at `at` finds them:
    /// each {name, has, how: "made", "bought" or "given", needs: what it takes as text, told: how it is come by,
    /// can: whether it can be had now, why: why not}.
    #[func]
    fn wears(&self, at: Vector3) -> Array<VarDictionary> {
        use terrain::craft::{How, Why, KNOWN_NAMES, WEARS};
        let kit = self.kit_now();
        let bag: terrain::bag::Bag = match &self.net {
            Some(c) => c.bag.map(|n| n as f32),
            None => self.bag,
        };
        let near = self.by_trader(at);
        let mut out = Array::new();
        for (k, w) in WEARS.iter().enumerate() {
            let mut e = VarDictionary::new();
            let can = kit.can_have(&bag, k, near);
            let (how, needs) = match w.how {
                How::Made(needs, _) => ("made", needs.iter().map(|(m, n)| format!("{} {}", *n as i32, terrain::demo::NAMES[*m as usize])).collect::<Vec<_>>().join(", ")),
                How::Bought(coin) => ("bought", format!("{} coin", coin as i32)),
                _ => ("given", String::new()),
            };
            e.set("name", w.name);
            e.set("has", kit.has(k));
            e.set("how", how);
            e.set("needs", needs.as_str());
            e.set("told", w.told);
            e.set("can", can.is_ok());
            e.set("why", match (can, w.how) {
                (Ok(()), _) | (Err(Why::HasOne), _) => String::new(),
                (Err(Why::NotKnown), How::Made(_, knows)) => format!("not known: {}", KNOWN_NAMES[knows as usize]),
                (Err(Why::Lacks(m)), _) => format!("needs more {}", terrain::demo::NAMES[m as usize]),
                (Err(Why::NotSo), How::Bought(_)) => "the trader is not here".to_string(),
                _ => w.told.to_string(),
            }.as_str());
            out.push(&e);
        }
        out
    }

    /// Makes or buys a thing to wear (its place in `wears`), by somebody standing at `at`. In a joined world the
    /// server is asked, and `owns` shows it when it has. Returns why not, or "".
    #[func]
    fn have(&mut self, wear: i64, at: Vector3) -> GString {
        let wear = wear.clamp(0, 99) as usize;
        let near = self.by_trader(at);
        let bag: terrain::bag::Bag = match &self.net {
            Some(c) => c.bag.map(|n| n as f32),
            None => self.bag,
        };
        if let Err(why) = self.kit_now().can_have(&bag, wear, near) {
            return GString::from(&format!("{why:?}"));
        }
        if self.net.is_some() {
            self.make_next = Some(voxel_net::msg::WEAR + wear as u8);
        } else {
            let _ = self.kit.have(&mut self.bag, wear, near);
            self.news_owned |= 1 << wear;
        }
        "".into()
    }

    /// What of the things to wear is theirs: a bit for each of `wears`.
    #[func]
    fn owns(&self) -> i64 {
        self.kit_now().owns as i64
    }

    /// The names of the things to wear that have become theirs since this was last asked.
    #[func]
    fn earned(&mut self) -> PackedStringArray {
        if self.net.is_none() {
            self.news_owned |= self.kit.earn(&self.bag);
        }
        let new = std::mem::take(&mut self.news_owned);
        PackedStringArray::from_iter(terrain::craft::WEARS.iter().enumerate().filter(|(k, _)| new >> k & 1 == 1).map(|(_, w)| GString::from(w.name)))
    }

    /// The kit as it is kept, and put back (alone only).
    #[func]
    fn kit_bytes(&self) -> PackedByteArray {
        PackedByteArray::from(&self.kit_now().bytes()[..])
    }
    #[func]
    fn kit_set(&mut self, bytes: PackedByteArray, counts: bool) {
        if let Some(mut kit) = terrain::craft::Kit::from_bytes(bytes.as_slice()) {
            // `counts`: from before tools wore, when it held how many of each had been made. Each is a new one.
            if counts {
                for (left, lasts) in kit.made.iter_mut().zip(terrain::craft::LASTS) {
                    *left = if *left > 0 { lasts } else { 0 };
                }
            }
            self.kit = kit;
        }
    }

    /// Puts so much of a material into the bag (or takes it out, below nothing never). Alone only.
    #[func]
    fn bag_add(&mut self, material: i64, much: f64) {
        if let Some(n) = self.bag.get_mut(material.max(0) as usize) {
            *n = (*n + much as f32).max(0.0);
        }
    }

    /// The materials' names in order, and what a unit of each is worth in coin.
    #[func]
    fn material_names(&self) -> PackedStringArray {
        PackedStringArray::from_iter(terrain::demo::NAMES.iter().map(|n| GString::from(*n)))
    }
    #[func]
    fn material_worth(&self) -> PackedInt32Array {
        PackedInt32Array::from_iter(terrain::demo::WORTH.iter().map(|n| *n as i32))
    }

    /// Adds a ball of ground of a material (0 grass, 1 soil, 2 rock, 3 sand). Returns the chunks to mesh again.
    #[func]
    fn fill(&mut self, at: Vector3, radius: f64, material: i64) -> Array<Vector3i> {
        self.carried(Edit::fill(to_engine(at), radius as f32, material.clamp(0, 255) as u8))
    }

    /// Where a block of what is built (brick 10, timber 11) would be laid by somebody looking along `dir` at the
    /// ground at `hit`: `at` its middle, on the grid, and `half` from there to each face. `turned`: an eighth of
    /// a turn round, on a lattice of its own.
    #[func]
    fn block_where(&self, hit: Vector3, dir: Vector3, brush: f64, turned: bool) -> VarDictionary {
        let (at, half) = terrain::edit::block_at(to_engine(hit), to_engine(dir), brush as f32, self.w.voxel, turned);
        let mut d = VarDictionary::new();
        d.set("at", to_godot(at));
        d.set("half", half as f64);
        d
    }

    /// The blocks of a castle (`terrain::castle`) ahead of somebody at `pos` looking along `look`, lowest first:
    /// the middle of each, to `build` at with no direction and a brush of 1.5. Empty with no ground there.
    #[func]
    fn castle_plan(&self, pos: Vector3, look: Vector3) -> PackedVector3Array {
        let (pos, dir) = (to_engine(pos), to_engine(look));
        let ahead = terrain::castle::ahead_of([dir[0], dir[1]]);
        let gate = terrain::castle::gate(pos, ahead);
        let from = [gate[0], gate[1], pos[2] + 40.0];
        match self.w.raycast(from, [0.0, 0.0, -1.0], 120.0) {
            Some(t) => PackedVector3Array::from_iter(terrain::castle::plan(gate, from[2] - t, ahead).into_iter().map(to_godot)),
            None => PackedVector3Array::new(),
        }
    }

    /// Lays it there, out of the bag. Returns the chunks to mesh again.
    #[func]
    fn build(&mut self, hit: Vector3, dir: Vector3, brush: f64, material: i64, turned: bool) -> Array<Vector3i> {
        let (at, half) = terrain::edit::block_at(to_engine(hit), to_engine(dir), brush as f32, self.w.voxel, turned);
        self.carried(Edit::block(at, half, material.clamp(0, 255) as u8, turned))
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
        self.carried(Edit::flatten(to_engine(at), radius as f32, material.clamp(0, 255) as u8, strength as f32))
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

    /// The air `secs` seconds in (`terrain::weather`): cloud, rain, wind and mist from 0 to 1, and whether it is
    /// a storm. The same for everybody who asks with the same seed.
    #[func]
    fn weather(&self, seed: i64, secs: f64) -> VarDictionary {
        let sky = terrain::weather::at(seed as u32, secs);
        let mut d = VarDictionary::new();
        d.set("cloud", sky.cloud as f64);
        d.set("rain", sky.rain as f64);
        d.set("wind", sky.wind as f64);
        d.set("mist", sky.mist as f64);
        d.set("fallout", sky.fallout as f64);
        d.set("ether", sky.ether as f64);
        d.set("cold", sky.cold as f64);
        d.set("storm", terrain::weather::storm(seed as u32, secs));
        d
    }

    /// The hour (x: 0 midnight, 0.5 noon) and the moon (y: 0 new, 0.5 full) `secs` in, for a clock begun at `began`.
    #[func]
    fn hour(&self, began: f64, secs: f64) -> Vector2 {
        let (h, m) = terrain::weather::hour(began, secs);
        Vector2::new(h as f32, m as f32)
    }

    /// The stroke of lightning in a second, if there is one: when, its bearing as a share of a turn, how far.
    #[func]
    fn strike(&self, seed: i64, second: i64) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some(k) = terrain::weather::strike(seed as u32, second) {
            d.set("when", k.when);
            d.set("bearing", k.bearing as f64);
            d.set("far", k.far as f64);
        }
        d
    }

    /// The first moment from `from` on with weather of a kind (0 clear, 1 overcast and dry, 2 rain, 3 storm, 4
    /// fallout, 5 ethereal), or
    /// a negative number if a day goes by without.
    #[func]
    fn weather_when(&self, seed: i64, from: f64, kind: i64) -> f64 {
        terrain::weather::find(seed as u32, from, |s, storm| match kind {
            0 => s.cloud < 0.08 && s.rain == 0.0 && s.fallout == 0.0 && s.ether == 0.0,
            1 => s.cloud > 0.9 && s.rain == 0.0,
            2 => s.rain > 0.5 && !storm,
            3 => storm && s.rain > 0.9,
            4 => s.fallout > 0.9,
            5 => s.ether > 0.9,
            6 => s.mist > 0.92 && s.rain == 0.0 && s.fallout == 0.0 && s.ether == 0.0,
            7 => s.wind > 0.95 && s.rain == 0.0 && s.fallout == 0.0 && s.ether == 0.0,
            8 => s.rain > 0.5 && s.cold > 0.4 && s.cold < 0.6,
            _ => s.rain > 0.5 && s.cold > 0.95,
        })
        .unwrap_or(-1.0)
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
