//! A country too big to hold in memory: sixteen kilometres across, sea all round it, downs, meres, dry
//! country and mountains. Nothing of it is stored. Any chunk of it can be made alone, from the seed, the same
//! on every machine, so each player's machine and the server make only the ground somebody is standing near
//! (`World::load_column`) and keep only what has been dug or built.

use crate::chunk::{index, q, Chunk, Key, AIR, CHUNK, SOLID};
use crate::demo::{hash, hills, noise, pocket, ridges, seam, smooth, to_segment, DIAMOND, GRASS, ROCK, SAND, SOIL};

/// How high the sea stands, in world units.
pub const SEA: f32 = 48.0;
/// How far over a lake's level the ground along its shore still has the lake's water standing in it.
pub const BANK: f32 = 1.5;
/// Which way of making a country this is: to be counted up whenever the same seed would give other ground, so
/// that nothing dug in the old ground is laid on the new (`voxel_net::ground_id`, the game's own save).
pub const MADE: u32 = 2;
/// No ground is higher than this.
pub const TOP: f32 = 448.0;
/// Caves are laid out one to a square of country this wide, in some squares and not others.
const CAVE_CELL: f32 = 256.0;
/// Ways a cave can run, as unit vectors: there is no trigonometry in anything that makes ground.
const WAYS: [[f32; 2]; 8] =
    [[1.0, 0.0], [0.8, 0.6], [0.6, 0.8], [0.0, 1.0], [-0.6, 0.8], [-0.8, 0.6], [0.28, 0.96], [0.96, -0.28]];

#[derive(Clone)]
pub struct Land {
    pub seed: u32,
    /// Edge of one voxel, and of the whole country, in world units.
    pub voxel: f32,
    pub size: f32,
    /// Its rivers and lakes, worked out once.
    water: std::sync::Arc<crate::hydro::Hydro>,
}

/// The ground of a country before any river has cut it.
#[derive(Clone, Copy)]
struct Shape {
    seed: u32,
    size: f32,
}

fn smooth_min(a: f32, b: f32, k: f32) -> f32 {
    let t = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
    b + (a - b) * t - k * t * (1.0 - t)
}

/// Half the width of a trunk at the foot, how tall a tree stands and what wood it gives, for a tree of size 1 of
/// each kind (broad-leaved, fir). `godot/scripts/terrain_trees.gd` has the same numbers.
pub const GIRTH: [f32; 2] = [0.30, 0.24];
pub const TALL: [f32; 2] = [10.5, 15.0];
pub const WOOD_GIVEN: [f32; 2] = [9.0, 11.0];
/// The squares trees are sown in, one at most to each.
pub const PLOT: f32 = 4.0;

/// Adds to `out` what of these trees stands in the way of a body at `pos`, as `body::Place::rocks` has it: trunks,
/// and stumps to their height. `felled` says 0 for a tree that stands, 1 for a stump and 2 for one gone altogether.
pub fn trunks(trees: &[Tree], pos: [f32; 3], felled: impl Fn(u32) -> u8, out: &mut Vec<[f32; 4]>) {
    for t in trees {
        let r = GIRTH[t.kind as usize] * t.size;
        let how = felled(t.id);
        if how != 2 && ((pos[0] - t.at[0]).powi(2) + (pos[1] - t.at[1]).powi(2)).sqrt() < r + 2.0 {
            out.push([t.at[0], t.at[1], t.at[2] + if how == 1 { 0.5 } else { 2.9 }, r * 1.05]);
        }
    }
}

impl Tree {
    /// How many blows of an axe bring it down: a big one is a morning's work.
    pub fn blows(&self) -> u32 {
        ((6.0 * self.size * self.size * if self.kind == 1 { 0.85 } else { 1.0 }).round() as u32).max(3)
    }
    /// What it gives in wood.
    pub fn wood(&self) -> f32 {
        WOOD_GIVEN[self.kind as usize] * self.size * self.size
    }
    /// Which column of chunks it stands in.
    pub fn column(&self, voxel: f32) -> (i32, i32) {
        let edge = CHUNK as f32 * voxel;
        ((self.at[0] / edge).floor() as i32, (self.at[1] / edge).floor() as i32)
    }
}

