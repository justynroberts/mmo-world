//! Several people in one voxel world.
//!
//! A client says only which keys are down and where it looks (`msg::Input`), numbered. The server alone moves bodies
//! and changes the ground: it steps each body by its player's inputs, casts the digging ray itself, and numbers
//! every change to the ground (`msg::Op`, slumping included) so that everybody makes the same changes in the same
//! order. A client steps its own body at once with the same code (`terrain::body`), and when the server's word on
//! an earlier step comes back, starts from that and steps again through what it has done since.
//!
//! Everything travels in `proto::secure`'s encrypted sessions, over UDP. What must arrive (inputs, changes to the
//! ground, the ground's state on joining) is sent again until it is known to have.

pub mod client;
pub mod keep;
pub mod msg;
pub mod server;

use terrain::demo;
use terrain::World;

/// Changes whenever the messages or the rules of moving do: both sides must have the same.
const VERSION: u64 = 1;

/// Steps a second, for bodies and the ground.
pub const HZ: u32 = 60;
pub const DT: f32 = 1.0 / HZ as f32;

/// The land everybody has: `terrain::demo`'s, as `godot/scripts/terrain_demo.gd` fills it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Land {
    pub voxel: f32,
    pub across: i32,
    pub up: i32,
    pub seed: u32,
}

impl Default for Land {
    fn default() -> Land {
        Land { voxel: 0.5, across: 16, up: 4, seed: 7 }
    }
}

impl Land {
    pub fn make(&self) -> World {
        let mut w = World::new(self.voxel);
        demo::fill(&mut w, self.across, self.up, self.seed);
        w
    }
    pub fn layout(&self) -> demo::Layout {
        demo::layout(self.voxel, self.across, self.up, self.seed)
    }
}

/// What a client must match to be let in: the same version of this, and the same ground before any change.
pub fn content_hash(untouched: &World) -> u64 {
    untouched.digest() ^ VERSION.wrapping_mul(0x9e37_79b9_7f4a_7c15)
}
