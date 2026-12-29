//! Surface nets: a smooth mesh of the surface, one vertex in every cell the surface passes through.

use crate::chunk::{dq, Key, CHUNK};
use crate::world::World;
use crate::Vec3;

/// A chunk's surface. Triangles wind counter-clockwise seen from the air.
#[derive(Clone, Default, Debug)]
pub struct Mesh {
    pub positions: Vec<Vec3>,
    /// Unit vectors pointing out of the ground.
    pub normals: Vec<Vec3>,
    /// What the ground is made of at each vertex.
    pub materials: Vec<u8>,
    /// How much of materials 0 to 3 the surface round each vertex is, adding to 1, so that one gives way to
    /// the next over a couple of units and not from one vertex to its neighbour.
    pub shares: Vec<[f32; 4]>,
    /// How much of each ore (materials 4 to 8) it is, within the rock's share: 0 where there is none.
    pub ores: Vec<[f32; 5]>,
    /// How much of it is built: cut stone, then timber (materials 10 and 11), within the rock's share.
    pub built: Vec<[f32; 2]>,
    /// How roofed over each vertex is, 0 under open sky to 1 in a cave or under an overhang: what grows and
    /// lies there, and how much of the sky's light reaches it, differ.
    pub cover: Vec<f32>,
    pub indices: Vec<u32>,
}

impl Mesh {
    pub fn is_empty(&self) -> bool {
        self.indices.is_empty()
    }
    pub fn triangles(&self) -> usize {
        self.indices.len() / 3
    }
}

// Samples -1..=CHUNK along each axis: a chunk's own, one layer below and one above.
const S: usize = CHUNK as usize + 2;
// Cells -1..CHUNK: each spans a sample and the next.
const C: usize = CHUNK as usize + 1;
const NONE: u32 = u32::MAX;

/// Which of the four shares a material counts in: what is not one of them is drawn as rock (2).
fn slot(material: u8) -> usize {
    if material > 3 { 2 } else { material as usize }
}

/// Where `shares` looks round a vertex, in voxels along the surface, and how much each look counts.
const LOOKS: [(f32, f32, f32); 12] = [
    (1.4, 0.0, 1.0), (0.0, 1.4, 1.0), (-1.4, 0.0, 1.0), (0.0, -1.4, 1.0),
    (2.9, 0.0, 0.6), (2.05, 2.05, 0.6), (0.0, 2.9, 0.6), (-2.05, 2.05, 0.6),
    (-2.9, 0.0, 0.6), (-2.05, -2.05, 0.6), (0.0, -2.9, 0.6), (2.05, -2.05, 0.6),
];

/// What the surface is made of round a point on it (`at`, in voxels). Reads the world by absolute place, so
/// two chunks that share a vertex agree on it.
fn shares(world: &World, at: Vec3, n: Vec3, material: u8) -> ([f32; 4], [f32; 5], [f32; 2]) {
    let mut out = [0.0f32; 4];
    let mut ores = [0.0f32; 5];
    let mut built = [0.0f32; 2];
    out[slot(material)] = 1.0;
    if (4..9).contains(&material) {
        ores[material as usize - 4] = 1.0;
    }
    if crate::demo::built(material) {
        // What is built does not run into the ground beside it: a wall ends where it ends.
        built[(material - crate::demo::BRICK) as usize] = 1.0;
        return (out, ores, built);
    }
    let mut sum = 1.0;
    // Two ways along the surface.
    let up = if n[2].abs() > 0.7 { [1.0, 0.0, 0.0] } else { [0.0, 0.0, 1.0] };
    let a = [up[1] * n[2] - up[2] * n[1], up[2] * n[0] - up[0] * n[2], up[0] * n[1] - up[1] * n[0]];
    let len = (a[0] * a[0] + a[1] * a[1] + a[2] * a[2]).sqrt().max(1e-6);
    let a = [a[0] / len, a[1] / len, a[2] / len];
    let b = [n[1] * a[2] - n[2] * a[1], n[2] * a[0] - n[0] * a[2], n[0] * a[1] - n[1] * a[0]];
    for (u, v, weight) in LOOKS {
        // Just under the surface, or a little deeper where it bends away.
        for depth in [0.5f32, 1.4] {
            let p: [i32; 3] = std::array::from_fn(|i| (at[i] + a[i] * u + b[i] * v - n[i] * depth).round() as i32);
            let (dist, mat) = world.sample(p[0], p[1], p[2]);
            if dist < 0 {
                // Deep ground is not what is seen: only what lies near its own surface counts.
                if dq(dist) > -2.0 {
                    out[slot(mat)] += weight;
                    if (4..9).contains(&mat) {
                        ores[mat as usize - 4] += weight;
                    }
                    sum += weight;
                }
                break;
            }
        }
    }
    (out.map(|x| x / sum), ores.map(|x| x / sum), built)
}

