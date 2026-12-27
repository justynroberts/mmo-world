//! One chunk of the distance field.

/// Samples along each edge of a chunk.
pub const CHUNK: i32 = 32;
/// Samples in a chunk.
pub const VOLUME: usize = (CHUNK * CHUNK * CHUNK) as usize;
/// Distances are kept only this many voxels either side of the surface; further away a sample
/// just says "air" or "ground". It is what lets a chunk far from any surface cost nothing.
pub const BAND: f32 = 4.0;

/// A stored distance that means "air, at least `BAND` voxels from any surface".
pub const AIR: i16 = i16::MAX;
/// A stored distance that means "ground, at least `BAND` voxels from any surface".
pub const SOLID: i16 = -i16::MAX;

/// Which chunk: its position in whole chunks.
pub type Key = (i32, i32, i32);

/// A distance in voxels, as stored: clamped to the band and packed into 16 bits.
#[inline]
pub fn q(voxels: f32) -> i16 {
    (voxels.clamp(-BAND, BAND) / BAND * i16::MAX as f32).round() as i16
}

/// A stored distance, back in voxels.
#[inline]
pub fn dq(stored: i16) -> f32 {
    stored as f32 / i16::MAX as f32 * BAND
}

/// Where a sample sits in a dense chunk's arrays.
#[inline]
pub fn index(x: usize, y: usize, z: usize) -> usize {
    (z * CHUNK as usize + y) * CHUNK as usize + x
}

/// A chunk is either all one thing (open air, or deep ground of one material) or a full grid.
#[derive(Clone, PartialEq, Debug)]
pub enum Chunk {
    Uniform { solid: bool, material: u8 },
    Dense { dist: Box<[i16]>, mat: Box<[u8]> },
}

impl Chunk {
    pub const AIR: Chunk = Chunk::Uniform { solid: false, material: 0 };

    pub fn dense_of(dist: i16, material: u8) -> Chunk {
        Chunk::Dense { dist: vec![dist; VOLUME].into_boxed_slice(), mat: vec![material; VOLUME].into_boxed_slice() }
    }

    #[inline]
    pub fn get(&self, i: usize) -> (i16, u8) {
        match self {
            Chunk::Uniform { solid, material } => (if *solid { SOLID } else { AIR }, *material),
            Chunk::Dense { dist, mat } => (dist[i], mat[i]),
        }
    }

    /// Makes the chunk a full grid, if it was not one, and hands back its arrays.
    pub fn dense_mut(&mut self) -> (&mut [i16], &mut [u8]) {
        if let Chunk::Uniform { solid, material } = *self {
            *self = Chunk::dense_of(if solid { SOLID } else { AIR }, material);
        }
        match self {
            Chunk::Dense { dist, mat } => (dist, mat),
            Chunk::Uniform { .. } => unreachable!(),
        }
    }

    /// A full grid that says nothing a `Uniform` would not goes back to being one.
    pub fn compact(&mut self) {
        if let Chunk::Dense { dist, mat } = self {
            let d0 = dist[0];
            if (d0 == AIR || d0 == SOLID) && dist.iter().all(|&d| d == d0) {
                if d0 == AIR {
                    *self = Chunk::AIR;
                } else if mat.iter().all(|&m| m == mat[0]) {
                    *self = Chunk::Uniform { solid: true, material: mat[0] };
                }
            }
        }
    }

    pub fn is_uniform(&self) -> bool {
        matches!(self, Chunk::Uniform { .. })
    }
}
