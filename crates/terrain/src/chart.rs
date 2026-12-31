//! The country drawn small, for a map: a square of it sampled dot by dot, as it was made (what has been dug or
//! built since is not in it). Any square at any scale, so the whole country and the ground round somebody are
//! the same call. Nothing here changes a world.

use crate::demo::{GRASS, ROCK, SAND};
use crate::land::{Land, SEA};

/// How far over dry ground the depth of water is kept track of, and how deep under it.
pub const OVER: f32 = 8.0;
pub const UNDER: f32 = 60.0;
/// A river's edge is known this far each side of it: `look`'s last byte is `(far + RIVER_IN) * RIVER_PER`.
pub const RIVER_IN: f32 = 16.0;
pub const RIVER_PER: f32 = 4.0;

/// Rows `from..to` of a square of the country `span` across from (x0, y0), `n` dots each way. For each dot, in
/// `high` the ground's height and how deep the still water over it is (under 0 on dry ground: how far the
/// ground stands over the lake or sea beside it, no further than `OVER`); in `look` how much it is rock, sand
/// and wood, and how far it is from a river's edge.
pub fn rows(land: &Land, x0: f32, y0: f32, span: f32, n: usize, from: usize, to: usize) -> (Vec<f32>, Vec<u8>) {
    let step = span / n as f32;
    let wide = n + 2;
    let tall = to - from + 2;
    // One dot past the rows each way, for the lie of the ground.
    let at = |i: usize, j: usize| (x0 + (i as f32 - 0.5) * step, y0 + ((from + j) as f32 - 0.5) * step);
    let ground: Vec<f32> = (0..wide * tall)
        .map(|k| {
            let (x, y) = at(k % wide, k / wide);
            land.height(x, y)
        })
        .collect();
    let mut high = Vec::with_capacity((to - from) * n * 2);
    let mut look = Vec::with_capacity((to - from) * n * 4);
    for j in 1..tall - 1 {
        for i in 1..wide - 1 {
            let (x, y) = at(i, j);
            let h = ground[j * wide + i];
            let depth = land.hydro().still(x, y).map_or(-OVER, |(level, _)| (level - h).clamp(-OVER, UNDER));
            let (dx, dy) = ((ground[j * wide + i + 1] - ground[j * wide + i - 1]) / (2.0 * step), (ground[(j + 1) * wide + i] - ground[(j - 1) * wide + i]) / (2.0 * step));
            let cover = if h < SEA { SAND } else { land.cover(x, y, h, (dx * dx + dy * dy).sqrt() * 1.25) };
            let wood = if cover == GRASS { land.wooded(x, y) } else { 0.0 };
            let river = land.hydro().river(x, y).map_or(255.0, |r| (r.far - r.wide * 0.5 + RIVER_IN) * RIVER_PER);
            high.push(h);
            high.push(depth);
            look.extend_from_slice(&[(cover == ROCK) as u8 * 255, (cover == SAND) as u8 * 255, (wood * 255.0) as u8, river.clamp(0.0, 255.0) as u8]);
        }
    }
    (high, look)
}

/// The tops and the lakes of a square drawn by `rows` (all of its rows, in order): the highest ground for
/// `apart` round it, highest first, as (x, y, height); and each lake as (x, y, its area), biggest first, at a
/// spot that is in it.
pub fn features(high: &[f32], x0: f32, y0: f32, span: f32, n: usize, apart: f32) -> (Vec<[f32; 3]>, Vec<[f32; 3]>) {
    let step = span / n as f32;
    let h = |i: usize, j: usize| high[(j * n + i) * 2];
    let place = |i: usize, j: usize| (x0 + (i as f32 + 0.5) * step, y0 + (j as f32 + 0.5) * step);
    // Tops: the highest dots first, each taken unless a higher one already taken is near.
    let mut order: Vec<usize> = (0..n * n).filter(|k| high[k * 2] > SEA + 90.0).collect();
    order.sort_by(|a, b| high[b * 2].total_cmp(&high[a * 2]));
    let mut tops: Vec<[f32; 3]> = Vec::new();
    for k in order {
        let (x, y) = place(k % n, k / n);
        if tops.iter().all(|t| (t[0] - x).powi(2) + (t[1] - y).powi(2) > apart * apart) {
            tops.push([x, y, h(k % n, k / n)]);
            if tops.len() == 40 {
                break;
            }
        }
    }
    // Lakes: still water standing over the sea's level, dots that touch being one lake.
    let lake = |k: usize| high[k * 2 + 1] > 0.0 && high[k * 2] + high[k * 2 + 1] > SEA + 0.5;
    let mut seen = vec![false; n * n];
    let mut lakes: Vec<[f32; 3]> = Vec::new();
    for first in 0..n * n {
        if seen[first] || !lake(first) {
            continue;
        }
        let (mut dots, mut next) = (vec![first], 0);
        seen[first] = true;
        while next < dots.len() {
            let k = dots[next];
            next += 1;
            let (i, j) = (k % n, k / n);
            for (di, dj) in [(1i32, 0i32), (-1, 0), (0, 1), (0, -1)] {
                let (a, b) = (i as i32 + di, j as i32 + dj);
                if a >= 0 && b >= 0 && (a as usize) < n && (b as usize) < n {
                    let m = b as usize * n + a as usize;
                    if !seen[m] && lake(m) {
                        seen[m] = true;
                        dots.push(m);
                    }
                }
            }
        }
        // Its deepest dot is surely in it, which the middle of a bent lake is not.
        let deepest = dots.iter().copied().max_by(|a, b| high[a * 2 + 1].total_cmp(&high[b * 2 + 1])).unwrap();
        let (x, y) = place(deepest % n, deepest / n);
        lakes.push([x, y, dots.len() as f32 * step * step]);
    }
    lakes.sort_by(|a, b| b[2].total_cmp(&a[2]));
    lakes.truncate(40);
    (tops, lakes)
}
