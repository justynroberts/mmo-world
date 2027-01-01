//! Water finds its level. The lakes and rivers of a country lie where the land as it was made is under them;
//! ground dug away beside one, lower than its surface, is let in to: the water spreads from where it was made,
//! square by square, through whatever is open air just under its level, for `REACH` units. It is a sheet and
//! not a flood: it does not run downhill, fall, or drain what it came from.

use crate::land::{Land, SEA};
use crate::world::World;
use crate::CHUNK;
use std::collections::VecDeque;

/// How far from where it was made water is let in to diggings.
pub const REACH: i32 = 24;
/// How far under its level there must be air for it to come in.
const UNDER: f32 = 0.3;

/// Water at a corner: its level, which way it runs, and whether the land made it there (or it was let in).
pub type Wet = (f32, [f32; 2], bool);

/// The water over the corners of a column's unit squares (a row of `n + 1` for each of `n + 1`, `n` the
/// column's width in units): as the land made it, and with a world given, let in to what has been dug.
pub fn corners(land: &Land, world: Option<&World>, cx: i32, cy: i32) -> Vec<Option<Wet>> {
    let n = (CHUNK as f32 * land.voxel) as i32;
    let (x0, y0) = (cx * n, cy * n);
    let made = |x: i32, y: i32| land.water_by(x as f32, y as f32).filter(|w| w.0 > SEA + 0.01);
    let Some(world) = world else {
        return (0..(n + 1) * (n + 1)).map(|k| made(x0 + k % (n + 1), y0 + k / (n + 1)).map(|w| (w.0, w.1, true))).collect();
    };
    // A window about the column, so water made outside it can come in.
    let side = n + 1 + 2 * REACH;
    let at = |i: i32, j: i32| (x0 - REACH + i, y0 - REACH + j);
    let mut wet: Vec<Option<Wet>> = Vec::with_capacity((side * side) as usize);
    let mut far: Vec<i32> = vec![0; (side * side) as usize];
    let mut next = VecDeque::new();
    for j in 0..side {
        for i in 0..side {
            let (x, y) = at(i, j);
            let w = made(x, y).map(|w| (w.0, w.1, true));
            if w.is_some() {
                next.push_back((i, j));
            }
            wet.push(w);
        }
    }
    if next.is_empty() {
        return vec![None; ((n + 1) * (n + 1)) as usize];
    }
    while let Some((i, j)) = next.pop_front() {
        let from = (j * side + i) as usize;
        let (level, way, _) = wet[from].unwrap();
        if far[from] >= REACH {
            continue;
        }
        for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let (a, b) = (i + di, j + dj);
            if a < 0 || b < 0 || a >= side || b >= side {
                continue;
            }
            let to = (b * side + a) as usize;
            if wet[to].is_some() {
                continue;
            }
            let (x, y) = at(a, b);
            if world.distance([x as f32, y as f32, level - UNDER]) > 0.0 {
                wet[to] = Some((level, way, false));
                far[to] = far[from] + 1;
                next.push_back((a, b));
            }
        }
    }
    let mut out = Vec::with_capacity(((n + 1) * (n + 1)) as usize);
    for j in 0..=n {
        for i in 0..=n {
            out.push(wet[((j + REACH) * side + i + REACH) as usize]);
        }
    }
    out
}

/// The sheet over a column from its corners: for each corner of each unit square with water at any of them,
/// where it is (x, y, level) and which way the water runs (2). A dry corner dips under the level of the wet
/// ones, so the sheet runs down into the bank and its edge is where the ground comes up through it.
pub fn sheet(land: &Land, at: &[Option<Wet>], cx: i32, cy: i32) -> Vec<f32> {
    let edge = CHUNK as f32 * land.voxel;
    let n = edge as usize;
    let (x0, y0) = (cx as f32 * edge, cy as f32 * edge);
    let mut out = Vec::new();
    for j in 0..n {
        for i in 0..n {
            let corners = [(i, j), (i + 1, j), (i, j + 1), (i + 1, j + 1)];
            let wet: Vec<Wet> = corners.iter().filter_map(|c| at[c.1 * (n + 1) + c.0]).collect();
            if wet.is_empty() {
                continue;
            }
            let level = wet.iter().map(|w| w.0).sum::<f32>() / wet.len() as f32;
            let way = wet[0].1;
            for k in [0, 1, 2, 1, 3, 2] {
                let c = corners[k];
                let own = at[c.1 * (n + 1) + c.0];
                out.extend([x0 + c.0 as f32, y0 + c.1 as f32, own.map_or(level - 0.7, |w| w.0), own.map_or(way, |w| w.1)[0], own.map_or(way, |w| w.1)[1]]);
            }
        }
    }
    out
}

/// The unit squares of a column that water has been let in to, and its level in each: none where the land made
/// no water near enough to come.
pub fn let_in(land: &Land, world: &World, cx: i32, cy: i32) -> std::collections::HashMap<(i32, i32), f32> {
    let n = (CHUNK as f32 * land.voxel) as i32;
    let at = corners(land, Some(world), cx, cy);
    let mut out = std::collections::HashMap::new();
    for j in 0..n {
        for i in 0..n {
            if let Some((level, _, false)) = at[(j * (n + 1) + i) as usize] {
                out.insert((cx * n + i, cy * n + j), level);
            }
        }
    }
    out
}

/// Whether the land made any water near enough a column to be let in to it.
pub fn any_near(land: &Land, cx: i32, cy: i32) -> bool {
    let n = (CHUNK as f32 * land.voxel) as i32;
    // (Every other square: a river is wider than two.)
    (-REACH..n + 1 + REACH).step_by(2).any(|j| (-REACH..n + 1 + REACH).step_by(2).any(|i| land.water_by((cx * n + i) as f32, (cy * n + j) as f32).is_some_and(|w| w.0 > SEA + 0.01)))
}