/// A tree: where its foot is, which kind (0 broad-leaved, 1 pine), how big against the ordinary, which way it
/// is turned (0 to 1 of a turn), and a number that is its own.
#[derive(Clone, Copy, Debug)]
pub struct Tree {
    pub at: [f32; 3],
    pub kind: u8,
    pub size: f32,
    pub turn: f32,
    pub id: u32,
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
        let shape = Shape { seed, size: 16384.0 };
        let water = crate::hydro::Hydro::new(seed, shape.size, SEA, |x, y| shape.height(x, y));
        Land { seed, voxel: 0.5, size: shape.size, water: std::sync::Arc::new(water) }
    }

    fn shape(&self) -> Shape {
        Shape { seed: self.seed, size: self.size }
    }

    pub fn mountain(&self, x: f32, y: f32) -> f32 {
        self.shape().mountain(x, y)
    }

    pub fn hydro(&self) -> &crate::hydro::Hydro {
        &self.water
    }

    pub fn rivers(&self) -> &[crate::hydro::Piece] {
        &self.water.pieces
    }

    /// The height of the ground: the country's shape, cut by its rivers. A river's bed is a bowl under its
    /// surface, and its banks rise from the water's edge to meet the land, a ravine where the land is high.
    /// The seams under a place: each ore that lies there, and how far down its top is. (As the rock is made:
    /// `chunk`. What has been dug out since is not known to it.)
    pub fn seams_under(&self, x: f32, y: f32) -> Vec<(u8, f32)> {
        let h = self.height(x, y);
        let mut found: Vec<(u8, f32)> = Vec::new();
        let mut depth = 4.25;
        while depth < 42.0 {
            if let Some(m) = seam([x, y, h - depth], depth, self.seed) {
                if !found.iter().any(|f| f.0 == m) {
                    found.push((m, depth));
                }
            }
            depth += 0.25;
        }
        // Diamonds: pockets far down, under the mountains only.
        if self.mountain(x, y) > 0.5 {
            let mut depth = 40.25;
            while depth < h.min(140.0) {
                if pocket([x, y, h - depth], self.seed) {
                    found.push((DIAMOND, depth));
                    break;
                }
                depth += 0.5;
            }
        }
        found
    }

    pub fn height(&self, x: f32, y: f32) -> f32 {
        let mut h = self.shape().height(x, y);
        // Hollows too shallow to be lakes have silted up: level floors a little under their lips, which is
        // where rivers wander. Without it the land would be all pits, as no land a river has worked on is.
        let (lip, sure) = self.water.floor(x, y);
        // The floor stands just over the lip, so beside a lake it is a shore and not a shelf under the water,
        // and its edge is ragged, not the straight line of the squares the water was worked out on.
        if sure > 0.0 && h < lip + 0.6 {
            let ragged = smooth(0.08, 0.92, sure + (noise(x / 14.0, y / 14.0, self.seed + 530) - 0.5) * 0.22);
            h += (lip + 0.6 - h) * ragged;
        }
        match self.water.river(x, y) {
            Some(r) => {
                let half = r.wide * 0.5;
                let valley = if r.far < half {
                    r.level - r.deep * (1.0 - (r.far / half).powi(2))
                } else {
                    let out = r.far - half;
                    // Past its reach a river shapes nothing, so the bank is the land's own by then.
                    r.level + out * 0.55 + (out / (crate::hydro::REACH - half)).powi(3) * 300.0
                };
                smooth_min(h, valley, 1.2).max(4.0)
            }
            None => h,
        }
    }

    /// The surface of the water over somewhere, if the ground as it was made lies under any: a river's, a
    /// lake's at its own level, or the sea's. And which way it runs, if it runs.
    pub fn water(&self, x: f32, y: f32) -> Option<(f32, [f32; 2])> {
        let h = self.height(x, y);
        if let Some(r) = self.water.river(x, y) {
            if r.far < r.wide * 0.5 + 0.3 && h < r.level {
                return Some((r.level, r.way));
            }
        }
        match self.water.still(x, y) {
            Some((level, _)) if h < level => Some((level, [0.0, 0.0])),
            _ => None,
        }
    }

    /// The same, and a lake's level under the low ground along its shore too (no more than `BANK` over the
    /// water): the water stands in that ground, so a hole dug there fills, and the lake's surface is drawn out
    /// under the bank, where its edge is the ground's own shape coming up through it.
    pub fn water_by(&self, x: f32, y: f32) -> Option<(f32, [f32; 2])> {
        if let Some(w) = self.water(x, y) {
            return Some(w);
        }
        // A river's too, a little way out from its edge: its sheet then ends in the bank and not in a row of
        // squares' corners.
        if let Some(r) = self.water.river(x, y) {
            if r.far < r.wide * 0.5 + 2.5 && self.height(x, y) < r.level + BANK {
                return Some((r.level, r.way));
            }
        }
        match self.water.still(x, y) {
            Some((level, _)) if self.height(x, y) < level + BANK => Some((level, [0.0, 0.0])),
            _ => None,
        }
    }

    /// Whether somewhere is at the water's edge: a beach, a lake shore or a river's gravel.
    fn shore(&self, x: f32, y: f32, h: f32) -> bool {
        if h < SEA + 2.2 {
            return true;
        }
        if self.water.river(x, y).is_some_and(|r| r.far < r.wide * 0.5 + 1.6 && h < r.level + 0.9) {
            return true;
        }
        self.water.still(x, y).is_some_and(|(level, _)| h < level + 0.4)
    }
}

