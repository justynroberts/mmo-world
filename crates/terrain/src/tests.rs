use crate::chunk::{Chunk, AIR, SOLID};
use crate::*;
use std::collections::HashMap;

const PI: f32 = std::f32::consts::PI;

/// Flat ground: everything below `top` is material 1.
fn flat(voxel: f32, top: f32, lo: Key, hi: Key) -> World {
    let mut w = World::new(voxel);
    w.fill(lo, hi, |p| (p[2] - top, 1));
    w
}

fn ball(voxel: f32, c: Vec3, r: f32, lo: Key, hi: Key) -> World {
    let mut w = World::new(voxel);
    w.fill(lo, hi, |p| {
        let d = ((p[0] - c[0]).powi(2) + (p[1] - c[1]).powi(2) + (p[2] - c[2]).powi(2)).sqrt();
        (d - r, 2)
    });
    w
}

fn sub(a: Vec3, b: Vec3) -> Vec3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}
fn cross(a: Vec3, b: Vec3) -> Vec3 {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}
fn dot(a: Vec3, b: Vec3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

/// Area, and the volume enclosed (positive when triangles face outwards).
fn measure(m: &Mesh) -> (f32, f32) {
    let (mut area, mut vol) = (0.0f64, 0.0f64);
    for t in m.indices.chunks(3) {
        let (a, b, c) = (m.positions[t[0] as usize], m.positions[t[1] as usize], m.positions[t[2] as usize]);
        let n = cross(sub(b, a), sub(c, a));
        area += 0.5 * (dot(n, n) as f64).sqrt();
        vol += dot(a, cross(b, c)) as f64 / 6.0;
    }
    (area as f32, vol as f32)
}

/// True when every edge is used as often one way as the other: a closed surface with no cracks,
/// holes or flipped faces. Vertices are matched by position, so seams between chunks count. (Where
/// the surface passes exactly through a sample, neighbouring cells' vertices can land on the same
/// spot, so an edge may be used more than once each way; the two counts still have to agree.)
fn closed(m: &Mesh) -> bool {
    let id = |p: Vec3| ((p[0] * 4096.0).round() as i64, (p[1] * 4096.0).round() as i64, (p[2] * 4096.0).round() as i64);
    let mut edges: HashMap<((i64, i64, i64), (i64, i64, i64)), i32> = HashMap::new();
    for t in m.indices.chunks(3) {
        for k in 0..3 {
            let (a, b) = (id(m.positions[t[k] as usize]), id(m.positions[t[(k + 1) % 3] as usize]));
            if a == b {
                continue; // a sliver with two corners in one place has no edge there
            }
            *edges.entry((a, b)).or_insert(0) += 1;
        }
    }
    !edges.is_empty() && edges.iter().all(|(&(a, b), &n)| edges.get(&(b, a)) == Some(&n))
}

/// As `closed`, but edges with both ends where `rim` says may be open: a surface with a known border.
fn closed_but_for(m: &Mesh, rim: impl Fn(Vec3) -> bool) -> bool {
    let id = |p: Vec3| ((p[0] * 4096.0).round() as i64, (p[1] * 4096.0).round() as i64, (p[2] * 4096.0).round() as i64);
    let mut edges: HashMap<((i64, i64, i64), (i64, i64, i64)), (i32, bool)> = HashMap::new();
    for t in m.indices.chunks(3) {
        for k in 0..3 {
            let (pa, pb) = (m.positions[t[k] as usize], m.positions[t[(k + 1) % 3] as usize]);
            let (a, b) = (id(pa), id(pb));
            if a == b {
                continue;
            }
            let e = edges.entry((a, b)).or_insert((0, rim(pa) && rim(pb)));
            e.0 += 1;
        }
    }
    !edges.is_empty() && edges.iter().all(|(&(a, b), &(n, on_rim))| on_rim || edges.get(&(b, a)).map(|e| e.0) == Some(n))
}

#[test]
fn stored_distances_round_trip() {
    for v in [-4.0f32, -1.5, -0.01, 0.0, 0.01, 2.25, 4.0] {
        assert!((dq(q(v)) - v).abs() < 0.001, "{v}");
    }
    assert_eq!(q(100.0), AIR);
    assert_eq!(q(-100.0), SOLID);
}

#[test]
fn chunks_far_from_the_surface_cost_nothing() {
    // Ground up to 40: the chunk from 0 to 32 is all deep ground, 32 to 64 holds the surface, 64 on is air.
    let w = flat(1.0, 40.0, (0, 0, 0), (0, 0, 2));
    assert_eq!(w.chunk((0, 0, 0)), Some(&Chunk::Uniform { solid: true, material: 1 }));
    assert!(!w.chunk((0, 0, 1)).unwrap().is_uniform());
    assert_eq!(w.chunk((0, 0, 2)), Some(&Chunk::AIR));
    assert_eq!(w.dense_count(), 1);
}

#[test]
fn distance_and_gradient_on_flat_ground() {
    let w = flat(0.5, 10.0, (0, 0, 0), (1, 1, 1));
    for z in [8.6f32, 9.5, 10.0, 10.3, 11.4] {
        assert!((w.distance([7.3, 9.1, z]) - (z - 10.0)).abs() < 0.01, "at {z}");
    }
    // Far away it only says which side.
    assert!(w.distance([7.0, 7.0, 15.9]) > 1.9);
    assert!(w.distance([7.0, 7.0, 1.0]) < -1.9);
    let g = w.gradient([7.3, 9.1, 10.2]);
    assert!(g[2] > 0.999 && g[0].abs() < 0.01 && g[1].abs() < 0.01);
}

#[test]
fn a_ball_meshes_closed_round_and_facing_out() {
    let (c, r) = ([16.0, 16.0, 16.0], 10.0);
    let w = ball(1.0, c, r, (0, 0, 0), (0, 0, 0));
    let m = mesh_chunk(&w, (0, 0, 0));
    assert!(m.triangles() > 500);
    for (p, n) in m.positions.iter().zip(&m.normals) {
        let out = sub(*p, c);
        let len = dot(out, out).sqrt();
        assert!((len - r).abs() < 0.3, "vertex {len} from the middle");
        assert!(dot(*n, out) / len > 0.9, "normal does not point out");
    }
    assert!(m.materials.iter().all(|&k| k == 2));
    assert!(closed(&m));
    let (area, vol) = measure(&m);
    assert!((area / (4.0 * PI * r * r) - 1.0).abs() < 0.03, "area {area}");
    assert!((vol / (4.0 / 3.0 * PI * r * r * r) - 1.0).abs() < 0.03, "volume {vol}");
}

#[test]
fn chunk_meshes_meet_without_cracks() {
    // A ball centred on the corner where eight chunks meet.
    let (c, r) = ([32.0, 32.0, 32.0], 13.0);
    let w = ball(1.0, c, r, (0, 0, 0), (1, 1, 1));
    let parts: Vec<usize> = (0..8).map(|k| mesh_chunk(&w, (k & 1, (k >> 1) & 1, (k >> 2) & 1)).triangles()).collect();
    assert!(parts.iter().all(|&t| t > 100), "every chunk has its share: {parts:?}");
    let m = mesh_all(&w);
    assert_eq!(m.triangles(), parts.iter().sum::<usize>(), "no quad is made twice or by a stranger");
    assert!(closed(&m));
    let (area, vol) = measure(&m);
    assert!((area / (4.0 * PI * r * r) - 1.0).abs() < 0.03);
    assert!((vol / (4.0 / 3.0 * PI * r * r * r) - 1.0).abs() < 0.03);
}

#[test]
fn voxel_size_scales_the_mesh() {
    let (c, r) = ([8.0, 8.0, 8.0], 5.0);
    let w = ball(0.5, c, r, (0, 0, 0), (0, 0, 0));
    let m = mesh_chunk(&w, (0, 0, 0));
    for p in &m.positions {
        let out = sub(*p, c);
        assert!((dot(out, out).sqrt() - r).abs() < 0.15);
    }
    assert!(closed(&m));
}

#[test]
fn digging_makes_a_hole_and_says_what_to_remesh() {
    let mut w = flat(1.0, 16.0, (0, 0, 0), (1, 1, 0));
    assert!(w.distance([16.0, 16.0, 14.0]) < 0.0);
    let dirty = w.apply(&Edit::dig([16.0, 16.0, 16.0], 4.0));
    assert_eq!(dirty, vec![(0, 0, 0)], "a dig in the middle of a chunk touches only it");
    assert!(w.distance([16.0, 16.0, 14.0]) > 1.5, "the middle of the hole is air");
    assert!((w.distance([16.0, 16.0, 12.0])).abs() < 0.05, "its floor is 4 down");
    assert!(w.distance([16.0, 16.0, 10.0]) < -1.5, "below it is still ground");
    assert!(w.distance([24.0, 16.0, 15.0]) < 0.0, "away from it nothing moved");
    // On a shared face both chunks need meshing again.
    let dirty = w.apply(&Edit::dig([32.0, 16.0, 16.0], 3.0));
    assert_eq!(dirty, vec![(0, 0, 0), (1, 0, 0)]);
    // The slab of ground, sides and underside included, is still one closed surface.
    assert!(closed(&mesh_all(&w)));
}

#[test]
fn filling_adds_ground_of_its_material() {
    let mut w = flat(1.0, 16.0, (0, 0, 0), (0, 0, 1));
    w.apply(&Edit::fill([16.0, 16.0, 18.0], 3.0, 7));
    assert!(w.distance([16.0, 16.0, 19.0]) < -1.5);
    assert!((w.distance([16.0, 16.0, 21.0])).abs() < 0.05, "the mound's top is 3 above its middle");
    assert_eq!(w.sample(16, 16, 19).1, 7);
    assert_eq!(w.sample(16, 16, 10).1, 1, "old ground keeps its material");
    let m = mesh_all(&w);
    assert!(m.materials.contains(&7) && m.materials.contains(&1));
}

#[test]
fn a_dig_then_the_same_fill_gives_the_ground_back() {
    let mut w = flat(1.0, 16.0, (0, 0, 0), (0, 0, 0));
    let before = w.distance([16.0, 16.0, 15.0]);
    w.apply(&Edit::dig([16.0, 16.0, 11.0], 3.0));
    assert!(w.distance([16.0, 16.0, 11.0]) > 0.0, "a pocket under the surface: a cave");
    assert!(w.distance([16.0, 16.0, 15.0]) < -0.5, "with a roof over it");
    assert!(closed(&mesh_all(&w)), "the cave's wall is a surface of its own, closed");
    w.apply(&Edit::fill([16.0, 16.0, 11.0], 3.0, 1));
    // Joins are rounded, so it is the same ground to within a quarter of a voxel, not to the bit.
    assert!((w.distance([16.0, 16.0, 15.0]) - before).abs() < 0.3);
    assert!(w.distance([16.0, 16.0, 11.0]) < -2.9);
    assert!(w.distance([16.0, 16.0, 16.5]) > 0.0, "and the surface over it has not moved");
}

#[test]
fn painting_changes_material_not_shape() {
    let mut w = flat(1.0, 16.0, (0, 0, 0), (0, 0, 0));
    let shape = mesh_chunk(&w, (0, 0, 0)).positions;
    let dirty = w.apply(&Edit::paint([16.0, 16.0, 16.0], 3.0, 9));
    assert_eq!(dirty, vec![(0, 0, 0)]);
    let m = mesh_chunk(&w, (0, 0, 0));
    assert_eq!(m.positions, shape);
    assert!(m.materials.contains(&9) && m.materials.contains(&1));
}

#[test]
fn smoothing_leaves_flat_ground_alone_and_eases_a_lump() {
    let mut w = flat(1.0, 16.3, (0, 0, 0), (0, 0, 0));
    let d0 = w.digest();
    w.apply(&Edit::smooth([16.0, 16.0, 16.0], 2.0, 1.0));
    assert!((w.distance([16.0, 16.0, 16.3])).abs() < 0.01, "flat stays flat");
    let _ = d0;
    // A small mound: smoothing brings its top down.
    w.apply(&Edit::fill([16.0, 16.0, 17.0], 2.0, 1));
    let top = |w: &World| 19.5 - w.raycast([16.0, 16.0, 19.5], [0.0, 0.0, -1.0], 10.0).unwrap();
    let before = top(&w);
    for _ in 0..4 {
        w.apply(&Edit::smooth([16.0, 16.0, 18.0], 4.0, 1.0));
    }
    assert!(top(&w) < before - 0.2, "{} then {}", before, top(&w));
}

#[test]
fn the_same_edits_give_the_same_bytes() {
    let edits = [
        Edit::dig([20.3, 11.7, 15.2], 3.4),
        Edit::fill([40.1, 20.9, 17.0], 2.2, 5),
        Edit::smooth([22.0, 12.0, 14.0], 3.0, 0.6),
        Edit::paint([30.0, 16.0, 16.0], 6.0, 3),
        Edit::dig([31.9, 31.9, 15.0], 5.0),
    ];
    let make = || {
        let mut w = flat(0.5, 8.0, (0, 0, 0), (3, 1, 1));
        for e in &edits {
            w.apply(&Edit { center: [e.center[0] * 0.5, e.center[1] * 0.5, e.center[2] * 0.5], ..*e });
        }
        w
    };
    let (a, b) = (make(), make());
    assert_eq!(a.digest(), b.digest());
    assert_ne!(a.digest(), flat(0.5, 8.0, (0, 0, 0), (3, 1, 1)).digest());
    // In another order it is another world, which is why edits carry a tick.
    let mut c = flat(0.5, 8.0, (0, 0, 0), (3, 1, 1));
    for e in edits.iter().rev() {
        c.apply(&Edit { center: [e.center[0] * 0.5, e.center[1] * 0.5, e.center[2] * 0.5], ..*e });
    }
    assert_ne!(a.digest(), c.digest());
}

#[test]
fn digging_a_chunk_right_out_frees_it() {
    let mut w = World::new(1.0);
    w.fill((0, 0, 0), (0, 0, 0), |p| {
        let d = ((p[0] - 16.0).powi(2) + (p[1] - 16.0).powi(2) + (p[2] - 16.0).powi(2)).sqrt();
        (d - 6.0, 1)
    });
    assert_eq!(w.dense_count(), 1);
    // Wide enough to clear the ball and the band of distances kept round it.
    w.apply(&Edit::dig([16.0, 16.0, 16.0], 16.0));
    assert_eq!(w.dense_count(), 0);
    assert!(mesh_all(&w).is_empty());
    assert_eq!(w.digest(), World::new(1.0).digest(), "air is air, held or not");
}

#[test]
fn rays_find_the_ground() {
    let w = flat(0.5, 10.0, (0, 0, 0), (1, 1, 1));
    let t = w.raycast([7.0, 7.0, 14.0], [0.0, 0.0, -1.0], 20.0).unwrap();
    assert!((t - 4.0).abs() < 0.05, "{t}");
    let s = 0.5f32.sqrt();
    let t = w.raycast([4.0, 7.0, 13.0], [s, 0.0, -s], 20.0).unwrap();
    assert!((t - 3.0 / s).abs() < 0.08, "{t}");
    assert_eq!(w.raycast([7.0, 7.0, 14.0], [0.0, 0.0, 1.0], 20.0), None);
    assert_eq!(w.raycast([7.0, 7.0, 14.0], [0.0, 0.0, -1.0], 2.0), None, "out of reach");
    assert_eq!(w.raycast([7.0, 7.0, 9.0], [0.0, 0.0, -1.0], 5.0), Some(0.0), "already in it");
}

#[test]
fn a_ball_in_the_ground_is_pushed_out() {
    let w = flat(0.5, 10.0, (0, 0, 0), (1, 1, 1));
    let p = w.push_out([7.0, 7.0, 10.2], 0.5);
    assert!((p[2] - 10.5).abs() < 0.02 && (p[0] - 7.0).abs() < 0.01, "{p:?}");
    assert_eq!(w.push_out([7.0, 7.0, 12.0], 0.5), [7.0, 7.0, 12.0], "clear of the ground it is left alone");
    // Standing in a dug hollow, a body rests on its floor.
    let mut w = flat(0.5, 10.0, (0, 0, 0), (1, 1, 1));
    w.apply(&Edit::dig([7.0, 7.0, 10.0], 2.0));
    let p = w.push_out([7.0, 7.0, 8.2], 0.5);
    assert!((p[2] - 8.5).abs() < 0.05, "{p:?}");
}

#[test]
fn negative_coordinates_work() {
    let (c, r) = ([-20.0, -20.0, -20.0], 7.0);
    let w = ball(1.0, c, r, (-1, -1, -1), (-1, -1, -1));
    assert!((w.distance([-13.0, -20.0, -20.0])).abs() < 0.05);
    let m = mesh_all(&w);
    assert!(closed(&m));
    let mut w = w;
    let dirty = w.apply(&Edit::dig([-20.0, -20.0, -13.0], 2.0));
    assert_eq!(dirty, vec![(-1, -1, -1)]);
    assert!(closed(&mesh_all(&w)));
}


#[test]
fn a_dig_that_grazes_a_surface_leaves_no_slivers() {
    // A ball that only just breaks the surface: with hard joins this leaves a lens of air thinner
    // than a voxel, which meshes as spikes. Rounded, every triangle near the rim is a sane shape.
    let mut w = flat(1.0, 16.3, (0, 0, 0), (0, 0, 0));
    w.apply(&Edit::dig([16.2, 15.7, 19.1], 3.2));
    let m = mesh_chunk(&w, (0, 0, 0));
    assert!(closed(&mesh_all(&w)));
    let mut worst = 0.0f32;
    for (p, n) in m.positions.iter().zip(&m.normals) {
        // Near the rim, no vertex stands up out of the ground it belongs to.
        let r = ((p[0] - 16.2).powi(2) + (p[1] - 15.7).powi(2)).sqrt();
        if r < 6.0 {
            worst = worst.max(p[2] - 16.3);
            assert!(n[2] > 0.2, "a face at the rim has turned on its side: {n:?} at {p:?}");
        }
    }
    assert!(worst < 0.2, "a vertex stands {worst} proud of the ground");
}

#[test]
fn a_repeated_dig_stays_within_its_rounding() {
    // Holding a dig on one spot must not eat on down for ever: the hole grows by the rounding and no more.
    let mut w = flat(1.0, 16.0, (0, 0, 0), (0, 0, 0));
    let dig = Edit::dig([16.0, 16.0, 16.0], 4.0);
    w.apply(&dig);
    let once = w.raycast([16.0, 16.0, 16.0], [0.0, 0.0, -1.0], 10.0).unwrap();
    assert!((once - 4.0).abs() < 0.05, "{once}");
    let mut last = once;
    for _ in 0..200 {
        w.apply(&dig);
        let now = w.raycast([16.0, 16.0, 16.0], [0.0, 0.0, -1.0], 10.0).unwrap();
        assert!(now >= last - 0.001, "a dig never fills");
        last = now;
    }
    assert!(last < 4.0 + edit::BLEND + 0.02, "after 200 the floor is {last} down");
}

#[test]
fn flattening_makes_a_floor() {
    // A slope of one in four, flattened round a point on it.
    let mut w = World::new(0.5);
    w.fill((0, 0, 0), (1, 1, 1), |p| ((p[2] - 8.0 - (p[0] - 16.0) * 0.25) * 0.97, 1));
    let at = [16.0, 16.0, 8.0];
    let height = |w: &World, x: f32| 14.0 - w.raycast([x, 16.0, 14.0], [0.0, 0.0, -1.0], 14.0).unwrap();
    assert!((height(&w, 18.0) - 8.5).abs() < 0.1 && (height(&w, 14.0) - 7.5).abs() < 0.1);
    for _ in 0..6 {
        w.apply(&Edit::flatten(at, 4.0, 3, 1.0));
    }
    for x in [14.5f32, 15.0, 16.0, 17.0, 17.5] {
        assert!((height(&w, x) - 8.0).abs() < 0.08, "the floor at {x} is at {}", height(&w, x));
    }
    assert!((height(&w, 22.0) - 9.5).abs() < 0.1, "outside the ball the slope is as it was");
    assert_eq!(w.material_under([13.5, 16.0, 9.0], 3.0), Some(3), "what was raised is the new material");
    assert_eq!(w.material_under([17.5, 16.0, 9.0], 3.0), Some(1), "what was cut down is still the old");
    assert_eq!(w.material_under([22.0, 16.0, 11.0], 3.0), Some(1));
    assert!(closed(&mesh_all(&w)));
}

#[test]
fn bedrock_is_a_floor_with_no_underside() {
    let mut plain = flat(1.0, 16.0, (0, 0, 0), (0, 0, 0));
    let mut rock = plain.clone();
    rock.set_bedrock(0, 2);
    let under = |m: &Mesh| m.positions.iter().filter(|p| p[2] < 1.0 && p[0] > 4.0 && p[0] < 28.0 && p[1] > 4.0 && p[1] < 28.0).count();
    assert!(under(&mesh_all(&plain)) > 100, "without it the block of ground has an underside");
    assert_eq!(under(&mesh_all(&rock)), 0);
    // Digging down through the filled ground goes on into the bedrock, and the hole has a floor.
    for z in [10.0f32, 6.0, 2.0, -2.0, -6.0] {
        plain.apply(&Edit::dig([16.0, 16.0, z], 3.0));
        rock.apply(&Edit::dig([16.0, 16.0, z], 3.0));
    }
    assert!(rock.distance([16.0, 16.0, -6.0]) > 0.0 && rock.distance([16.0, 16.0, -12.0]) < 0.0);
    assert_eq!(rock.material_under([16.0, 16.0, -6.0], 6.0), Some(2));
    assert_eq!(rock.raycast([16.0, 16.0, 12.0], [0.0, 0.0, -1.0], 60.0).map(|t| (t - 21.0).abs() < 1.0), Some(true));
    assert_eq!(plain.raycast([16.0, 16.0, 12.0], [0.0, 0.0, -1.0], 60.0), None, "without it the hole goes through");
    assert_ne!(rock.digest(), plain.digest());
}

#[test]
fn a_cave_is_more_shut_in_than_a_hillside() {
    let mut w = World::new(0.5);
    demo::fill(&mut w, 8, 4, 7);
    let l = demo::layout(0.5, 8, 4, 7);
    let chamber = [l.cave[1][0], l.cave[1][1], l.cave[1][2] + 1.0];
    let mid = l.size * 0.5;
    let open = [mid + 20.0, mid + 30.0, l.top - 1.0 - w.raycast([mid + 20.0, mid + 30.0, l.top - 1.0], [0.0, 0.0, -1.0], l.top).unwrap() + 1.6];
    let (inside, near) = w.enclosure(chamber, 20.0);
    let (outside, _) = w.enclosure(open, 20.0);
    assert!(inside > 0.85, "the chamber is {inside} shut in");
    assert!(outside < 0.35, "open ground is {outside} shut in");
    assert!(near > 2.0 && near < 12.0, "the chamber's walls are {near} away on average");
}

/// How high the ground stands at each column of a square, in world units, and the steepest step
/// between neighbours as rise over run.
fn heights(w: &World, lo: i32, hi: i32, from: f32) -> (Vec<f32>, f32) {
    let n = (hi - lo + 1) as usize;
    let mut h = vec![0.0f32; n * n];
    for y in 0..n {
        for x in 0..n {
            let p = [(lo + x as i32) as f32 * w.voxel, (lo + y as i32) as f32 * w.voxel, from];
            h[y * n + x] = from - w.raycast(p, [0.0, 0.0, -1.0], 60.0).unwrap();
        }
    }
    let mut steepest = 0.0f32;
    for y in 0..n {
        for x in 0..n - 1 {
            steepest = steepest.max((h[y * n + x] - h[y * n + x + 1]).abs() / w.voxel);
            steepest = steepest.max((h[x * n + y] - h[(x + 1) * n + y]).abs() / w.voxel);
        }
    }
    (h, steepest)
}

fn sand(top: f32) -> World {
    let mut w = World::new(0.5);
    // Sand four units deep over rock.
    w.fill((0, 0, 0), (2, 2, 1), |p| (p[2] - top, if p[2] > top - 4.0 { demo::SAND } else { demo::ROCK }));
    w.set_bedrock(0, demo::ROCK);
    w
}

#[test]
fn a_pit_in_sand_falls_in_to_its_angle_of_repose() {
    let mut w = sand(12.0);
    let at = [24.0, 24.0, 12.0];
    w.apply(&Edit::dig(at, 3.0));
    let (before, steep_before) = heights(&w, 28, 68, 20.0);
    assert!(steep_before > 1.5, "the fresh pit's sides are steep: {steep_before}");
    let mut calls = 0;
    while !w.settle(at, 9.0, 4, &demo::repose).is_empty() {
        calls += 1;
        assert!(calls < 400, "it never comes to rest");
    }
    let (after, steep_after) = heights(&w, 28, 68, 20.0);
    assert!(steep_after < 0.65 + 0.12, "at rest nothing is steeper than sand stands: {steep_after}");
    // None of it is lost: the ground over the whole square averages what it did.
    let (sum_before, sum_after): (f32, f32) = (before.iter().sum(), after.iter().sum());
    assert!((sum_before - sum_after).abs() / (before.len() as f32) < 0.004, "{sum_before} then {sum_after}");
    // The pit is shallower and wider than it was dug.
    let middle = 20.0 - w.raycast([24.0, 24.0, 20.0], [0.0, 0.0, -1.0], 30.0).unwrap();
    assert!(middle > 8.95 && middle < 10.5, "its floor, dug to 9, is at {middle}");
    let rim = 20.0 - w.raycast([27.5, 24.0, 20.0], [0.0, 0.0, -1.0], 30.0).unwrap();
    assert!(rim < 11.8, "and its rim, at {rim}, has gone down into it");
    // Round, not square: as far in along a diagonal as along an axis.
    let corner = 20.0 - w.raycast([24.0 + 2.47, 24.0 + 2.47, 20.0], [0.0, 0.0, -1.0], 30.0).unwrap();
    assert!((corner - rim).abs() < 0.25, "3.5 out it is {rim} along an axis and {corner} on the diagonal");
    assert!(closed_but_for(&mesh_all(&w), |p| p[2] < 0.6));
    assert!(w.settle(at, 9.0, 4, &demo::repose).is_empty(), "and then it stays put");
    println!("sand pit at rest after {calls} calls of 4 rounds; steepest {steep_before:.2} then {steep_after:.2}");
}

#[test]
fn rock_holds_and_slumping_is_the_same_everywhere() {
    // The same pit in rock does not move.
    let mut w = World::new(0.5);
    w.fill((0, 0, 0), (2, 2, 1), |p| (p[2] - 12.0, demo::ROCK));
    w.apply(&Edit::dig([24.0, 24.0, 12.0], 3.0));
    let d = w.digest();
    assert!(w.settle([24.0, 24.0, 12.0], 9.0, 8, &demo::repose).is_empty());
    assert_eq!(w.digest(), d);
    // Two machines that settle the same sand hold the same bytes after every call.
    let (mut a, mut b) = (sand(12.0), sand(12.0));
    for w in [&mut a, &mut b] {
        w.apply(&Edit::dig([24.3, 23.8, 12.0], 2.6));
    }
    for _ in 0..10 {
        a.settle([24.3, 23.8, 12.0], 8.0, 3, &demo::repose);
        b.settle([24.3, 23.8, 12.0], 8.0, 3, &demo::repose);
        assert_eq!(a.digest(), b.digest());
    }
}

#[test]
fn a_heap_of_sand_spreads_over_rock_and_stays_sand() {
    let mut w = World::new(0.5);
    w.fill((0, 0, 0), (2, 2, 1), |p| (p[2] - 8.0, demo::ROCK));
    w.set_bedrock(0, demo::ROCK);
    let at = [24.0, 24.0, 9.0];
    w.apply(&Edit::fill(at, 3.0, demo::SAND));
    let peak = |w: &World| 20.0 - w.raycast([24.0, 24.0, 20.0], [0.0, 0.0, -1.0], 30.0).unwrap();
    let (before, _) = heights(&w, 28, 68, 20.0);
    let tall = peak(&w);
    assert!((tall - 12.0).abs() < 0.1);
    let mut calls = 0;
    while !w.settle(at, 10.0, 4, &demo::repose).is_empty() {
        calls += 1;
        assert!(calls < 600, "it never comes to rest");
    }
    let (after, steep) = heights(&w, 28, 68, 20.0);
    assert!(peak(&w) < tall - 0.5, "the heap has sunk from {tall} to {}", peak(&w));
    println!("sand heap at rest after {calls} calls; peak {tall:.2} then {:.2}", peak(&w));
    assert!(steep < 0.65 + 0.12, "{steep}");
    let (sum_before, sum_after): (f32, f32) = (before.iter().sum(), after.iter().sum());
    assert!((sum_before - sum_after).abs() / (before.len() as f32) < 0.004, "{sum_before} then {sum_after}");
    // Where it spread to is sand lying on the rock, and the rock under it has not been cut into.
    assert_eq!(w.material_under([27.5, 24.0, 12.0], 6.0), Some(demo::SAND));
    assert!(20.0 - w.raycast([27.5, 24.0, 20.0], [0.0, 0.0, -1.0], 30.0).unwrap() > 8.05);
    let far = heights(&w, 30, 34, 20.0).0;
    assert!(far.iter().all(|h| (h - 8.0).abs() < 0.02), "away from the heap the rock floor is as it was");
    assert_eq!(w.material_under([13.0, 13.0, 12.0], 6.0), Some(demo::ROCK));
}

#[test]
fn the_demo_ground_has_what_it_says() {
    let (across, up, seed) = (8, 4, 7);
    let mut w = World::new(0.5);
    demo::fill(&mut w, across, up, seed);
    let l = demo::layout(0.5, across, up, seed);
    assert_eq!((l.size, l.top), (128.0, 64.0));
    // Ground under the sky in the middle of the map.
    let mid = l.size * 0.5;
    let t = w.raycast([mid + 20.0, mid + 30.0, l.top - 1.0], [0.0, 0.0, -1.0], l.top).expect("ground");
    assert!(t > 5.0 && t < l.top - 5.0, "{t}");
    // The cave: air all along its line, rock overhead in the chamber, and a way in from the west mouth.
    for k in 0..3 {
        for s in 0..=10 {
            let f = s as f32 / 10.0;
            let p = [0, 1, 2].map(|i| l.cave[k][i] + (l.cave[k + 1][i] - l.cave[k][i]) * f);
            assert!(w.distance(p) > 0.5, "the cave is blocked at {p:?}");
        }
    }
    let chamber = l.cave[1];
    let roof = w.raycast(chamber, [0.0, 0.0, 1.0], 20.0).expect("a roof over the chamber");
    assert!(roof > 3.0 && roof < 8.0, "{roof}");
    assert!(w.distance([chamber[0], chamber[1], chamber[2] + roof + 2.0]) < 0.0, "rock above the roof");
    assert!(w.raycast([chamber[0], chamber[1], l.top - 1.0], [0.0, 0.0, -1.0], l.top).unwrap() < l.top - chamber[2] - 8.0, "open ground far above it");
    // The crag overhangs: standing east of its foot there is stone overhead and then sky.
    let under = [l.crag[0] + 9.0, l.crag[1], l.crag[2] + 3.0];
    assert!(w.distance(under) > 0.0, "open air beside the crag's foot");
    let up_to = w.raycast(under, [0.0, 0.0, 1.0], 20.0).expect("the overhang");
    assert!(up_to > 1.0 && up_to < 14.0, "{up_to}");
    // All four materials show at the surface, and it has no cracks: every edge that is not along the
    // map's own foot, where the ground meets the bedrock, is shared.
    let m = mesh_all(&w);
    for k in [demo::GRASS, demo::SOIL, demo::ROCK, demo::SAND] {
        assert!(m.materials.contains(&k), "material {k} is nowhere on the surface");
    }
    assert!(closed_but_for(&m, |p| p[2] < 0.6));
    assert!(m.positions.iter().all(|p| p[2] > -0.6), "nothing is drawn under the map");
    // The same seed, the same ground.
    let mut again = World::new(0.5);
    demo::fill(&mut again, across, up, seed);
    assert_eq!(w.digest(), again.digest());
    println!("demo ground: {} triangles, {} of {} chunks dense", m.triangles(), w.dense_count(), w.keys().len());
}

/// `cargo test -p terrain --release timings -- --ignored --nocapture`
#[test]
#[ignore]
fn timings() {
    use std::time::Instant;
    // Rolling ground with the surface through every chunk of a 4 x 4 layer.
    let mut w = World::new(0.5);
    let t = Instant::now();
    w.fill((0, 0, 0), (3, 3, 0), |p| (p[2] - 8.0 - ((p[0] * 0.21).sin() + (p[1] * 0.17).cos()) * 2.0, 1));
    println!("fill 16 chunks: {:.2} ms each", t.elapsed().as_secs_f64() * 1000.0 / 16.0);
    let t = Instant::now();
    let mut tris = 0;
    for k in w.keys() {
        tris += mesh_chunk(&w, k).triangles();
    }
    println!("mesh 16 chunks: {:.2} ms each, {} triangles each", t.elapsed().as_secs_f64() * 1000.0 / 16.0, tris / 16);
    let t = Instant::now();
    let mut dirty = 0;
    for i in 0..100 {
        dirty += w.apply(&Edit::dig([8.0 + (i % 10) as f32 * 4.0, 8.0 + (i / 10) as f32 * 4.0, 8.0], 2.0)).len();
    }
    println!("dig, 2 unit ball (4 voxels): {:.3} ms each, {:.1} chunks to remesh", t.elapsed().as_secs_f64() * 10.0, dirty as f32 / 100.0);
    let t = Instant::now();
    let mut hit = 0.0;
    for i in 0..100_000 {
        hit += w.distance([10.0 + (i % 317) as f32 * 0.1, 10.0 + (i % 211) as f32 * 0.1, 8.0]);
    }
    println!("distance: {:.0} ns each ({hit:.0})", t.elapsed().as_secs_f64() * 1e9 / 100_000.0);
}

/// `cargo test -p terrain --release demo_timing -- --ignored --nocapture`
#[test]
#[ignore]
fn demo_timing() {
    let t = std::time::Instant::now();
    let mut w = World::new(0.5);
    demo::fill(&mut w, 16, 4, 7);
    println!("demo fill 16 x 16 x 4 chunks: {:.0} ms, {} dense", t.elapsed().as_secs_f64() * 1000.0, w.dense_count());
    let t = std::time::Instant::now();
    let m = mesh_all(&w);
    println!("mesh all: {:.0} ms, {} triangles", t.elapsed().as_secs_f64() * 1000.0, m.triangles());
}

/// Every sample the same, whichever way each world holds it.
fn same_ground(a: &World, b: &World) -> bool {
    a.changes_from(b, a.keys().into_iter().chain(b.keys())).is_empty()
}

#[test]
fn changes_sent_to_an_untouched_world_make_it_the_same() {
    let make = || {
        let mut w = World::new(0.5);
        demo::fill(&mut w, 4, 4, 7);
        w
    };
    let base = make();
    let mut w = base.clone();
    let mut touched = std::collections::BTreeSet::new();
    for i in 0..12 {
        let x = 12.0 + i as f32 * 3.0;
        let z = 63.0 - w.raycast([x, 30.0, 63.0], [0.0, 0.0, -1.0], 63.0).unwrap();
        touched.extend(w.apply(&if i % 3 == 2 { Edit::fill([x, 30.0, z + 1.0], 2.0, demo::SAND) } else { Edit::dig([x, 30.0, z], 2.5) }));
        for _ in 0..20 {
            touched.extend(w.settle([x, 30.0, z], 7.0, 3, &demo::repose));
        }
    }
    let bytes = w.changes_from(&base, touched.iter().copied());
    let mut far = make();
    let dirty = far.take_changes(&bytes).expect("good changes");
    assert!(!dirty.is_empty() && same_ground(&w, &far));
    assert_eq!(w.digest(), far.digest());
    println!("{} chunks touched, {} bytes", touched.len(), bytes.len());
    // Damaged bytes are refused or change something; they never bring the program down.
    for cut in (0..bytes.len()).step_by(bytes.len() / 40 + 1) {
        let _ = make_small().take_changes(&bytes[..cut]);
        let mut bad = bytes.clone();
        bad[cut] ^= 0xff;
        let _ = make_small().take_changes(&bad);
    }
}

fn make_small() -> World {
    World::new(0.5)
}

#[test]
fn the_demo_ground_is_the_same_on_every_machine() {
    let mut w = World::new(0.5);
    demo::fill(&mut w, 4, 4, 7);
    // Written down once. If this fails after changing `demo.rs`, print the new one; if it fails on one kind of
    // machine and not another, something in making the ground is not plain arithmetic.
    assert_eq!(format!("{:016x}", w.digest()), "099ca9ca0eb493f4");
}

#[test]
fn a_body_walks_into_the_cave_and_stands_under_its_roof() {
    use crate::body::{Body, Place, Pool, Wish, WALK};
    let mut w = World::new(0.5);
    demo::fill(&mut w, 16, 4, 7);
    let l = demo::layout(0.5, 16, 4, 7);
    let pool = Pool::find(&w, l.hollow, l.top);
    let g = Place { world: &w, pool: Some(&pool), rocks: &[], top: l.top };
    let mut b = Body::at([l.cave[0][0] - 9.0, l.cave[0][1], l.cave[0][2] + 4.0]);
    let still = Wish::default();
    for _ in 0..180 {
        b.step(&g, &still, 1.0 / 60.0);
    }
    assert!(b.on_ground);
    let from = b.pos;
    for _ in 0..60 {
        b.step(&g, &still, 1.0 / 60.0);
    }
    assert_eq!(from, b.pos, "standing still is standing still");
    // Along the cave's line to its chamber.
    let mut leg = 0;
    let mut ticks = 0;
    while leg < 2 && ticks < 6000 {
        let to = l.cave[leg];
        let (dx, dy) = (to[0] - b.pos[0], to[1] - b.pos[1]);
        if dx * dx + dy * dy < 2.0 {
            leg += 1;
            continue;
        }
        let wish = Wish { ahead: 1.0, yaw: (-dx).atan2(-dy), ..Default::default() };
        let was = b.pos;
        b.step(&g, &wish, 1.0 / 60.0);
        let went = ((b.pos[0] - was[0]).powi(2) + (b.pos[1] - was[1]).powi(2)).sqrt();
        assert!(went < WALK * 3.0 / 60.0 || !b.on_ground, "{went} in a step");
        ticks += 1;
    }
    assert_eq!(leg, 2, "it did not get to the chamber: {:?} after {ticks}", b);
    let roof = w.raycast(b.eye(), [0.0, 0.0, 1.0], 20.0).expect("a roof");
    assert!(roof > 0.2 && roof < 14.0, "{roof}");
    // Dropped in the pond it floats.
    let mut b = Body::at([pool.at[0], pool.at[1], pool.at[2] + 2.0]);
    let mut splash = 0.0f32;
    for _ in 0..400 {
        splash = splash.max(b.step(&g, &still, 1.0 / 60.0).splashed);
    }
    assert!(b.swimming && splash > 2.0 && b.eye()[2] > pool.at[2]);
}

#[test]
fn the_weather_is_mostly_fair_with_rain_and_the_odd_storm_and_the_same_for_all() {
    use crate::weather::{at, find, storm, strike};
    let (mut cloudy, mut wet, mut storms, mut strikes) = (0, 0, 0, 0);
    let (mut fallouts, mut ethers) = (0, 0);
    let hours = 24;
    for s in 0..hours * 3600 {
        let sky = at(7, s as f64);
        for v in [sky.cloud, sky.rain, sky.wind, sky.mist, sky.fallout, sky.ether, sky.cold] {
            let _ = (fallouts, ethers);
            assert!((0.0..=1.0).contains(&v), "{sky:?} at {s}");
        }
        cloudy += (sky.cloud > 0.5) as i32;
        fallouts += (sky.fallout > 0.3) as i32;
        ethers += (sky.ether > 0.3) as i32;
        assert!(sky.fallout == 0.0 || sky.ether < 1.0 - sky.fallout + 0.001);
        wet += (sky.rain > 0.05) as i32;
        storms += storm(7, s as f64) as i32;
        if let Some(k) = strike(7, s) {
            assert!(storm(7, s as f64) && k.when >= s as f64 && k.when < s as f64 + 1.0 && k.far >= 250.0);
            strikes += 1;
        }
        // It comes on and goes off: nothing jumps from one second to the next.
        let next = at(7, s as f64 + 1.0);
        assert!((next.cloud - sky.cloud).abs() < 0.05 && (next.rain - sky.rain).abs() < 0.05 && (next.wind - sky.wind).abs() < 0.05);
    }
    let share = |n: i32| n as f32 / (hours * 3600) as f32;
    println!("cloudy {:.2}, rain {:.2}, storm {:.3}, {} strikes in {} hours", share(cloudy), share(wet), share(storms), strikes, hours);
    assert!((0.25..0.6).contains(&share(cloudy)), "cloudy {}", share(cloudy));
    assert!((0.12..0.35).contains(&share(wet)), "raining {}", share(wet));
    assert!((0.02..0.12).contains(&share(storms)), "storm {}", share(storms));
    assert!(strikes > 100);
    println!("fallout {:.3}, ethereal {:.3}", share(fallouts), share(ethers));
    assert!((0.01..0.12).contains(&share(fallouts)) && (0.01..0.12).contains(&share(ethers)));
    // The hour and the moon go round, and start where they are told to.
    let (h, m) = crate::weather::hour(0.722, 0.0);
    assert!((h - 0.722).abs() < 1e-9 && (0.0..1.0).contains(&m));
    assert!((crate::weather::hour(0.0, crate::weather::DAY * 2.5).0 - 0.5).abs() < 1e-9);
    // Pinned: if these move, somebody's computer has other weather than the server's.
    let sky = at(7, 123456.75);
    let strange = at(7, 3210.0);
    assert_eq!([sky.cloud.to_bits(), sky.rain.to_bits(), sky.wind.to_bits(), sky.mist.to_bits(), strange.fallout.to_bits(), strange.ether.to_bits()], PINNED_SKY, "{sky:?}");
    // Another seed, other weather; and each kind can be found.
    assert!(at(8, 5000.0) != at(7, 5000.0));
    assert!(find(7, 0.0, |s, _| s.cloud < 0.1 && s.rain == 0.0).is_some());
    assert!(find(7, 0.0, |_, storm| storm).is_some());
}
const PINNED_SKY: [u32; 6] = [1039857160, 0, 1050898215, 1036589354, 0, 1065353216];

/// The seams are there to be found: each ore in the demo's ground, less of it the dearer it is, none of it
/// at the surface, and coal where the cave cuts through it.
#[test]
fn the_ground_has_seams_in_it() {
    use demo::{COAL, DIAMOND, MATERIALS, ROCK};
    let mut w = World::new(0.5);
    demo::fill(&mut w, 16, 4, 7);
    let mut count = [0u64; MATERIALS];
    for (cx, cy, cz) in w.keys() {
        for z in 0..CHUNK {
            for y in 0..CHUNK {
                for x in 0..CHUNK {
                    let (d, m) = w.sample(cx * CHUNK + x, cy * CHUNK + y, cz * CHUNK + z);
                    if d < 0 {
                        count[m as usize] += 1;
                    }
                }
            }
        }
    }
    println!("ground by material, in samples of chunks with a surface: {count:?}");
    for m in COAL..=DIAMOND {
        assert!(count[m as usize] > 100, "none of {}", demo::NAMES[m as usize]);
    }
    for m in COAL..DIAMOND {
        assert!(count[m as usize] > count[m as usize + 1], "{} is not rarer than {}", demo::NAMES[m as usize + 1], demo::NAMES[m as usize]);
    }
    let ores: u64 = count[COAL as usize..].iter().sum();
    assert!(ores * 40 < count[ROCK as usize], "more ore than rock can hold: {ores} of {}", count[ROCK as usize]);
    // What is seen of it: a little, in the cave and on cut faces, and no more.
    let m = mesh_all(&w);
    let seen = m.materials.iter().filter(|k| **k >= COAL).count();
    println!("{seen} of {} vertices of the surface are ore", m.materials.len());
    assert!(seen > 5 && seen * 150 < m.materials.len(), "{seen} of {}", m.materials.len());
}

// ---- a country too big to hold ----

fn country_round(l: &crate::land::Land, reach: i32) -> (World, (i32, i32)) {
    let at = l.start();
    let edge = CHUNK as f32 * l.voxel;
    let mid = ((at[0] / edge) as i32, (at[1] / edge) as i32);
    let mut w = World::of(l.clone());
    for cy in mid.1 - reach..=mid.1 + reach {
        for cx in mid.0 - reach..=mid.0 + reach {
            w.load_column(cx, cy);
        }
    }
    (w, mid)
}

#[test]
fn any_chunk_of_the_country_is_the_same_made_alone() {
    let l = crate::land::Land::new(7);
    let (w, mid) = country_round(&l, 2);
    let mut held = 0;
    for key in w.keys() {
        assert_eq!(w.chunk(key), Some(&l.chunk(key)), "{key:?}");
        held += 1;
    }
    assert!(held >= 25, "{held} chunks for 25 columns");
    // And what is not held is what the world says it is: rock below, air above, with no surface in it.
    for cz in 0..28 {
        let key = (mid.0, mid.1, cz);
        if w.chunk(key).is_none() {
            let made = l.chunk(key);
            let (d, _) = w.sample(key.0 * CHUNK + 5, key.1 * CHUNK + 5, key.2 * CHUNK + 5);
            match made {
                Chunk::Uniform { solid, .. } => assert_eq!(d < 0, solid, "{key:?}"),
                Chunk::Dense { dist, .. } => assert!(dist.iter().all(|&x| x == d), "{key:?} has a surface and is not held"),
            }
        }
    }
}

#[test]
fn the_country_has_no_seams_between_its_columns() {
    let l = crate::land::Land::new(7);
    let (w, mid) = country_round(&l, 2);
    let edge = CHUNK as f32 * l.voxel;
    // Along a line that crosses four column borders, the ground is where the country says, with no step.
    let y = (mid.1 as f32 + 0.37) * edge;
    let mut last: Option<f32> = None;
    let mut x = (mid.0 - 2) as f32 * edge + 1.0;
    while x < (mid.0 + 3) as f32 * edge - 1.0 {
        let want = l.height(x, y);
        let t = w.raycast([x, y, want + 6.0], [0.0, 0.0, -1.0], 14.0).unwrap_or_else(|| panic!("no ground at {x}"));
        let got = want + 6.0 - t;
        assert!((got - want).abs() < 0.6, "at {x}: ground {got}, country {want}");
        if let Some(before) = last {
            assert!((got - before).abs() < 1.2, "a step of {} at {x}", got - before);
        }
        last = Some(got);
        x += 0.25;
    }
}

#[test]
fn what_is_dug_outlasts_the_ground_being_let_go() {
    let l = crate::land::Land::new(7);
    let (mut w, mid) = country_round(&l, 1);
    let at = l.start();
    let untouched = w.digest();
    let dig = Edit::dig([at[0], at[1], at[2] - 6.0], 3.0);
    w.realise(dig.center, dig.radius);
    assert_eq!(w.digest(), untouched, "making deep ground real is not a change");
    let before = w.tally(dig.center, dig.radius);
    w.apply(&dig);
    let after = w.tally(dig.center, dig.radius);
    assert!(before.iter().sum::<f32>() - after.iter().sum::<f32>() > 60.0);
    let dug = w.digest();
    assert_ne!(dug, untouched);
    let hole = w.distance(dig.center);
    assert!(hole > 0.5);
    let held = w.keys().len();
    for cy in mid.1 - 1..=mid.1 + 1 {
        for cx in mid.0 - 1..=mid.0 + 1 {
            w.drop_column(cx, cy);
        }
    }
    assert_eq!(w.columns_held(), 0);
    assert_eq!(w.keys(), w.edited(), "only what was changed is kept");
    assert!(w.keys().len() < held);
    for cy in mid.1 - 1..=mid.1 + 1 {
        for cx in mid.0 - 1..=mid.0 + 1 {
            w.load_column(cx, cy);
        }
    }
    assert_eq!(w.digest(), dug);
    assert_eq!(w.distance(dig.center), hole);
}

/// What a big country costs: `cargo test -p terrain --release the_cost_of_a_country -- --ignored --nocapture`.
#[test]
#[ignore]
fn the_cost_of_a_country() {
    use crate::land::{Land, SEA};
    let l = Land::new(7);
    let (mut sea, mut high, mut dry, mut top, mut all) = (0, 0, 0, 0.0f32, 0);
    let mut y = 32.0;
    while y < l.size {
        let mut x = 32.0;
        while x < l.size {
            let h = l.height(x, y);
            all += 1;
            sea += (h < SEA) as u32;
            high += (h > SEA + 150.0) as u32;
            dry += (h >= SEA && l.dry(x, y)) as u32;
            top = top.max(h);
            x += 64.0;
        }
        y += 64.0;
    }
    let t = std::time::Instant::now();
    let _ = Land::new(8);
    let long: f32 = l.rivers().iter().map(|p| ((p.b[0] - p.a[0]).powi(2) + (p.b[1] - p.a[1]).powi(2)).sqrt()).sum();
    let widest = l.rivers().iter().map(|p| p.wide).fold(0.0, f32::max);
    let (lakes, cell) = l.hydro().lakes();
    println!("water worked out in {:.0} ms: {} stretches of river, {:.0} km of it, the widest {:.1}; lakes {:.1} square km",
        t.elapsed().as_secs_f64() * 1000.0, l.rivers().len(), long / 1000.0, widest, lakes as f32 * cell * cell / 1e6);
    println!("country {} km across: {}% sea, {}% over 150 up, {}% dry, highest {:.0} over the sea; start {:?}",
        l.size / 1000.0, sea * 100 / all, high * 100 / all, dry * 100 / all, top - SEA, l.start());
    for (name, at) in [("start", l.start()), ("mountain", {
        let mut best = [0.0, 0.0, 0.0f32];
        let mut y = 32.0;
        while y < l.size { let mut x = 32.0; while x < l.size { let h = l.height(x, y); if h > best[2] { best = [x, y, h]; } x += 64.0; } y += 64.0; }
        best
    })] {
        let edge = CHUNK as f32 * l.voxel;
        let mid = ((at[0] / edge) as i32, (at[1] / edge) as i32);
        for reach in [4, 12] {
            let mut w = World::of(l.clone());
            let t = std::time::Instant::now();
            for cy in mid.1 - reach..=mid.1 + reach {
                for cx in mid.0 - reach..=mid.0 + reach {
                    w.load_column(cx, cy);
                }
            }
            let cols = w.columns_held();
            let ms = t.elapsed().as_secs_f64() * 1000.0;
            println!("{name}: {} m each way, {cols} columns in {ms:.0} ms on one thread ({:.2} ms each), {} chunks held, {} dense, about {} MB",
                reach as f32 * edge, ms / cols as f64, w.keys().len(), w.dense_count(), w.dense_count() * 98 / 1024);
        }
    }
}

#[test]
fn rivers_run_downhill_to_a_lake_or_the_sea() {
    let l = crate::land::Land::new(7);
    let rivers = l.rivers();
    assert!(rivers.len() > 500, "{} stretches of river", rivers.len());
    let again = crate::land::Land::new(7);
    assert_eq!(rivers.len(), again.rivers().len());
    let (mut wet_mid, mut ends_wet) = (0, 0);
    for (k, p) in rivers.iter().enumerate() {
        assert!(p.zb <= p.za + 1e-3, "stretch {k} climbs from {} to {}", p.za, p.zb);
        assert_eq!((p.a, p.b, p.za), (again.rivers()[k].a, again.rivers()[k].b, again.rivers()[k].za));
        // Where it ends another begins, or there is a lake or the sea.
        let on = rivers.iter().any(|q| (q.a[0] - p.b[0]).abs() < 0.01 && (q.a[1] - p.b[1]).abs() < 0.01);
        let wet = l.hydro().still(p.b[0], p.b[1]).is_some();
        assert!(on || wet, "stretch {k} ends at {:?} in dry ground", p.b);
        ends_wet += (!on) as u32;
        // There is water in it, at its own level, and the bed is under that.
        let m = [(p.a[0] + 2.0 * p.c[0] + p.b[0]) * 0.25, (p.a[1] + 2.0 * p.c[1] + p.b[1]) * 0.25];
        if let Some((level, _)) = l.water(m[0], m[1]) {
            wet_mid += 1;
            assert!(l.height(m[0], m[1]) < level);
        }
    }
    assert!(wet_mid * 10 > rivers.len() * 9, "{wet_mid} of {} have water in their middles", rivers.len());
    assert!(ends_wet > 10, "{ends_wet} mouths");
}

#[test]
fn a_country_is_its_seed_and_what_was_done_to_it() {
    let l = crate::land::Land::new(7);
    let (mut w, _) = country_round(&l, 1);
    let at = l.start();
    for k in 0..3 {
        let dig = Edit::dig([at[0] + k as f32 * 2.0, at[1], at[2] - 1.0 - k as f32 * 3.0], 3.0);
        w.realise(dig.center, dig.radius);
        w.apply(&dig);
    }
    let kept = w.changed_bytes();
    assert!(!kept.is_empty());
    // Another machine, another day: the same seed, nothing held, and the bytes.
    let (mut again, _) = country_round(&l, 0);
    assert_eq!(again.restore_changed(&kept), Some(w.edited().len()));
    assert_eq!(again.digest(), w.digest());
    assert_eq!(again.changed_bytes(), kept);
    assert_eq!(again.restore_changed(&kept[..kept.len() - 5]), None);
}

#[test]
fn a_chart_is_the_country() {
    use crate::land::{Land, SEA};
    let l = Land::new(7);
    let n = 256;
    let began = std::time::Instant::now();
    let (high, look) = crate::chart::rows(&l, 0.0, 0.0, l.size, n, 0, n);
    eprintln!("{} dots in {:?}", n * n, began.elapsed());
    assert_eq!((high.len(), look.len()), (n * n * 2, n * n * 4));
    // Made in two halves it is the same chart.
    let (a, _) = crate::chart::rows(&l, 0.0, 0.0, l.size, n, 0, n / 2);
    let (b, _) = crate::chart::rows(&l, 0.0, 0.0, l.size, n, n / 2, n);
    assert!(high == [a, b].concat());
    // A dot is the ground there, and wet where the country says there is water.
    let step = l.size / n as f32;
    for (i, j) in [(128usize, 128usize), (40, 200), (3, 3), (200, 90)] {
        let (x, y) = ((i as f32 + 0.5) * step, (j as f32 + 0.5) * step);
        let k = (j * n + i) * 2;
        assert_eq!(high[k], l.height(x, y));
        assert_eq!(high[k + 1] > 0.0, l.hydro().still(x, y).is_some_and(|s| l.height(x, y) < s.0));
    }
    // The corner is sea; there are tops and lakes, the highest and the biggest first.
    assert!(high[0] < SEA && high[1] > 0.0);
    let (tops, lakes) = crate::chart::features(&high, 0.0, 0.0, l.size, n, 900.0);
    assert!(tops.len() > 3 && tops.windows(2).all(|w| w[0][2] >= w[1][2]));
    assert!(lakes.len() > 3 && lakes.windows(2).all(|w| w[0][2] >= w[1][2]));
    for t in &lakes {
        assert!(l.water(t[0], t[1]).is_some_and(|w| w.0 > SEA));
    }
}

/// A picture of the whole country, for looking at while its shape is worked on: `CHART=/path.ppm cargo test -p
/// terrain --release picture_of_the_country -- --ignored`.
#[test]
#[ignore]
fn picture_of_the_country() {
    use crate::land::{Land, SEA};
    let Ok(path) = std::env::var("CHART") else { return };
    let l = Land::new(std::env::var("SEED").ok().and_then(|s| s.parse().ok()).unwrap_or(7));
    let n = 1024usize;
    let step = l.size / n as f32;
    let (high, look) = crate::chart::rows(&l, 0.0, 0.0, l.size, n, 0, n);
    let mut out = format!("P6\n{n} {n}\n255\n").into_bytes();
    let (mut land, mut lake) = (0usize, 0usize);
    for j in 0..n {
        for i in 0..n {
            let k = j * n + i;
            let (h, depth) = (high[k * 2], high[k * 2 + 1]);
            let at = |di: i32, dj: i32| high[(((j as i32 + dj).clamp(0, n as i32 - 1)) as usize * n + (i as i32 + di).clamp(0, n as i32 - 1) as usize) * 2];
            let (dx, dy) = ((at(1, 0) - at(-1, 0)) / (2.0 * step), (at(0, 1) - at(0, -1)) / (2.0 * step));
            let lit = (0.75 + (-dx - dy) * 1.1).clamp(0.45, 1.2);
            let up = h - SEA;
            let mix = |a: [f32; 3], b: [f32; 3], t: f32| [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
            let ramp = |lo: f32, hi: f32| ((up - lo) / (hi - lo)).clamp(0.0, 1.0);
            let mut c = [0.55, 0.66, 0.42];
            c = mix(c, [0.74, 0.74, 0.50], ramp(20.0, 90.0));
            c = mix(c, [0.72, 0.62, 0.48], ramp(90.0, 200.0));
            c = mix(c, [0.93, 0.93, 0.91], ramp(230.0, 350.0));
            c = mix(c, [0.36, 0.50, 0.32], look[k * 4 + 2] as f32 / 255.0 * 0.8);
            c = mix(c, [0.62, 0.60, 0.58], look[k * 4] as f32 / 255.0 * 0.6);
            c = mix(c, [0.90, 0.84, 0.64], look[k * 4 + 1] as f32 / 255.0);
            c = [c[0] * lit, c[1] * lit, c[2] * lit];
            if depth > 0.0 {
                c = if h + depth > SEA + 0.5 { lake += 1; [0.30, 0.52, 0.78] } else { mix([0.62, 0.80, 0.84], [0.25, 0.42, 0.60], (depth / 40.0).min(1.0)) };
            } else {
                land += 1;
                if (look[k * 4 + 3] as f32) / 4.0 - 16.0 < 6.0 {
                    c = [0.20, 0.40, 0.75];
                }
            }
            out.extend(c.iter().map(|v| (v.clamp(0.0, 1.0) * 255.0) as u8));
        }
    }
    std::fs::write(&path, out).unwrap();
    let highest = high.chunks(2).map(|c| c[0]).fold(0.0f32, f32::max);
    eprintln!("land {:.0} sq km ({:.0}% of the sheet), lakes {:.1} sq km, highest {:.0} over the sea, start {:?}", land as f32 * step * step / 1e6, land as f32 * 100.0 / (n * n) as f32, lake as f32 * step * step / 1e6, highest - SEA, l.start());
}

/// Water is let in to ground dug away beside it, at its own level, and to none that is not.
#[test]
fn water_is_let_in_to_what_is_dug_beside_it() {
    let l = crate::land::Land::new(7);
    let from = l.start();
    // The nearest water the land made, and the first dry ground on the way back from it.
    let mut found = None;
    'look: for r in (10..600).step_by(4) {
        for k in 0..32 {
            let a = k as f32 * std::f32::consts::TAU / 32.0;
            let (x, y) = (from[0] + a.cos() * r as f32, from[1] + a.sin() * r as f32);
            if let Some((level, _)) = l.water_by(x, y).filter(|w| w.0 > crate::land::SEA + 0.01) {
                for back in 1..40 {
                    let (bx, by) = (x - a.cos() * back as f32, y - a.sin() * back as f32);
                    if l.water_by(bx, by).is_none() {
                        found = Some(([bx, by], [-a.cos(), -a.sin()], level));
                        break 'look;
                    }
                }
            }
        }
    }
    let (bank, out, level) = found.expect("no water within 600 of the start");
    let edge = CHUNK as f32 * 0.5;
    let col = |p: [f32; 2]| ((p[0] / edge).floor() as i32, (p[1] / edge).floor() as i32);
    let mid = col(bank);
    let mut w = World::of(l.clone());
    for cy in mid.1 - 2..=mid.1 + 2 {
        for cx in mid.0 - 2..=mid.0 + 2 {
            w.load_column(cx, cy);
        }
    }
    // Four units back from the edge, in the dry.
    let pit = [bank[0] + out[0] * 4.0, bank[1] + out[1] * 4.0];
    let wet_in = |w: &World| crate::flood::let_in(&l, w, col(pit).0, col(pit).1).get(&(pit[0].floor() as i32, pit[1].floor() as i32)).copied();
    assert!(crate::flood::any_near(&l, mid.0, mid.1));
    assert_eq!(wet_in(&w), None, "water in ground nobody dug");
    // A pit there, under the water's level but with the bank left standing between: still dry.
    let alone = Edit::dig([pit[0], pit[1], level - 0.5], 1.2);
    w.realise(alone.center, alone.radius);
    w.apply(&alone);
    assert_eq!(wet_in(&w), None, "water came through the bank");
    // The bank cut through: it comes in, at the level it has in the river.
    for step in 0..6 {
        let cut = Edit::dig([bank[0] + out[0] * (step as f32 - 1.0), bank[1] + out[1] * (step as f32 - 1.0), level - 0.5], 1.4);
        w.realise(cut.center, cut.radius);
        w.apply(&cut);
    }
    assert_eq!(wet_in(&w), Some(level), "the pit cut through to the water is dry");
    // And the sheet over that column has squares there it had not.
    let sheet = |w: Option<&World>| crate::flood::sheet(&l, &crate::flood::corners(&l, w, col(pit).0, col(pit).1), col(pit).0, col(pit).1).len();
    assert!(sheet(Some(&w)) > sheet(None));
}
