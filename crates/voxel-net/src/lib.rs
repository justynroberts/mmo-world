//! Several people in one voxel world.
//!
//! A client says only which keys are down and where it looks (`msg::Input`), numbered. The server alone moves bodies
//! and changes the ground: it steps each body by its player's inputs, casts the digging ray itself, and numbers
//! every change to the ground (`msg::Op`, slumping included) so that everybody makes the same changes in the same
//! order. A client steps its own body at once with the same code (`terrain::body`), and when the server's word on
//! an earlier step comes back, starts from that and steps again through what it has done since.
//!
//! Nobody is told of everything. What is done to the ground reaches those near it (`server::NEAR` columns of
//! chunks) as it happens, and somebody who comes near ground that was changed while they were away is sent it as
//! it now stands. So a world can be a country far too big for anybody to hold, with as many people changing it
//! as there are places for them to be.
//!
//! Everything travels in `proto::secure`'s encrypted sessions, over UDP. What must arrive (inputs, and what was
//! done to the ground) is sent again until it is known to have.

pub mod client;
pub mod keep;
pub mod msg;
pub mod server;

use terrain::demo;
use terrain::World;

/// Changes whenever the messages or the rules of moving do: both sides must have the same.
const VERSION: u64 = 8;

/// Steps a second, for bodies and the ground.
pub const HZ: u32 = 60;
pub const DT: f32 = 1.0 / HZ as f32;

/// The land everybody has: `terrain::demo`'s square, as `godot/scripts/terrain_demo.gd` fills it, or a whole
/// country (`terrain::land`), of which nobody holds more than is near them.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Land {
    pub voxel: f32,
    pub across: i32,
    pub up: i32,
    pub seed: u32,
    pub country: bool,
}

impl Default for Land {
    fn default() -> Land {
        Land { voxel: 0.5, across: 16, up: 4, seed: 7, country: false }
    }
}

impl Land {
    pub fn country(seed: u32) -> Land {
        Land { voxel: 0.5, across: 1024, up: 28, seed, country: true }
    }
    pub fn make(&self) -> World {
        if self.country {
            return World::of(terrain::land::Land::new(self.seed));
        }
        let mut w = World::new(self.voxel);
        demo::fill(&mut w, self.across, self.up, self.seed);
        w
    }
    pub fn layout(&self) -> demo::Layout {
        demo::layout(self.voxel, self.across, self.up, self.seed)
    }
}

/// What ground a world was made as, whatever has been done to it since: a square's every sample, or a country's
/// seed and size, and which way of making countries it was made by.
pub fn ground_id(untouched: &World) -> u64 {
    match untouched.land() {
        Some(l) => [l.seed as u64, l.size.to_bits() as u64, l.voxel.to_bits() as u64, terrain::land::MADE as u64].iter().fold(0x636f_756e_7472_7921, |h, v| (h ^ v).wrapping_mul(0x0000_0100_0000_01b3)),
        None => untouched.digest(),
    }
}

/// What a client must match to be let in: the same version of this, and the same ground before any change.
pub fn content_hash(untouched: &World) -> u64 {
    ground_id(untouched) ^ VERSION.wrapping_mul(0x9e37_79b9_7f4a_7c15)
}