impl Shape {
    /// Where somewhere is along the island's length and across it, as shares of the country's width from its
    /// middle: the island lies from the north-west to the south-east, and across it runs from the north coast
    /// (under 0) to the south (over).
    fn frame(&self, x: f32, y: f32) -> (f32, f32) {
        let (u, v) = (x / self.size - 0.5, y / self.size - 0.5);
        (u * 0.8 + v * 0.6, v * 0.8 - u * 0.6)
    }

    /// How far out toward the sea somewhere is: under 1 is the island, and past it only islets stand out of the
    /// water. The shore is pushed about by the mile, so none of it is an arc, and cut into bays and headlands.
    fn out(&self, x: f32, y: f32) -> f32 {
        let s = self.seed;
        let (wx, wy) = (x + (noise(x / 2900.0, y / 2900.0, s + 540) - 0.5) * 2600.0, y + (noise(x / 2900.0, y / 2900.0, s + 541) - 0.5) * 2600.0);
        let (p, q) = self.frame(wx, wy);
        let (u, v) = (x / self.size - 0.5, y / self.size - 0.5);
        ((p / 0.475).powi(2) + (q / 0.37).powi(2)).sqrt()
            + (noise(x / 1400.0, y / 1400.0, s + 500) - 0.5) * 0.32
            + (noise(x / 350.0, y / 350.0, s + 501) - 0.5) * 0.08
            // The country ends in open sea on every side.
            + smooth(0.43, 0.5, u.abs().max(v.abs())) * 1.5
    }

    /// How much of somewhere is mountain country, 0 to 1: the spine, a range most of the island's length that
    /// keeps to its north side and is broken by passes, and lesser fells that stand apart from it.
    fn mountain(&self, x: f32, y: f32) -> f32 {
        let s = self.seed;
        let (p, q) = self.frame(x, y);
        let off = q + 0.15 + (noise(x / 3300.0, y / 3300.0, s + 550) - 0.5) * 0.14;
        let spine = (1.0 - smooth(0.03, 0.15, off.abs())) * (1.0 - smooth(0.26, 0.40, p.abs()));
        let passes = 0.5 + 0.5 * smooth(0.22, 0.55, noise(x / 1500.0, y / 1500.0, s + 551));
        let fells = smooth(0.62, 0.80, noise(x / 2300.0, y / 2300.0, s + 510)) * 0.34;
        (spine * passes).max(fells)
    }

    /// How much of somewhere is moor: a tableland of open heath that stands over the low country round it.
    fn moor(&self, x: f32, y: f32) -> f32 {
        smooth(0.56, 0.70, noise(x / 1700.0 + 3.0, y / 1700.0, self.seed + 560) + (noise(x / 330.0, y / 330.0, self.seed + 561) - 0.5) * 0.16)
    }

    /// How much of somewhere is dry sandy country: the dunes behind the south shore, and a stretch inland here
    /// and there.
    fn sandy(&self, x: f32, y: f32, out: f32) -> f32 {
        let (_, q) = self.frame(x, y);
        let south = smooth(0.04, 0.16, q) * smooth(0.60, 0.80, out) * (0.45 + 0.75 * noise(x / 1300.0, y / 1300.0, self.seed + 521));
        let inland = smooth(0.74, 0.84, noise(x / 1900.0 + 7.0, y / 1900.0, self.seed + 520));
        south.max(inland).min(1.0)
    }