/// How high over a vertex `cover` looks for a roof, in voxels, and how far to each side.
const ROOF_AT: [i32; 8] = [3, 7, 12, 18, 25, 33, 42, 52];
const ROOF_BESIDE: [(i32, i32); 5] = [(0, 0), (4, 0), (-4, 0), (0, 4), (0, -4)];

/// How roofed over a point on the surface is (`at`, in voxels): the share of five places round it with ground
/// somewhere above. Looked for from a little off the surface, so a steep wall is not its own roof. Reads the
/// world by absolute place, as `shares` does.
fn cover(world: &World, at: Vec3, n: Vec3) -> f32 {
    let from: [i32; 3] = std::array::from_fn(|i| (at[i] + n[i] * 2.0).round() as i32);
    let mut under = 0;
    for (dx, dy) in ROOF_BESIDE {
        if ROOF_AT.iter().any(|up| world.sample(from[0] + dx, from[1] + dy, from[2] + up).0 < 0) {
            under += 1;
        }
    }
    under as f32 / ROOF_BESIDE.len() as f32
}

/// The surface inside one chunk. Neighbouring chunks' meshes meet it exactly: both read the same
/// samples along the shared face, and each edge of the grid belongs to one chunk only.
pub fn mesh_chunk(world: &World, key: Key) -> Mesh {
    let base = [key.0 * CHUNK, key.1 * CHUNK, key.2 * CHUNK];
    let mut d = vec![0.0f32; S * S * S];
    let mut m = vec![0u8; S * S * S];
    let (mut any_in, mut any_out) = (false, false);
    for z in 0..S {
        for y in 0..S {
            for x in 0..S {
                let (dist, mat) = world.sample(base[0] + x as i32 - 1, base[1] + y as i32 - 1, base[2] + z as i32 - 1);
                let i = (z * S + y) * S + x;
                d[i] = dq(dist);
                m[i] = mat;
                if dist < 0 {
                    any_in = true
                } else {
                    any_out = true
                }
            }
        }
    }
    let mut mesh = Mesh::default();
    if !(any_in && any_out) {
        return mesh;
    }
    let at = |x: usize, y: usize, z: usize| (z * S + y) * S + x;

    // A vertex in every cell whose corners are not all on one side.
    let mut cell = vec![NONE; C * C * C];
    for cz in 0..C {
        for cy in 0..C {
            for cx in 0..C {
                let mut corner = [0.0f32; 8];
                let mut mask = 0u8;
                for (k, c) in corner.iter_mut().enumerate() {
                    *c = d[at(cx + (k & 1), cy + ((k >> 1) & 1), cz + ((k >> 2) & 1))];
                    if *c < 0.0 {
                        mask |= 1 << k;
                    }
                }
                if mask == 0 || mask == 0xff {
                    continue;
                }
                // Where the surface crosses each of the cell's twelve edges; the vertex is their middle.
                let (mut sum, mut n) = ([0.0f32; 3], 0.0f32);
                for a in 0..8usize {
                    for axis in 0..3 {
                        let b = a | (1 << axis);
                        if a == b || (corner[a] < 0.0) == (corner[b] < 0.0) {
                            continue;
                        }
                        let t = corner[a] / (corner[a] - corner[b]);
                        let mut p = [(a & 1) as f32, ((a >> 1) & 1) as f32, ((a >> 2) & 1) as f32];
                        p[axis] += t;
                        sum = [sum[0] + p[0], sum[1] + p[1], sum[2] + p[2]];
                        n += 1.0;
                    }
                }
                let local = [sum[0] / n, sum[1] / n, sum[2] / n];
                // Out of the ground is the way the distance grows across the cell.
                let g = [
                    (corner[1] + corner[3] + corner[5] + corner[7]) - (corner[0] + corner[2] + corner[4] + corner[6]),
                    (corner[2] + corner[3] + corner[6] + corner[7]) - (corner[0] + corner[1] + corner[4] + corner[5]),
                    (corner[4] + corner[5] + corner[6] + corner[7]) - (corner[0] + corner[1] + corner[2] + corner[3]),
                ];
                let len = (g[0] * g[0] + g[1] * g[1] + g[2] * g[2]).sqrt();
                let normal = if len < 1e-6 { [0.0, 0.0, 1.0] } else { [g[0] / len, g[1] / len, g[2] / len] };
                // The material of the corner deepest in the ground.
                let mut deepest = 0;
                for k in 1..8 {
                    if corner[k] < corner[deepest] {
                        deepest = k;
                    }
                }
                let material = m[at(cx + (deepest & 1), cy + ((deepest >> 1) & 1), cz + ((deepest >> 2) & 1))];
                cell[(cz * C + cy) * C + cx] = mesh.positions.len() as u32;
                mesh.positions.push([
                    (base[0] as f32 + cx as f32 - 1.0 + local[0]) * world.voxel,
                    (base[1] as f32 + cy as f32 - 1.0 + local[1]) * world.voxel,
                    (base[2] as f32 + cz as f32 - 1.0 + local[2]) * world.voxel,
                ]);
                mesh.normals.push(normal);
                mesh.materials.push(material);
            }
        }
    }

    // A quad across every grid edge the surface crosses, joining the four cells round that edge.
    // Only edges that start at one of this chunk's own samples: the next chunk has the rest.
    let n = CHUNK as usize;
    for z in 1..=n {
        for y in 1..=n {
            for x in 1..=n {
                let here = d[at(x, y, z)];
                for axis in 0..3 {
                    let mut far = [x, y, z];
                    far[axis] += 1;
                    let there = d[at(far[0], far[1], far[2])];
                    if (here < 0.0) == (there < 0.0) {
                        continue;
                    }
                    // The two other axes, in turn, so that going round them is going round `axis`.
                    let (b, c) = ((axis + 1) % 3, (axis + 2) % 3);
                    let cell_at = |ob: usize, oc: usize| -> u32 {
                        // The cell a sample starts is one along from it in the cell grid (cells start at -1).
                        let mut p = [x, y, z];
                        p[b] -= ob;
                        p[c] -= oc;
                        cell[(p[2] * C + p[1]) * C + p[0]]
                    };
                    let v = [cell_at(1, 1), cell_at(0, 1), cell_at(0, 0), cell_at(1, 0)];
                    debug_assert!(v.iter().all(|&i| i != NONE));
                    // Counter-clockwise seen from where the air is.
                    let quad = if here < 0.0 { [v[0], v[1], v[2], v[3]] } else { [v[0], v[3], v[2], v[1]] };
                    mesh.indices.extend_from_slice(&[quad[0], quad[1], quad[2], quad[0], quad[2], quad[3]]);
                }
            }
        }
    }
    // Vertices no quad of this chunk uses belong to a neighbour's quads; drop them here.
    let mut used = vec![NONE; mesh.positions.len()];
    let mut out = Mesh::default();
    for i in mesh.indices.iter() {
        let i = *i as usize;
        if used[i] == NONE {
            used[i] = out.positions.len() as u32;
            out.positions.push(mesh.positions[i]);
            out.normals.push(mesh.normals[i]);
            out.materials.push(mesh.materials[i]);
            let at = mesh.positions[i].map(|x| x / world.voxel);
            let (ground, ores, built) = shares(world, at, mesh.normals[i], mesh.materials[i]);
            out.shares.push(ground);
            out.ores.push(ores);
            out.built.push(built);
            out.cover.push(cover(world, at, mesh.normals[i]));
        }
        out.indices.push(used[i]);
    }
    out
}

/// Every chunk's mesh as one, for tools and tests. Vertices along shared faces appear once per chunk.
pub fn mesh_all(world: &World) -> Mesh {
    let mut all = Mesh::default();
    let mut keys = std::collections::BTreeSet::new();
    // A chunk nobody holds can still carry quads for a held neighbour's samples, one chunk below.
    for (x, y, z) in world.keys() {
        for dz in -1..=0 {
            for dy in -1..=0 {
                for dx in -1..=0 {
                    keys.insert((x + dx, y + dy, z + dz));
                }
            }
        }
    }
    for key in keys {
        let m = mesh_chunk(world, key);
        let base = all.positions.len() as u32;
        all.positions.extend(m.positions);
        all.normals.extend(m.normals);
        all.materials.extend(m.materials);
        all.shares.extend(m.shares);
        all.ores.extend(m.ores);
        all.built.extend(m.built);
        all.cover.extend(m.cover);
        all.indices.extend(m.indices.iter().map(|i| i + base));
    }
    all
}
