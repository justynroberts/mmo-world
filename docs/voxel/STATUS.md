# Voxel world: status

Last updated 2026-12-27. The plan is `PRD.md` beside this file (its "Built so far" table is the
long form of what follows). This repository began as a full copy of `mmo-engine` at `643a01d`;
everything of Hibernia's is still here and nothing has been pruned or renamed yet.

## What exists

An offline, playable slice. No server code has changed.

- `crates/terrain`: smooth voxel ground. A signed distance field in sparse 32-voxel chunks,
  deterministic edits (dig, fill, paint, smooth, flatten), slumping of loose ground, surface nets
  meshing, sampling, raycast and push-out. No dependencies. 25 tests.
- `crates/godot-ext/src/terrain_world.rs`: `TerrainWorld`, the crate as a Godot class in the
  existing `mmo_godot` extension.
- `godot/terrain_demo.tscn` with `godot/scripts/terrain_demo.gd`: walk, run, jump, crouch, climb
  ledges, swim, dig and build, throw boulders, day and night, sound by enclosure. F1 lists the keys.
- `godot/scripts/terrain_pbr.gdshader` with `godot/textures/terrain/`: ground from four CC0
  ambientCG sets. `terrain_demo.gdshader` is the plain-colour fallback.
- `godot/tools/check_terrain.gd`: a 51-point headless check of the demo.

## Run it

```sh
scripts/build_godot.sh                       # builds the extension into godot/bin
godot --path godot --import                  # once, to import the textures
godot --path godot godot/terrain_demo.tscn
cargo test -p terrain --release
godot --headless --path godot --script res://tools/check_terrain.gd
```

## Never yet tried

It was built in a sandbox with no graphics card and no sound device, on Linux. Untried: the macOS
build of the extension with this code, frame rate, SDFGI, volumetric fog, eye adaptation and every
sound. The PRD's engine gate (stay on Godot or move to Unreal) waits on seeing it on real hardware.

## Known to be wrong

- A fresh dig in turf shows a thin band of rock at its lip: the shader's rule that grass gives way
  to rock on steep ground is right for cliffs and wrong for a hole.
- The textured ground under the grass is paler than the blades (`grass_tint`).
- The textures repeat visibly on far hills, and there is no parallax depth.
- Loose ground forming a roof over a hollow does not fall in.
- Body and boulder physics are GDScript in the demo, so the server could not run them.

## Next, in order

1. Level of detail for far ground, which also hides the distant repeat.
2. Move body and boulder physics into the shared Rust crate.
3. Server: terrain held and edited on the server and sent to clients (PRD, "Terrain over the wire").
4. A deployment of its own, apart from Hibernia's. `deploy/` and `docker-compose.coolify.yml` are
   still Hibernia's and must be changed before this repository deploys anywhere.

## Open questions

- Structures: 2-unit blocks drawn as merged walls, or free-placed kit pieces.
- How far physics goes in the first build.
- Setting, map and characters: parked. The first build is vanilla, about play and physics.