    /// The height of the ground before its rivers.
    fn height(&self, x: f32, y: f32) -> f32 {
        let s = self.seed;
        let out = self.out(x, y);
        let shore = 1.0 - smooth(0.88, 1.05, out);
        let inland = 1.0 - smooth(0.66, 0.93, out);
        // Mountains come nearer the sea than the low country's rise does: where the spine meets the shore
        // there are cliffs.
        let mount = self.mountain(x, y) * (1.0 - smooth(0.86, 1.0, out));
        let low = inland * (1.0 - mount).powi(2);
        let moor = self.moor(x, y) * low;
        let sandy = self.sandy(x, y, out) * (1.0 - mount) * shore;
        let downs = (noise(x / 520.0, y / 520.0, s + 511) - 0.5) * 2.0;
        let roll = hills(x / 60.0, y / 60.0, s);
        let peaks = ridges(x / 640.0, y / 640.0, s + 7);
        let spurs = ridges(x / 150.0, y / 150.0, s + 13);
        // Skerries and small isles stand off the coast.
        // They lie in groups, off some shores and not others.
        let group = smooth(0.48, 0.66, noise(x / 2600.0 + 5.0, y / 2600.0, s + 547));
        let isle = smooth(0.74, 0.90, noise(x / 520.0, y / 520.0, s + 545)) * group * smooth(1.02, 1.14, out) * (1.0 - smooth(1.38, 1.62, out));
        let h = SEA - 30.0 + 34.0 * shore.max(isle)
            + inland * (20.0 + downs * 13.0 + roll * 12.0 * (1.0 - 0.6 * moor) * (1.0 - 0.7 * sandy))
            + roll * 2.0
            + moor * 44.0
            + isle * (5.0 + 16.0 * noise(x / 130.0, y / 130.0, s + 546))
            + mount * (45.0 + peaks * 300.0 + spurs * 45.0 * (0.3 + peaks));
        // Sea cliffs: along stretches of the north coast the land stands high to its very edge and falls to a
        // narrow strand in bare rock, the edge broken into coves and points.
        let (_, q) = self.frame(x, y);
        let stretch = smooth(0.40, 0.58, noise(x / 1100.0 + 2.0, y / 1100.0, s + 580)) * smooth(0.0, -0.08, q);
        let h = if stretch > 0.0 {
            // Its line is coves and points, not the shore's own curve drawn again a little inland.
            let edge = out + (noise(x / 260.0, y / 260.0, s + 583) - 0.5) * 0.016 + (noise(x / 45.0, y / 45.0, s + 581) - 0.5) * 0.006;
            // Where water has cut it back there are gullies, and the cliff is half its height.
            let gully = smooth(0.55, 0.8, ridges(x / 190.0, y / 190.0, s + 584));
            let tall = (30.0 + 40.0 * noise(x / 700.0, y / 700.0, s + 582)) * (1.0 - 0.55 * gully);
            // From its top to its foot it comes down in beds: walls with ledges between them, the ledges at no
            // two places the same height.
            let down = 1.0 - smooth(0.9070, 0.9125, edge);
            // (Two beds here and four there, and none of them level.)
            let many = 2.0 + 2.4 * noise(x / 380.0, y / 380.0, s + 588);
            let beds = down * many + (noise(x / 55.0, y / 55.0, s + 585) - 0.5) * 1.1 * down * (1.0 - down) * 4.0 + (noise(x / 150.0, y / 150.0, s + 589) - 0.5) * 0.9 * down * (1.0 - down) * 4.0;
            let give = 0.12 + 0.3 * noise(x / 90.0, y / 90.0, s + 590);
            let stepped = ((beds.floor() + smooth(give, 1.0 - give, beds - beds.floor())) / many).clamp(0.0, 1.0);
            // Fallen rock lies banked against its foot, and stacks the sea has left stand off it.
            let scree = (1.0 - smooth(0.9115, 0.9165, edge)) * 5.0;
            let stack = smooth(0.80, 0.90, noise(x / 34.0, y / 34.0, s + 586)) * smooth(0.9165, 0.919, edge) * (1.0 - smooth(0.925, 0.929, edge));
            h + stretch * smooth(0.55, 0.86, out) * (stepped * tall + scree) + stretch * stack * (14.0 + 22.0 * noise(x / 90.0, y / 90.0, s + 587))
        } else {
            h
        };
        // Dunes: ridges of sand a few high, in rows.
        let h = if sandy > 0.01 { h + sandy * (ridges(x / 70.0, y / 70.0, s + 570) * 8.0 - 2.0) } else { h };
        h.clamp(4.0, TOP - 8.0)
    }

}

