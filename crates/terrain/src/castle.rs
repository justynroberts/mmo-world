//! A castle of blocks, raised ahead of whoever asks with its gate towards them: a square of curtain wall with
//! a walk along the top, a tower at each corner and a keep inside. It is a plan only, the middles of the blocks
//! lowest first, on the grid blocks are laid on by hand (a unit across): the game alone and the server both
//! lay it, a few blocks a step.

use crate::Vec3;

/// From its middle to the outer face of the wall, in blocks.
pub const HALF: i32 = 10;
/// How far ahead of whoever asks its gate stands.
pub const OFF: i32 = 8;
/// Half a block: what `Edit::block` is given.
pub const BLOCK: f32 = 0.5;

/// Which way along the grid somebody looking along `dir` (x and y) faces.
pub fn ahead_of(dir: [f32; 2]) -> [i32; 2] {
    if dir[0].abs() > dir[1].abs() { [if dir[0] < 0.0 { -1 } else { 1 }, 0] } else { [0, if dir[1] < 0.0 { -1 } else { 1 }] }
}

/// Where its gate would stand for somebody at `pos` facing `ahead`: x and y, the middle of that column.
pub fn gate(pos: Vec3, ahead: [i32; 2]) -> [f32; 2] {
    [(pos[0] + (ahead[0] * OFF) as f32).floor() + 0.5, (pos[1] + (ahead[1] * OFF) as f32).floor() + 0.5]
}

/// The blocks, with the gate at `gate` and its floor at `ground` (the height of the ground there).
pub fn plan(gate: [f32; 2], ground: f32, ahead: [i32; 2]) -> Vec<Vec3> {
    let r = HALF;
    let mut on: std::collections::BTreeSet<(i32, i32, i32)> = Default::default(); // (k up, u ahead, v across)
    // The curtain wall, two blocks thick, a gateway in the near side and battlements along the outer edge.
    for u in -r..=r {
        for v in -r..=r {
            let out = u.abs().max(v.abs());
            if out < r - 1 {
                continue;
            }
            for k in -6..6 {
                if !(u <= -r + 1 && v.abs() <= 1 && (0..=3).contains(&k)) {
                    on.insert((k, u, v));
                }
            }
            if out == r && (u + v).rem_euclid(2) == 0 {
                on.insert((6, u, v));
            }
        }
    }
    // A hollow tower at each corner, floored at its top.
    for (cu, cv) in [(-r, -r), (-r, r), (r, -r), (r, r)] {
        for du in -2..=2i32 {
            for dv in -2..=2i32 {
                let (u, v) = (cu + du, cv + dv);
                if du.abs().max(dv.abs()) == 2 {
                    for k in -6..10 {
                        on.insert((k, u, v));
                    }
                    if (du + dv).rem_euclid(2) == 0 {
                        on.insert((10, u, v));
                    }
                } else {
                    for k in 0..9 {
                        on.remove(&(k, u, v));
                    }
                    on.insert((9, u, v));
                }
            }
        }
    }
    // The keep, with a door towards the gate, slits to see from and a roof.
    // (No wider inside than a roof of blocks will span: `support::SPAN`.)
    for du in -3..=3i32 {
        for dv in -3..=3i32 {
            let (u, v) = (3 + du, dv);
            if du.abs().max(dv.abs()) < 3 {
                on.insert((11, u, v));
                continue;
            }
            for k in -6..12 {
                let door = du == -3 && dv == 0 && (0..=2).contains(&k);
                let slit = matches!(k, 5 | 6 | 8 | 9) && (dv == 0 || du == 0);
                if !door && !slit {
                    on.insert((k, u, v));
                }
            }
            if (du + dv).rem_euclid(2) == 0 {
                on.insert((12, u, v));
            }
        }
    }
    let across = [-ahead[1], ahead[0]];
    let middle = [gate[0] + (ahead[0] * r) as f32, gate[1] + (ahead[1] * r) as f32];
    let floor = ground.floor();
    on.into_iter().map(|(k, u, v)| [middle[0] + (ahead[0] * u + across[0] * v) as f32, middle[1] + (ahead[1] * u + across[1] * v) as f32, floor + k as f32 + 0.5]).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_castle_has_a_way_in_and_rises_from_its_footing() {
        let blocks = plan([100.5, 50.5], 20.3, [1, 0]);
        assert!(blocks.len() > 2000 && blocks.len() < 5000, "{}", blocks.len());
        // Lowest first, on the grid, and none twice.
        assert!(blocks.windows(2).all(|w| w[0][2] <= w[1][2]));
        assert!(blocks.iter().all(|b| (0..3).all(|k| (b[k] - 0.5).fract() == 0.0)));
        let has = |x: f32, y: f32, z: f32| blocks.iter().any(|b| *b == [x, y, z]);
        // The gateway is open through both blocks of the wall to head height, and closed over.
        assert!(!has(100.5, 50.5, 20.5) && !has(101.5, 50.5, 23.5) && has(100.5, 50.5, 24.5) && has(100.5, 50.5, 19.5));
        // The wall beside it stands, the yard is open, the far wall is there.
        assert!(has(100.5, 55.5, 22.5) && !has(104.5, 55.5, 22.5) && has(120.5, 50.5, 22.5));
        // Facing the other way it is built the other way.
        assert!(plan([100.5, 50.5], 20.3, [0, -1]).iter().any(|b| *b == [100.5, 30.5, 22.5]));
    }
}
