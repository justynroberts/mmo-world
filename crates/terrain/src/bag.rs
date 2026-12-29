//! What somebody carries of the ground: how much of each material, in cubic units. Digging puts what came out
//! into it and filling takes what went in out of it, by measuring the ground round a change before and after,
//! so the server and a player alone count the same way.

use crate::chunk::{dq, BAND};
use crate::demo::{MATERIALS, SOIL, WORTH};
use crate::world::World;
use crate::Vec3;

pub type Bag = [f32; MATERIALS];

/// What somebody starts with: a little soil to build with.
pub fn starting() -> Bag {
    let mut b = [0.0; MATERIALS];
    b[SOIL as usize] = 40.0;
    b
}

/// What a bag is worth in coin.
pub fn worth(bag: &Bag) -> u32 {
    bag.iter().zip(WORTH).map(|(have, each)| have.max(0.0) * each as f32).sum::<f32>() as u32
}

impl World {
    /// How much ground of each material there is within reach of a change of `radius` at `center`, in cubic
    /// units: every sample a change there can touch, each counted by how far inside the ground it is.
    pub fn tally(&self, center: Vec3, radius: f32) -> Bag {
        let v = self.voxel;
        let reach = radius / v + BAND + 1.0;
        let c = [center[0] / v, center[1] / v, center[2] / v];
        let lo: [i32; 3] = std::array::from_fn(|i| (c[i] - reach).floor() as i32);
        let hi: [i32; 3] = std::array::from_fn(|i| (c[i] + reach).ceil() as i32);
        let mut out = [0.0f32; MATERIALS];
        for z in lo[2]..=hi[2] {
            for y in lo[1]..=hi[1] {
                for x in lo[0]..=hi[0] {
                    let (d, m) = self.sample(x, y, z);
                    if d < 0 && (m as usize) < MATERIALS {
                        out[m as usize] += (0.5 - dq(d)).clamp(0.0, 1.0);
                    }
                }
            }
        }
        out.map(|n| n * v * v * v)
    }
}

/// How long a blow of the pick takes on each material, in seconds: earth comes away easily, rock is work, and
/// the metals and the stones set in it are harder than the rock they lie in.
pub const BLOW: [f32; MATERIALS] = [0.28, 0.30, 0.55, 0.24, 0.80, 1.50, 2.40, 3.20, 5.00, 0.50, 0.70, 0.45, 0.30];

/// How long one blow takes on ground with this in it: as long as the hardest thing that is a fair part of it.
pub fn effort(tally: &Bag) -> f32 {
    let all: f32 = tally.iter().sum();
    let hard = (0..MATERIALS).filter(|&k| tally[k] > all * 0.06).map(|k| BLOW[k]).fold(0.0, f32::max);
    if all > 0.0 { hard } else { BLOW[0] }
}

/// Puts into a bag what a change took out of the ground and takes out of it what the change put in, given the
/// tallies before and after. Nothing goes below none: ground that slumped in from outside is not owed.
pub fn carry(bag: &mut Bag, before: &Bag, after: &Bag) {
    for k in 0..MATERIALS {
        bag[k] = (bag[k] + before[k] - after[k]).clamp(0.0, 60000.0);
    }
}