impl Land {
    /// Whether somewhere is dry country, where sand lies in place of turf.
    pub fn dry(&self, x: f32, y: f32) -> bool {
        let shape = self.shape();
        // Its edge is ragged: tongues of sand and of turf, not a line drawn across the country.
        let ragged = (noise(x / 70.0, y / 70.0, self.seed + 522) - 0.5) * 0.5 + (noise(x / 11.0, y / 11.0, self.seed + 523) - 0.5) * 0.24;
        shape.sandy(x, y, shape.out(x, y)) + ragged > 0.5 && self.mountain(x, y) < 0.2
    }

    /// The whole country's kinds of ground from above, `n` dots each way, a byte a dot, row by row: how much of
    /// each is moor. For what draws the ground, which shows heath there.
    pub fn kinds(&self, n: usize) -> Vec<u8> {
        let step = self.size / n as f32;
        (0..n * n)
            .map(|k| {
                let (x, y) = (((k % n) as f32 + 0.5) * step, ((k / n) as f32 + 0.5) * step);
                // Only where there is turf for heath to be: not in the sea or up the mountains.
                let turf = (self.height(x, y) > SEA + 2.0) as u8 as f32 * (1.0 - smooth(0.15, 0.4, self.mountain(x, y)));
                (self.moor(x, y) * turf * 255.0) as u8
            })
            .collect()
    }

    /// How much of somewhere is moor, 0 to 1: open heath on a tableland, where no woods grow.
    pub fn moor(&self, x: f32, y: f32) -> f32 {
        self.shape().moor(x, y)
    }

    /// What lies on top of the ground somewhere `h` high that slopes so much (rise over run).
    pub fn cover(&self, x: f32, y: f32, h: f32, slope: f32) -> u8 {
        if self.shore(x, y, h) || self.dry(x, y) {
            SAND
        } else if slope > 0.9 || (h > SEA + 170.0 && slope > 0.55) || h > SEA + 300.0 {
            ROCK
        } else {
            GRASS
        }
    }

    /// Somewhere to begin: gentle ground a little above the sea in the low country south of the mountains, as
    /// near the middle of the island's length as there is.
    pub fn start(&self) -> [f32; 3] {
        let mid = self.size * 0.5;
        let from = [mid - 0.054 * self.size, mid + 0.072 * self.size];
        for ring in 0..200 {
            for k in 0..8 {
                let (x, y) = (from[0] + WAYS[k][0] * ring as f32 * 40.0, from[1] + WAYS[k][1] * ring as f32 * 40.0);
                let h = self.height(x, y);
                let tilt = (self.height(x + 4.0, y) - h).abs().max((self.height(x, y + 4.0) - h).abs());
                // Open ground that lies easy for a good way round, so the first sight of the island is a view of it.
                let lie = WAYS.iter().map(|w| (self.height(x + w[0] * 24.0, y + w[1] * 24.0) - h).abs()).fold(0.0, f32::max);
                if h > SEA + 5.0 && h < SEA + 45.0 && tilt < 0.5 && lie < 3.5 && self.wooded(x, y) < 0.25 && self.water(x, y).is_none() && self.water.river(x, y).is_none() {
                    return [x, y, h];
                }
            }
        }
        [mid, mid, self.height(mid, mid)]
    }

