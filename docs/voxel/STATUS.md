# Voxel world: status

Last updated 2026-12-27. The plan is `PRD.md` beside this file (its "Built so far" table is the
long form of what follows). This repository began as a full copy of `mmo-engine` at `643a01d`;
Hibernia's content has since been removed: the `fantasy` theme and all its asset packs, the world seeds,
the content scripts, its music, title theme and title art. The `plain` theme is the default, the
join screen starts at `localhost`, and packaging needs a server named. `JOURNAL.md`, `ROADMAP.md` and parts of
`CLAUDE.md` and `README.md` still describe that content as history; it lives on in `mmo-engine`.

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
scripts/build_godot.sh release               # builds the extension into godot/bin
godot --path godot --import                  # once, to import the textures
godot --path godot godot/terrain_demo.tscn
cargo test -p terrain --release
godot --headless --path godot --script res://tools/check_terrain.gd
godot --path godot --resolution 2560x1500 --script res://tools/bench_terrain.gd -- --governed 1 --only plain   # frame times
```

## Never yet tried

It was built in a sandbox with no graphics card and no sound device, on Linux. On 2026-12-27 the
extension built on macOS, `check_terrain.gd` passed and the demo ran on an M1 (Metal, Forward+). Frame
times there are below. Not yet judged by eye or ear: SDFGI, volumetric fog, eye adaptation and every
sound. The PRD's engine gate (stay on Godot or move to Unreal) waits on seeing it on real hardware.

## The look (2026-12-27)

- Ground: `mesh.rs` `shares` gives each vertex a mix of the four materials, looked for over about two units, and
  `terrain_pbr.gdshader` lays five scanned sets by it (a stony one goes between turf and sand and on slopes), with
  moss on rock, worn turf, damp by the pond and glints (single grains lit as mirrors).
- Land: `demo.rs` `ridges` (ridged noise) makes the high ground round the outside, open toward the evening sun, and
  the crag's beds.
- Light: near either end of the day the sky and its light are a photograph (`textures/sky/evening.hdr`), turned so
  its sun is where ours is; at other hours they are painted (`terrain_air.gdshaderinc`, which the pond mirrors too).
- Air: mist in low ground (`terrain_mist.gdshader`) and ripples on the pond go by a flow map made at the start
  (`_make_flow`; it does not follow digging). Rays (`terrain_rays`), motes (`terrain_motes`).
- Plants and rocks: `PLANTS` in `terrain_demo.gd`, instanced by chunk on worker threads. The scans' leaf cut-outs come
  as a separate Alpha picture and must be put into the colour one, or leaves are black. Thin leaves with `_pluck`,
  never the mesh simplifier. Rocks turn the body aside (`_rocks_near`, not online) but boulders roll through them.
- Finish (key C turns it off): `_grade`, `terrain_finish.gdshader`. The PRD's default is no vignette.

## Together (2026-12-27)

Several people in one world, which may all dig it. `crates/voxel-net`: the server (`voxel-server`, which runs on a
Mac too), the client that `TerrainWorld.join`/`net_step` wrap, and their messages, in `proto::secure`'s sessions.

```sh
cargo build --release -p voxel-net
target/release/voxel-server                       # this computer only; --listen 0.0.0.0:7870 for the network
godot --path godot res://terrain_demo.tscn -- --join 127.0.0.1 [--server-key HEX]      # once for each player
cargo test -p voxel-net --release                 # through a relay that loses and shuffles packets
scripts/check_together.sh [PICTURES DIR]          # three copies of the game; draws only if given a folder
```

- A client sends only keys and where it looks. The server moves the body, casts the digging ray and numbers each change
  to the ground, slumping too, so everybody makes the same changes in the same order.
- `crates/terrain/src/body.rs` is the only movement code: the server, the client running ahead of it, and the demo
  alone all use it. Changing it, or a message, means raising `VERSION` in `voxel-net/src/lib.rs`.
- Everybody makes the same ground from the seed: `demo.rs` may use only plain arithmetic (no `exp`, `sin`, `atan2`),
  and a test pins its digest (the same on Apple and Intel Macs and Linux on ARM). A client whose ground differs is refused.
- Whoever comes late is sent the samples that differ from the ground as made (`changes.rs`).
- Measured, one packet in ten lost each way and about 190 ms there and back: no corrections in 1,700 updates
  walking; 35 in 4,200 while two dug at once (0.6 units at worst); all grounds the same after 275 changes. With two real
  players a step of the server takes 0.1 to 0.3 ms.

- The world is kept in `data/voxel.world` (`--world FILE`, or `none`): every ten seconds if anything was changed, and
  when the server is stopped (`keep.rs`). A killed server loses at most about the last ten seconds. It holds only what differs from the
  ground as made, so a change to `demo.rs` makes old saves unusable: the server then says so and does not start, and
  leaves the file alone. Players, and ground still slumping when it stopped, are not kept.

Not done: digging shows after the trip to the server and back; plants'
rocks are not in the way online, and boulders are not thrown; everybody is told of everybody (32 at most, `PEOPLE_MOST`:
that is what fits one packet, not a limit of the design; telling each of those near them would lift it); no names, accounts or ownership; nothing to do with the engine's own server yet.

## Frame rate

On an M1, running, with other programs using about a sixth of its graphics: 1280x720 53 to 55 frames a second;
2560x1500 47 to 52, drawn at 50%. That is short of the 60 the PRD asks. At 1280x720 the dearest are grass (about 6 ms),
shadows (4), SDFGI (3), ground (3), plants (2.5 to 3.5) and mist (2). MSAA cost 6.7 ms over this much grass, so edges are
smoothed by FXAA.

Where to look next for speed: `godot/tools/bench_terrain.gd` times the demo (`--only running` is the hard case; other
programs on the machine move the result by several frames a second, so repeat it). Already tried and kept: FXAA for
MSAA, half-size SSAO, a hard-edged sun (2 ms), a finish that never reads the screen back, plainer grass by distance.
Tried and not worth it: lighting grass by the vertex (under 1 ms). Not looked at: the first start, when making the
shaders can stop the game for a minute; `digest`, joining (`changes_from` on the server's own thread, which stalls the
world in proportion to what was dug); and the server with more than three players.

## Known to be wrong

- A fresh dig in turf shows a thin band of rock at its lip: the shader's rule that grass gives way
  to rock on steep ground is right for cliffs and wrong for a hole.
- The textures repeat visibly on far hills, and there is no parallax depth.
- Loose ground forming a roof over a hollow does not fall in.
- Body and boulder physics are GDScript in the demo, so the server could not run them.

## Next, in order

1. Level of detail past the edge of this ground (a 2 km view), and hiding the distant repeat of the textures.
2. Move body and boulder physics into the shared Rust crate.
3. Server: terrain held and edited on the server and sent to clients (PRD, "Terrain over the wire").
4. A deployment of its own, apart from Hibernia's. `docker-compose.coolify.yml` still
   publishes the same ports as Hibernia's and must be changed before this repository deploys anywhere.

## Open questions

- Structures: 2-unit blocks drawn as merged walls, or free-placed kit pieces.
- How far physics goes in the first build.
- Setting, map and characters: parked. The first build is vanilla, about play and physics.
