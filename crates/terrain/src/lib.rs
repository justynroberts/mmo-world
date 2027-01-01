//! Smooth voxel terrain, shared by the server and every client so they cannot drift.
//!
//! The ground is a signed distance field kept in sparse chunks: each sample holds how far it is
//! from the surface (negative inside the ground) and what the ground is made of there. These
//! live here and nowhere else:
//!
//! - storage (`World`, `Chunk`): 32 cubed chunks, only where there is something to say;
//! - edits (`Edit`): dig, fill, paint and smooth, the same result from the same command everywhere;
//! - sampling (`World::distance`, `gradient`, `raycast`, `push_out`): what movement and tools ask;
//! - meshing (`mesh_chunk`): surface nets, a smooth mesh with no visible grid;
//! - bodies (`body::Body`): how somebody walks, climbs and swims there;
//! - changes (`World::changes_from`): what has been done to a world, for somebody who has it as it was made;
//! - slumping (`World::settle`): loose ground that falls to its angle of repose, losing none of itself.
//!
//! Axes follow the engine: x and y lie on the ground and z is up. A caller with another convention
//! (Godot is y up) swaps on its own side. Triangles wind counter-clockwise seen from the air, so
//! `(b - a) x (c - a)` points out of the ground; Godot wants them the other way round.
//!
//! There are no dependencies and no trigonometry in anything that changes the world, so two
//! machines that apply the same edits in the same order hold the same bytes (`World::digest`).

pub mod bag;
pub mod castle;
pub mod body;
pub mod changes;
pub mod chart;
pub mod chunk;
pub mod craft;
pub mod demo;
pub mod edit;
pub mod flood;
pub mod hydro;
pub mod land;
pub mod mesh;
pub mod settle;
pub mod support;
pub mod weather;
pub mod world;

pub use chunk::{dq, q, Chunk, Key, BAND, CHUNK};
pub use edit::{Edit, Kind};
pub use mesh::{mesh_all, mesh_chunk, Mesh};
pub use world::World;

/// A point or a direction: x, y on the ground, z up.
pub type Vec3 = [f32; 3];

#[cfg(test)]
mod tests;