    /// Where the trader stands (`craft::TRADES`): gentle dry ground a short walk from where everybody begins.
    pub fn post(&self) -> [f32; 3] {
        let s = self.start();
        for ring in 0..90 {
            for k in 0..8 {
                let far = 26.0 + ring as f32 * 3.0;
                let (x, y) = (s[0] + WAYS[k][0] * far, s[1] + WAYS[k][1] * far);
                let h = self.height(x, y);
                let tilt = (self.height(x + 3.0, y) - h).abs().max((self.height(x, y + 3.0) - h).abs());
                // Well back from any shore: a stall is not set up on a beach.
                let wet = |x: f32, y: f32| self.water(x, y).is_some() || self.water.river(x, y).is_some();
                let shore = WAYS.iter().any(|w| wet(x + w[0] * 12.0, y + w[1] * 12.0));
                // And in the open: no tree stands through a stall.
                // No lower than where everybody begins, either: a hollow beside a lake lies under its water
                // though the lake's own bed does not reach it.
                if h > SEA + 3.0 && h > s[2] - 0.3 && tilt < 0.6 && !wet(x, y) && !shore && self.trees_rooted([x, y, h], 3.6).is_empty() {
                    return [x, y, h];
                }
            }
        }
        [s[0] + 26.0, s[1], self.height(s[0] + 26.0, s[1])]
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
                // Nor one under a lake or across a river, nor with one mouth far above the other: a shaft, not a cave.
                let wet = |p: [f32; 2]| self.water.river(p[0], p[1]).is_some() || self.water.still(p[0], p[1]).is_some_and(|(level, _)| level > self.height(p[0], p[1]) - 14.0);
                if hw.min(he) < SEA + 3.0 || (hw - he).abs() > 9.0 || wet(west) || wet(east) || wet(mid) {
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

    /// How wooded somewhere is, 0 to 1: woods lie in stretches of the low country and thin out up the hills, and
    /// there are none on bare rock, sand or the high tops.
    pub fn wooded(&self, x: f32, y: f32) -> f32 {
        let s = self.seed + 800;
        let stretch = smooth(0.42, 0.62, noise(x / 620.0, y / 620.0, s) * 0.7 + noise(x / 150.0, y / 150.0, s + 1) * 0.3);
        let h = self.shape().height(x, y);
        // The east end of the island is forest, the moors are bare.
        let (p, _) = self.shape().frame(x, y);
        let stretch = stretch.max(smooth(0.10, 0.22, p) * smooth(0.25, 0.5, noise(x / 400.0, y / 400.0, s + 2)));
        stretch * (1.0 - smooth(SEA + 120.0, SEA + 190.0, h)) * (1.0 - self.moor(x, y) * 0.92)
    }

    /// The trees that stand in a column of chunks, each the same every time it is asked for.
    pub fn trees(&self, cx: i32, cy: i32) -> Vec<Tree> {
        let edge = CHUNK as f32 * self.voxel;
        let n = (edge / PLOT) as i32;
        let s = self.seed + 810;
        let mut out = Vec::new();
        for j in 0..n {
            for i in 0..n {
                let (gx, gy) = (cx * n + i, cy * n + j);
                let (x, y) = ((gx as f32 + hash(gx, gy, s)) * PLOT, (gy as f32 + hash(gx, gy, s + 1)) * PLOT);
                // Thickets and clearings inside a wood, and a few trees alone in open country.
                let thick = self.wooded(x, y) * (0.14 + 0.6 * smooth(0.3, 0.72, noise(x / 27.0, y / 27.0, s + 7)));
                if hash(gx, gy, s + 2) > thick + 0.004 {
                    continue;
                }
                let h = self.height(x, y);
                let slope = (self.height(x + 1.0, y) - h).abs().max((self.height(x, y + 1.0) - h).abs());
                if slope > 0.7 || self.cover(x, y, h, slope) != GRASS || self.water(x, y).is_some() || self.water.river(x, y).is_some_and(|r| r.far < r.wide * 0.5 + 2.0) {
                    continue;
                }
                // Pines on the higher and the colder ground, broad leaves below, mixed where they meet.
                // And toward the north coast, which is the colder side of the island.
                let north = -self.shape().frame(x, y).1;
                let cold = smooth(SEA + 45.0, SEA + 95.0, h + (noise(x / 240.0, y / 240.0, s + 3) - 0.5) * 50.0 + north * 190.0);
                let kind = (hash(gx, gy, s + 4) < cold) as u8;
                // Most of a wood is middling trees; a few are old and great, and there are always young ones.
                // And one in eight or so is a giant of twice the common height.
                let age = hash(gx, gy, s + 5);
                let size = 0.55 + 0.9 * age.powf(1.6) + 0.75 * age.powi(8);
                out.push(Tree { at: [x, y, h], kind, size, turn: hash(gx, gy, s + 6), id: (gx as u32).wrapping_mul(0x9E37_79B1) ^ (gy as u32).wrapping_mul(0x85EB_CA77) });
            }
        }
        out
    }

    /// The standing tree a look from `from` along `dir` meets first within `reach`, and how far off: `felled`
    /// says which are no longer there.
    pub fn tree_struck(&self, from: [f32; 3], dir: [f32; 3], reach: f32, felled: impl Fn(u32) -> bool) -> Option<(Tree, f32)> {
        let edge = CHUNK as f32 * self.voxel;
        let (cx, cy) = ((from[0] / edge).floor() as i32, (from[1] / edge).floor() as i32);
        let mut best: Option<(Tree, f32)> = None;
        for dy in -1..=1 {
            for dx in -1..=1 {
                for t in self.trees(cx + dx, cy + dy) {
                    if felled(t.id) {
                        continue;
                    }
                    // A ray against an upright round post.
                    let r = GIRTH[t.kind as usize] * t.size * 1.15 + 0.1;
                    let o = [from[0] - t.at[0], from[1] - t.at[1]];
                    let a = dir[0] * dir[0] + dir[1] * dir[1];
                    if a < 1e-6 {
                        continue;
                    }
                    let b = o[0] * dir[0] + o[1] * dir[1];
                    let disc = b * b - a * (o[0] * o[0] + o[1] * o[1] - r * r);
                    if disc < 0.0 {
                        continue;
                    }
                    let far = (-b - disc.sqrt()) / a;
                    let z = from[2] + dir[2] * far;
                    if far < 0.0 || far > reach || z < t.at[2] - 0.3 || z > t.at[2] + TALL[t.kind as usize] * t.size * 0.55 {
                        continue;
                    }
                    if best.map_or(true, |b| far < b.1) {
                        best = Some((t, far));
                    }
                }
            }
        }
        best
    }

    /// The trees rooted in a ball of ground.
    pub fn trees_rooted(&self, at: [f32; 3], radius: f32) -> Vec<Tree> {
        let edge = CHUNK as f32 * self.voxel;
        let (cx, cy) = ((at[0] / edge).floor() as i32, (at[1] / edge).floor() as i32);
        let mut out = Vec::new();
        for dy in -1..=1 {
            for dx in -1..=1 {
                out.extend(self.trees(cx + dx, cy + dy).into_iter().filter(|t| (0..3).map(|k| (t.at[k] - at[k]).powi(2)).sum::<f32>().sqrt() < radius + 0.4));
            }
        }
        out
    }

    /// The tree with its foot at (x, y), if one stands there.
    pub fn tree_at(&self, x: f32, y: f32) -> Option<Tree> {
        let edge = CHUNK as f32 * self.voxel;
        self.trees((x / edge).floor() as i32, (y / edge).floor() as i32).into_iter().find(|t| (t.at[0] - x).abs() < 0.05 && (t.at[1] - y).abs() < 0.05)
    }

    /// The water a body at (x, y) is in or over, as the still pool the body's rules know: wherever the land as
    /// it was made lies under water, and not in a mine dug below it.
    pub fn pool_at(&self, x: f32, y: f32) -> Option<crate::body::Pool> {
        self.water_by(x, y).map(|(level, _)| crate::body::Pool { at: [x, y, level], shore: vec![1e9; crate::body::SPOKES] })
    }

    /// The mouths of the nearest cave to somewhere, if one lies within a few hundred units.
    pub fn cave_near(&self, x: f32, y: f32) -> Option<[[f32; 3]; 4]> {
        let edge = CHUNK as f32 * self.voxel;
        let mut best: Option<([[f32; 3]; 4], f32)> = None;
        for j in -24..=24 {
            for i in -24..=24 {
                for cave in self.caves((x / edge) as i32 + i * 2, (y / edge) as i32 + j * 2) {
                    let far = (cave[0][0] - x).powi(2) + (cave[0][1] - y).powi(2);
                    if best.map_or(true, |b| far < b.1) {
                        best = Some((cave, far));
                    }
                }
            }
        }
        best.map(|b| b.0)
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
                    let craggy = if top == ROCK { smooth(0.8, 1.8, slope) } else { 0.0 };
                    let (fold, bedded) = if craggy > 0.0 {
                        ((noise(x * 0.011, y * 0.011, 109) - 0.5) * 12.0 + (noise(x * 0.05, y * 0.05, 110) - 0.5) * 3.0, smooth(0.3, 0.62, noise(x * 0.026, y * 0.026, 112)))
                    } else {
                        (0.0, 0.0)
                    };
                    for iz in 0..n {
                        let p = [x, y, (key.2 * CHUNK + iz as i32) as f32 * v];
                        let mut d = (p[2] - h) / fall;
                        let depth = h - p[2];
                        // A crag is not a smooth wall. Its beds stand proud or are eaten back, a few feet each and
                        // dipping a little; it is jointed into blocks; and whole buttresses stand out of it.
                        if craggy > 0.0 && d.abs() < 4.0 {
                            // The beds rise and fall along the face, thicken and thin, and give out altogether
                            // where the rock is massive: level and even, they were ruled lines.
                            let z = p[2] + fold;
                            let thick = noise(z * 0.07, (p[0] + p[1]) * 0.006, 111);
                            let bed = (noise(z * 0.5 + thick * 5.0, (p[0] - p[1]) * 0.02, 101) - 0.5) * bedded;
                            let block = noise(p[0] * 0.23 + p[2] * 0.17, p[1] * 0.23 - p[2] * 0.13, 103) - 0.5;
                            let buttress = noise(p[0] * 0.07 + p[2] * 0.05, p[1] * 0.07 + p[2] * 0.04, 107) - 0.5;
                            // Clefts run down it where it has split.
                            let cleft = 1.0 - smooth(0.0, 0.07, (noise(p[0] * 0.09 + p[2] * 0.012, p[1] * 0.09, 113) - 0.5).abs());
                            d += craggy * (bed * 1.9 + block * 0.9 + buttress * 2.0 + cleft * 1.3);
                        }
                        // Bare rock is rock all the way in: with earth a stride under it, every crag's face was earth.
                        let mut m = if depth > 4.0 || top == ROCK { ROCK } else if depth > 1.0 { SOIL } else { top };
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

#[cfg(test)]
mod post_tests {
    use super::*;

    /// What is said to lie under a place does, in the rock as it is made; and there is coal and bronze to be
    /// had within a walk of where everybody begins.
    #[test]
    fn the_seams_said_to_be_under_a_place_are_there() {
        let l = Land::new(7);
        let s = l.start();
        let mut w = crate::World::of(l.clone());
        let (mut coal, mut bronze, mut checked) = (f32::MAX, f32::MAX, 0);
        for k in 0..400 {
            // Out from the start in a spiral.
            let (r, a) = (6.0 + k as f32 * 1.5, k as f32 * 0.7);
            let (x, y) = (s[0] + r * a.cos(), s[1] + r * a.sin());
            for (m, depth) in l.seams_under(x, y) {
                if m == crate::demo::COAL {
                    coal = coal.min(r);
                }
                if m == crate::demo::BRONZE {
                    bronze = bronze.min(r);
                }
                if checked < 12 {
                    // Half a unit into it, in the rock itself.
                    let at = [x, y, l.height(x, y) - depth - 0.25];
                    w.realise(at, 1.0);
                    let v = w.voxel;
                    let (d, got) = w.sample((at[0] / v).round() as i32, (at[1] / v).round() as i32, (at[2] / v).round() as i32);
                    if d < 0 {
                        checked += 1;
                        assert!(got == m || got == crate::demo::ROCK, "{got} where {m} was said to be, {depth} down at {x} {y}");
                    }
                }
            }
        }
        println!("coal {coal:.0} from the start, bronze {bronze:.0}; {checked} looked at in the rock");
        assert!(coal < 150.0 && bronze < 300.0 && checked >= 6);
    }

    /// The trader's stall is on dry, open, gentle ground a walk from where everybody begins, in more
    /// countries than one.
    #[test]
    fn the_post_is_dry_open_and_near() {
        for seed in [7, 8, 21] {
            let l = Land::new(seed);
            let (s, p) = (l.start(), l.post());
            let far = ((p[0] - s[0]).powi(2) + (p[1] - s[1]).powi(2)).sqrt();
            assert!(far > 20.0 && far < 300.0, "seed {seed}: {far} from the start");
            assert!(l.water(p[0], p[1]).is_none(), "seed {seed}: the post is under water");
            assert!(l.trees_rooted(p, 3.0).is_empty(), "seed {seed}: a tree stands in the stall");
        }
    }
}
