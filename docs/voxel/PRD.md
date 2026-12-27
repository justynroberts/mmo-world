# Realistic voxel world: PRD

Dec 27, 2026 · @Justyn

## Summary

This is a sandbox world built in Godot 4 that looks like a real place, not a grid of cubes. Terrain is smooth, editable voxels in the style of EverQuest Next. Buildings are modular brick, concrete and timber meshes placed on top. Dynamic global illumination, volumetric fog and PBR materials carry the realism.

Realism is the product. A screenshot must not be identifiable as a voxel game, and nothing in it should read as a Minecraft clone. Where a requirement trades realism against scope or convenience, realism wins and scope shrinks.

The existing engine (`justynroberts/mmo-engine`) keeps its server, protocol, accounts, content and tools. Its 2D world model is rebuilt in 3D so that caves, overhangs and digging are authoritative on the server, and a new `realistic` theme draws the result. See Fit with mmo-engine.

The first build is vanilla: no setting, story or quests. It is judged on how it plays and how the world behaves physically. The world itself comes later.

Three decisions shape everything else:

1. **Smooth voxels for terrain, meshes for buildings.** Godot’s voxel mesher rounds every edge, which suits hills and caves but not walls. Crisp architecture comes from a modular kit.
2. **A bounded zone, not an infinite world.** One zone of about 4 km by 4 km. This keeps the terrain bakeable and maps directly onto a zoned server.
3. **Every change to the world is a command.** The client never edits voxels directly. It submits a command and renders the result. That one rule is what makes multiplayer a later swap and not a rewrite.

## Goals, non-goals and success criteria

### Goals

- **G1 Realism first.** Terrain, materials and light hold up next to a reference photograph of the same kind of scene.
- **G2 Not a clone.** No cubes, no grid-aligned world, no pixel textures, no block inventory. The voxel grid is never visible to the player.
- **G3 Editable at runtime.** The player can dig, raise, smooth and paint terrain, and place and remove structures.
- **G4 Runs on Mac and Windows.** Apple Silicon and a mid-range Windows GPU, from one codebase.
- **G5 Server ready.** The simulation is separated from presentation so `mmo-engine` can take over as the authority.

### What makes it not a clone

| Clone tell | What this project does instead |
| --- | --- |
| Visible cubes and right angles in the ground | Smooth signed distance field terrain with a continuous surface |
| Noise-blob hills and floating islands | Terrain shaped by erosion and geology rules, with believable drainage and cliffs |
| One flat texture per block | Blended PBR materials driven by slope, height, moisture and wear |
| Flat, even lighting | Physical sun and sky, bounce light, fog and exposure that changes with time of day |
| Everything at a toy scale | Real-world scale: 1 unit is 1 metre, a door is 2 metres, a tree is 15 |
| Pristine surfaces | Weathering: stains, moss, cracks, puddles, dirt where walls meet ground |

### Non-goals for version 1

- Multiplayer. The architecture allows it; the build does not include it.
- Hibernia’s content. Its map, quests, characters, towns and Irish setting are not reused.
- A fully destructible world. Terrain is editable; structures are placed and removed as whole pieces.
- An infinite or procedurally endless world.
- Mobile, console or browser builds.
- Any blocky mode.

### Success criteria

| Measure | Target |
| --- | --- |
| Blind screenshot test | 8 of 10 people shown 5 screenshots do not identify it as a voxel game |
| Reference match | 3 hero scenes (meadow, cliff, brick building in fog) each paired with a reference photo and signed off by you |
| Frame rate | Holds the chosen frame rate on the sliding scale without dropping below the realism floor |
| Edit latency | Under 100 ms from input to updated mesh on screen |
| LOD quality | No visible cracks or popping while walking at 6 m/s |
| Server readiness | Local simulation swapped for a network stub with zero changes to rendering code |

## Player experience and design pillars

The player walks through a landscape that looks filmed, reshapes the ground with a few tools, and builds structures that look like they were always there.

### Core loop

1. Explore the zone on foot in first person.
2. Shape terrain: dig, raise, smooth, flatten, paint material.
3. Place structures from the modular kit: walls, floors, stairs, roofs.
4. Watch it under changing light and weather, then refine.

### Pillars

- **It looks like a place.** Every system is judged on a screenshot first. A feature that works but looks synthetic is not done.
- **Nature is not uniform.** No surface repeats visibly, no slope is perfectly even, no edge is perfectly clean.
- **Editing feels like sculpting.** Tools behave like brushes on clay, with falloff and strength, never like placing units on a grid.
- **The world is data.** Zones, materials, kit pieces and generation rules live in data files, not code.
- **The server owns the truth.** The client asks, the simulation decides, the client renders the answer.

### Camera and controls

- First person, eye height 1.7 m, walk 1.5 m/s, run 6 m/s. A realistic eye height and speed do a lot of work for scale.
- Third person in build mode, using the existing client’s orbit camera, with a free-fly option for large structures. One key switches view at any time.
- Photo mode with depth of field and time-of-day scrub, since screenshots are the acceptance test.

## Tech stack and platforms

Godot 4.6 with a shared Rust terrain crate is the starting stack, Voxel Tools is the fallback mesher, with a hard gate after the first spike. If Godot cannot reach the realism bar, the project moves to Unreal 5 with Voxel Plugin 2 and keeps everything else in this document.

| Layer | Choice | Notes |
| --- | --- | --- |
| Engine | Godot 4.6, matching the existing client | Forward+ renderer only. Mobile and Compatibility renderers lack the GI this needs |
| Voxel terrain | [Voxel Tools](https://voxel-tools.readthedocs.io/en/latest/) by Zylann | C++ module compiled into the engine. Fallback only. It means custom export templates for Mac and Windows, and the server would still need its own terrain code |
| Simulation core | The existing proto crate, reached through the mmo\_godot extension | Already shares the movement step and wire format with the server. See Fit with mmo-engine |
| Glue, UI, tools | GDScript | Fast iteration, no compile step |
| Shaders | Godot shading language | Terrain triplanar shader, grass, kit materials |
| Source textures | [ambientCG](https://ambientcg.com) and [Poly Haven](https://polyhaven.com), CC0 | Photoscanned PBR sets, 2K minimum |
| Meshes | Blender | Modular kit, rocks, trees |
| Source control | Git with Git LFS for binary assets |  |

### Platforms

- macOS on Apple Silicon, rendering on Metal.
- Windows 10 and 11, Vulkan or Direct3D 12.
- Linux is not a target but should work without effort.

### The engine gate

The first milestone ends with a go or no-go on Godot. The honest position is that Godot’s dynamic lighting is a tier below Unreal’s Lumen, and lighting is most of realism.

Godot stays if the spike passes all three:

- A hero scene passes the reference match with you.
- Bounce light settles within 2 seconds of a terrain edit, with no lasting leaks.
- It holds 60 fps on your Mac at the Medium tier.

If it fails, the fallback is Unreal 5 with Voxel Plugin 2 on Windows. The command model, data formats, zone design and server contract in this document do not depend on the engine. Only the rendering and terrain sections change.

## Terrain

Terrain is a signed distance field stored in voxels and meshed into a smooth surface, so the player sees landscape and never the grid. This is the approach Voxel Farm used for [EverQuest Next](https://procworld.blogspot.com/2013/08).

### Requirements

| ID | Requirement | Detail |
| --- | --- | --- |
| T1 | Signed distance field storage | 16-bit SDF channel. Voxel size 0.5 m at full detail, since 1 m reads as lumpy up close |
| T2 | Smooth meshing with level of detail | Meshed by the shared Rust terrain crate on client worker threads. Surface nets first, dual contouring second for sharp edges. Chunked LOD with hidden seams, 2 km view distance |
| T3 | Bounded zone | 4 km by 4 km, 512 m vertical range. Hard borders hidden by sea, cliffs or mountains |
| T4 | Geologically plausible shape | Base heightfield run through hydraulic and thermal erosion offline, then converted to SDF. Caves and overhangs added as SDF operations |
| T5 | Deterministic and baked | A zone is generated once and saved as a base voxel database. Same file on client and server |
| T6 | Per-voxel materials | Up to 16 terrain materials, blended up to 4 per vertex |
| T7 | Runtime edits | Sphere, box, smooth, flatten and paint brushes with falloff. Only modified blocks are stored |
| T8 | Collision | Collision meshes generated for the highest detail level near players only |
| T9 | Ground cover | Grass, rocks, shrubs and debris spawned on surfaces by the Voxel Tools instancer, cleared automatically when ground is dug away |
| T10 | Far detail | Detail normal maps baked for distant LOD levels so far hills keep their surface detail |
| T11 | Water | Version 1 has a sea plane and still ponds with reflections and depth fog. No flowing water simulation |

### Why erosion matters

Plain layered noise is the single biggest tell of a procedural clone. Real terrain is carved by water, so it has ridgelines, drainage valleys, talus slopes under cliffs and flat sediment at the bottom. Running erosion offline costs minutes once per zone and nothing at runtime.

The erosion pass also outputs flow, slope and deposition maps. Those drive material placement: rock on steep faces, scree below them, mud in channels, lush grass on flat wet ground.

### Known limits

- **No sharp edges.** Surface nets round every corner. Dual contouring, the second mesher, keeps them sharp. Cliffs get their crisp detail from materials, displacement and placed rock meshes.
- **Thin features vanish.** Anything thinner than about two voxels cannot be held in the field. Trees, fences and poles are meshes.
- **Material painting is coarse.** Voxel Tools lists smooth terrain texturing as an area still being worked on. Material boundaries are softened in the shader with height blending and noise.

## Building and editing

There are two separate systems: terrain brushes that edit the voxel field, and a modular kit of meshes for structures. They are kept apart on purpose, in the client and later on the server.

### Terrain tools

| Tool | Behaviour |
| --- | --- |
| Dig | Subtracts a sphere or box. Exposed faces take the subsurface material: soil, then rock. Where the cut meets existing ground the join is rounded over 0.75 of a voxel, because a hard join leaves slivers thinner than a voxel that mesh as spikes. A dig repeated on one spot widens by that much at most |
| Raise | Adds material with falloff |
| Smooth | Relaxes the field under the brush to remove lumps |
| Flatten | Pulls terrain level with the player’s own feet, strongest at the middle of the brush, so holding it while walking lays a path. Ground raised where there was air takes the selected material |
| Paint | Changes surface material without changing shape |
| Path | Flatten and paint along a drawn line, with worn edges |

Every tool has radius and strength, a visible brush preview on the surface, and undo.

### Structures

Structures are built from a modular kit, not from voxels. This is what gives crisp brick corners and flat concrete slabs.

- **Free placement with smart snapping.** Pieces snap to each other’s sockets at any rotation. There is no world grid, so buildings sit at natural angles to each other.
- **Kit version 1:** wall, wall with window, wall with door, floor slab, foundation, pillar, beam, stair, roof pitch, roof ridge, parapet.
- **Material sets:** red brick, weathered brick, cast concrete, weathered concrete, timber, slate.
- **Authored imperfection.** Bevelled edges on every piece, 3 mesh variants per piece chosen by position hash, slight vertex colour variation. Perfectly sharp, identical modules look synthetic.
- **Ground contact.** Placing a foundation flattens the terrain under its footprint and paints a dirt skirt. Contact decals add grime where walls meet ground.
- **Weathering by rule.** Moss on north faces and near water, streaks under ledges, wear on stair treads. Driven by shader inputs, not hand placed.

### Edits are commands

No tool changes the world directly. Each action builds a command, sends it to the simulation and waits for the result.

```
TerrainEdit { op, shape, position, radius, strength, material, tick }
PlacePiece  { piece_id, variant, transform, material_set, owner, tick }
RemovePiece { object_id, tick }
```

In version 1 the simulation runs in the same process and answers within a frame. The client shows a predicted result immediately and corrects it if the simulation disagrees.

### Out of scope for version 1

- Structural physics and collapse.
- Breaking a wall into rubble. Pieces are removed whole.
- Player-authored kit pieces.

## Materials and rendering

Every surface uses photoscanned PBR textures, and no texture is allowed to repeat visibly at any distance. Tiling is the fastest way to lose the realism test.

### Material standard

- Each material has albedo, normal, height, and a packed occlusion, roughness and metallic map.
- 2K source resolution, stored in texture arrays so the terrain shader samples by index.
- Real-world texel density: 1 texture covers 2 m to 4 m, consistent across all materials.
- Albedo values checked against measured ranges. No pure black, no pure white, no baked-in shadows.

### Terrain material set, version 1

Meadow grass, dry grass, forest floor, bare soil, mud, sand, gravel, scree, granite, sedimentary cliff, moss, snow.

### Terrain shader requirements

| ID | Requirement | Purpose |
| --- | --- | --- |
| R1 | Triplanar projection | No stretching on cliffs and overhangs |
| R2 | Height-based blending | Gravel settles into the gaps in rock, not a soft cross-fade |
| R3 | Anti-tiling | Stochastic sampling or three-scale blending so no repeat is visible from 2 m to 2 km |
| R4 | Macro variation | Low-frequency colour and roughness variation across the zone |
| R5 | Rule-driven placement | Slope, altitude, flow and deposition maps choose materials, with painted overrides |
| R6 | Wetness | A global and local wetness value darkens albedo and lowers roughness. Puddles form in flat low spots |
| R7 | Distance behaviour | Near detail fades to macro texture and baked detail normals. No shimmering |

### Structure materials

- Parallax occlusion mapping on brick and stone so mortar lines have real depth.
- Decals for cracks, stains, moss and leaks.
- Trim sheets for edges and corners so bevels catch the light.

### Vegetation

- Grass is instanced blade geometry, not a texture on the ground. Wind animation, backlit translucency, density fading with distance.
- Trees and shrubs are meshes with LODs and impostors at distance. Leaves use subsurface scattering.
- Clutter matters as much as grass: stones, twigs, leaf litter, fallen branches, placed by the same rules as materials.

### Quality bar

A close-up of the ground at walking height must hold up. If you can look down at your feet and it reads as real ground, most of the realism problem is solved.

## Lighting, atmosphere and post-processing

Lighting is fully dynamic because the world can change, and it is the area with the most risk in Godot. Everything is set up in physical units so the sun, sky and exposure behave like a camera outdoors.

### Lighting requirements

| ID | Requirement | Detail |
| --- | --- | --- |
| L1 | Physical sun and sky | Directional sun with physical sky material. Sky colour and sun colour derived from sun angle |
| L2 | Time of day | Continuous 24 hour cycle, default 48 minutes per day, scrubbable in photo mode |
| L3 | Sun shadows | 4 shadow cascades, soft penumbra that widens with distance from the caster |
| L4 | Global illumination | [SDFGI](https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/using_sdfgi.html) as the default. It scales to any world size and works with generated levels |
| L5 | Ambient occlusion | Screen-space AO plus screen-space indirect lighting for contact shading |
| L6 | Reflections | Screen-space reflections on water and wet surfaces, sky reflection fallback |
| L7 | Local lights | Lamps and fires as omni and spot lights. At most 4 shadow-casting local lights in view |
| L8 | Interiors | Rooms must go dark when enclosed. No sky light leaking through walls |

### GI after edits

SDFGI supports dynamic lights but not dynamic occluders, so bounce light can lag or leak after the player digs or builds. The requirement is that lighting settles within 2 seconds of an edit with no lasting leak.

If SDFGI cannot meet that, the fallback order is:

1. Force a cascade refresh around the edit.
2. Screen-space indirect lighting plus sky ambient plus reflection probes placed by rule inside structures.
3. Trigger the engine gate and move to Unreal.

### Atmosphere

- Volumetric fog with height falloff, lit by the sun so light shafts appear through trees and windows.
- Aerial perspective: distant terrain desaturates and shifts toward sky colour.
- Volumetric or layered clouds that cast moving shadows on the ground.
- Weather states for version 1: clear, overcast, fog, rain. Each sets fog density, cloud cover, wetness and exposure.

### Camera and post

- Filmic tone mapping. AgX preferred, ACES as fallback.
- Auto exposure with a slow adaptation speed.
- Subtle bloom, no lens flares, no chromatic aberration, no vignette by default. Overdone post is another clone tell.
- Temporal anti-aliasing, with upscaling available on lower tiers.
- Field of view 70 degrees by default. Wide angles make scale look wrong.

## Performance budgets

Quality is one continuous scale from 0 to 100, and by default the game moves along it by itself to hold the frame rate the player chose. There are no fixed presets.

### How the scale works

- The player picks a target frame rate: 30, 60, 120 or the display’s refresh rate.
- **Automatic** is the default. A governor measures frame time and moves the scale. The player can instead pin the scale at any position.
- The governor steps down after 2 seconds over budget and steps up after 10 seconds under 80% of budget. The gap stops it hunting back and forth.
- It moves one lever at a time and fades each change over about a second, so nothing pops.
- The existing client’s Automatic setting already does this for 3D resolution alone (`main.gd` `_govern`). This extends it from one lever to a ladder.

### The lever ladder

Levers are given up in this order, least visible first, and restored in reverse.

| Order | Lever | At 100 | At 0 |
| --- | --- | --- | --- |
| 1 | Render scale | 100% native | 50% with FSR upscaling |
| 2 | Grass and clutter distance | 100 m | 25 m |
| 3 | Shadow distance | 4 cascades to 400 m | 2 cascades to 120 m |
| 4 | Volumetric fog | Full resolution grid | Height fog only |
| 5 | Reflections | Screen-space | Sky only |
| 6 | Global illumination | SDFGI at full resolution | Screen-space indirect light, sky ambient and probes |
| 7 | View distance | 2 km | 600 m |
| 8 | Texture resolution | 2K | 1K, driven by memory and not frame time |

Each lever is itself continuous where the engine allows it. Render scale and distances slide. Global illumination and fog change in steps.

### The realism floor

Some things are never scaled away, because without them the image stops reading as real: PBR materials with normal maps, sun shadows, ambient occlusion, tone mapping and exposure, distance haze, and anti-tiling.

If a machine cannot hold 30 fps at position 0, the game says so. It does not go below the floor.

### Expected positions

These are estimates to confirm at the end of the first spike.

| Machine | Resolution | Target | Expected position |
| --- | --- | --- | --- |
| Apple Silicon Mac, base chip, 16 GB | 1080p | 60 fps | 35 to 50 |
| Windows PC, RTX 3060 class, 16 GB | 1440p | 60 fps | 75 to 85 |
| Windows PC, high-end GPU | 1440p | 60 fps | 100 with headroom |

### Budgets that do not scale

| Budget | Limit |
| --- | --- |
| Main-thread hitch from meshing | 4 ms. Meshing and generation run on worker threads |
| Edit to visible mesh | 100 ms |
| Memory | 6 GB at position 100, 3 GB at position 0 |
| Load to playable | 15 seconds from a cold start |

### Required techniques

- Threaded meshing with a priority queue ordered by distance to camera.
- Occlusion culling for interiors and behind hills.
- Instancing for all vegetation and clutter, with density that follows the scale.
- Texture streaming so far materials load at lower mips.
- A benchmark fly-through that logs frame time and the governor’s position over time. It is the regression test for every milestone.

## Fit with mmo-engine

`mmo-engine` keeps its networking, accounts, content and tools, and gets a new 3D world model underneath them. A single Rust terrain crate is shared by the server, which collides against it, and the Godot client, which meshes it.

*Diagram: The rebuild adds one terrain crate and one theme to what exists (client and server architecture · solid is version 1, dashed comes later)*

Godot 4.6 client, already built\
main.gd · input, entities, HUD\
Theme contract · draws land, blocks, sky\
mmo\_godot extension · protocol and prediction\
plain theme · exists\
fantasy theme · exists, Hibernia\
realistic theme · new, draws the terrain\
mmo-engine server, already built\
World and sim · world model rebuilt in 3D\
Plots and ownership · who may build where\
Web gateway · world file, blocks by region\
Terrain crate, new, shared by server and client · storage, edits, collision sampling and meshing in one Rust crate

The server, the client shell and the protocol stay. The rebuild adds a shared terrain crate under both and a realistic theme on top.

This section is written from a read of the repository at commit `643a01d` (4 Dec 2026): `README.md`, `CLAUDE.md`, `PROTOCOL.md`, `WORLD.md`, `ROADMAP.md`, `PLAN.md` and the public surface of `crates/proto` and `crates/godot-ext`.

### What the engine already provides

| Area | What exists | Where |
| --- | --- | --- |
| Client | Godot 4.6, Forward+, packaged and self-updating for macOS and Windows | `godot/`, `scripts/package_godot.sh` |
| Theme contract | A theme draws ground, objects, blocks, characters, sky, weather and lights from the world file. The engine knows nothing about the look | `godot/scripts/theme.gd`, `godot/themes/` |
| Offline preview | Renders a theme at chosen points of a world file with no server running | `godot/tools/preview.gd` |
| World data | Heightfield grid, rivers, lakes, sea, roads and typed objects, streamed in 256 unit tiles. Worlds up to 65,536 units | `WORLD.md`, `crates/worldgen` |
| Building | 2 unit blocks on one world grid, 16 layers per column, 17 materials, ownership, material costs, streamed by region | `PROTOCOL.md` Building, `crates/server/src/blocks.rs` |
| Land rights | Plots claimed by players. Only the owner and their guild build there | Game file `plots` |
| Authority and prediction | Fixed tick server, encrypted UDP, one movement step in `proto` shared by server and client prediction | `crates/proto`, `crates/godot-ext` |
| Zones | Strips of one world, or separate maps joined by zone lines | `crates/server/src/zone.rs` |
| Sky and weather | Daylight schedule, weather, weather zones, seasons, moods by place | Game file |
| Quality governor | The Automatic graphics setting already scales 3D resolution to hold frame rate | `godot/scripts/main.gd` `_govern` |

### Where this document and the engine disagree

| Topic | This document | Engine today | Consequence |
| --- | --- | --- | --- |
| Terrain model | 3D signed distance field with caves and overhangs | 2D heightfield, interpolated between samples | The server cannot collide with or validate a cave |
| Terrain edits | Dig, raise and smooth at runtime | None. Land changes only when the world file is regenerated | Digging needs a new server store and a protocol version |
| Vertical movement | Free 3D | 2D position plus an integer layer, climbing one layer per step | Height inside structures follows block layers |
| Structures | Kit pieces placed freely at any angle | Blocks on a fixed 2 unit grid | Free placement needs a new object type on the server |
| Terrain detail | 0.5 m voxels | Height samples as far apart as 32 units on the largest world. The client refines them | Fine ground detail is client-side dressing the server never sees |
| Voxel Tools | C++ module compiled into the engine | Client ships on stock 4.6.2 export templates with a GDExtension | Custom export templates for both platforms, and the updater must carry them |
| Local simulation | Runs inside the client | The server crate is Linux only | Local play means a server in Docker, or the offline preview |
| Scale | 1 unit is 1 m | A body and a block are both 2 units tall. Hibernia moves at 12 units a second | Treat 1 unit as about 0.9 m and retune walking speed for realism |

### The rebuild

The world model changes from a 2D heightfield with block layers to a 3D signed distance field. Everything that does not depend on the shape of the world is left alone.

#### What carries over

| Area | Change needed |
| --- | --- |
| Handshake, encryption, sessions, accounts, recovery | None |
| Snapshots, interest management, crowd packet | One field: height becomes a fixed-point number where it is an 8 bit layer today |
| Chat and its channels | None |
| Game file: attributes, actions, spells, items, loot, quests, classes, factions, events, weather, daylight | None. It is data, not geometry |
| Console, MCP server, God desk, content database and rollback | New endpoints for terrain, nothing removed |
| Player persistence, zones and zone lines | Handoff and saves carry height |
| Client shell: HUD, bag, quests, shops, sound, sign-in, updater | None |

#### What is rebuilt

| Part | Today | Rebuilt as |
| --- | --- | --- |
| World model, `proto::world` | Box walls, road and water cells, block columns | Sparse distance field chunks plus solid objects |
| Movement and prediction | 2D step with an integer layer | A capsule against the distance field with gravity, slope limit and step height. One implementation for server and client |
| World file and `worldgen` | Height grid plus typed objects | A baked terrain package plus the same typed objects. Generation gains erosion, caves and overhangs |
| Bot navigation, `nav.rs` | 2D walkability grid and flow fields | Flow fields over walkable surfaces extracted per chunk, layered where caves run under open ground |
| Building | Block columns that start at the ground | Sparse 3D block chunks, so blocks can stand in caves and under overhangs |
| Wire format | Protocol 11 | Protocol 12: height in snapshots, terrain edit actions, terrain feed by region |
| Browser play page | Movement mirrored in TypeScript | Turned off for voxel maps at first. Later the terrain crate compiled to WebAssembly |
| Look | `fantasy` theme | `realistic` theme |

#### One terrain crate

A new crate, `crates/terrain`, is used by `proto`, the server and the Godot extension. It holds four things:

- **Storage.** 32 cubed chunks of 16 bit distance and 8 bit material, kept only near the surface.
- **Edits.** Sphere, box, smooth, flatten and paint as deterministic operations, so server and client reach the same result from the same command.
- **Sampling.** Distance and gradient at a point. Collision for a capsule is a handful of samples, which keeps the server tick cheap.
- **Meshing.** Surface nets, then dual contouring. It runs on client worker threads through `mmo_godot`.

Putting the mesher in Rust is the key choice. The server needs terrain code in Rust regardless, and meshing in the same crate keeps Godot on stock export templates, so packaging and the self-updater stay as they are. The cost is writing level of detail and seam handling by hand, which Voxel Tools would have provided.

#### Sizing

The rebuild targets one new map of 4,096 units, run as its own deployment with its own game file and database. At 0.5 unit voxels that is about 67 million surface columns, roughly 1.6 GB raw before compression. This is an estimate to confirm in the terrain milestone.

Hibernia is not converted and is not affected. The new game is a complete fork of `mmo-engine` into its own repository, so the two share history and nothing else from that point on.

#### The fork

A fork removes the need to keep the old world model alive, which makes the rebuild smaller than it would be in place.

| Keep | Remove | Why removal helps |
| --- | --- | --- |
| `crates/proto`, `server`, `bots`, `client-ffi`, `godot-ext` | The 2D world model once the 3D one passes its lockstep test | One world model to maintain, not two behind an interface |
| Console, MCP server, God desk, content database | The browser play page, `ui/src/play` | Its TypeScript copies of the protocol, movement, walls and blocks no longer have to be kept in step |
| Godot client shell and the `plain` theme | The `fantasy` theme and its asset packs, about 7,300 files | A much smaller repository and export |
| `worldgen` as the base for the new generator | Hibernia seeds, recipes and content scripts under `deploy/` and `scripts/` | No Irish place names or quests left in the new game |
| Packaging and self-update scripts | Hibernia’s update channel | The fork publishes its own releases |

The fork gets its own server identity key, its own update repository and its own name. Engine fixes made in either repository after the fork have to be carried across by hand.

#### Terrain over the wire

- Base terrain is a baked package fetched over HTTP by region, the way world tiles and block regions are fetched today.
- Edits travel as small operations in the input stream, beside build (252) and break (253).
- Edited chunks are served by region with a version number, so a client polls and receives only what changed.
- Plots already decide who may build where. The same check gates digging.

## Play and physics

The first build is judged on how moving, digging and building feel, and on whether the world behaves physically. Anything physical that affects play is decided on the server. Anything that is only seen is left to the client.

### Movement

All of this lives in the one movement step shared by server and client, so the client predicts it and the server confirms it.

| Ability | Behaviour |
| --- | --- |
| Walk and run | 1.5 and 6 units a second, with acceleration and deceleration and no instant starts or stops |
| Jump | A real ballistic jump with limited air control. Speed carries through it |
| Crouch and crawl | Fits gaps down to 1 unit high, for cave passages |
| Slopes | Walkable to 40 degrees, slower uphill. Above 50 degrees the player slides |
| Step up | Ledges to 0.4 units are climbed without a jump |
| Mantle and climb | Pull up onto ledges to 2 units. Ladders and ropes as placed objects |
| Swim | Buoyancy, reduced speed, a breath limit under water |
| Fall | Damage from impact speed, none below a safe height |

### Terrain physics

- **Hardness.** Each material has a dig rate. Soil is quick, rock is slow.
- **Conservation.** What is dug is carried, and what is carried can be placed. Material does not appear or vanish.
- **Loose ground slumps.** Sand, gravel and soil hold only to an angle of repose. A face cut steeper than that settles over a few seconds. Sand stands at 33 degrees, soil at 40 and turf at 50. It works column by column on ground open to the sky, moving material to all eight neighbours so heaps come out round, and nothing is lost: what leaves one column arrives in the next.
- **Rock holds.** Rock and clay keep overhangs and cave roofs. Loose ground over a wide span falls in.
- **Bounded cost.** The server settles only chunks edited in the last few seconds, inside a fixed budget per tick.

### Object physics

- Boulders, logs, crates, barrels and dropped items are rigid bodies simulated on the server with a Rust physics library such as Rapier.
- They collide with the terrain’s distance field, with blocks and with each other.
- They travel to clients as ordinary entities and are smoothed between snapshots. A body at rest sleeps and costs nothing.
- Players can push, carry and throw them.
- Proposed limit: 200 awake bodies per map, to confirm by measurement.

### Who decides what

| Physics | Decided by | Predicted on the client |
| --- | --- | --- |
| Player movement | Server | Yes, exactly, with the shared step |
| Digging and placing | Server | Yes, shown at once and corrected if refused |
| Slumping ground | Server | No. It arrives as edits |
| Rigid bodies | Server | No. Smoothed between snapshots |
| Water level and buoyancy | Server | Yes for the player |
| Debris, dust, bending grass, cloth, ragdolls | Client | Not shared. Each player sees their own |

### Later, not in the first build

- Structures that need support and collapse when it is removed.
- Flowing water.
- Felled trees that become logs.

### Feel targets

| Measure | Target |
| --- | --- |
| Input to visible motion | Same frame, through prediction |
| Position correction after a snapshot | Under 0.1 units at the 99th percentile. The current engine’s bots measure about 0.06 |
| Dig feedback | Mesh change and sound within 100 ms |
| Thrown object seen by another player | Within 200 ms |

## Immersion

Immersion comes from the world answering the player through every sense available, and from nothing on screen reminding them it is a game. Graphics are only one part of it. Sound and reaction do as much for less work.

### Body and camera

- First person for exploring, with the player’s own hands, tool and shadow visible. Third person for building, entered automatically with build mode.
- The camera has weight: a slight bob when walking, a dip on landing, a lean into a mantle. All of it can be turned down for comfort.
- The camera never teleports or clips through terrain. Climbing and crawling move it along the path the body takes. In third person the distance field pulls it in so it stays out of rock, and it drops to first person where a cave is too tight to orbit.
- Eyes adapt. Walking into a cave is dark at first and resolves over a few seconds. Walking out is briefly blinding.
- Tools take time. A swing has a wind-up and an impact, and digging has a rhythm set by the material.

### Sound

| Requirement | Detail |
| --- | --- |
| Footsteps by material | Every terrain material has its own set, varied by speed and by wetness. The engine already does this for grass, road, cobbles and water |
| Space you can hear | Reverb and echo come from the shape around the player. It is measured with nine rays from the listener: straight up, the four sides and the four corners overhead. The share that meet ground says how shut in the listener is, and their average length says how big the space is. The ground underfoot is not counted, since everywhere has that |
| Occlusion | A sound behind rock is muffled. A sound round a cave bend arrives late and dull |
| Ambient bed | Wind, water, birds and insects blended from what is near, as the engine’s listening system already does for sea, river, trees and weather |
| Physical sounds | Impacts scale with speed and mass and change with both materials. Slumping ground, rolling stones and falling debris are all heard |
| Recordings only | Real recordings, never synthesised, as the repository’s own sound rule requires |
| Music | Off by default in the vanilla build, so the world is heard |

### The world reacts

- Footprints stay in mud, sand and snow. Grass bends under the player and springs back slowly.
- Water ripples and splashes, and wet feet leave prints on dry stone.
- Landing kicks up dust. Dragged and dropped objects leave marks in soft ground.
- Wind has one direction, and the grass, the rain, the fog and the sound all agree on it.
- Rain wets surfaces, fills puddles and drips through cave roofs near the surface.
- A carried lamp casts real shadows. A cave with no light is black.
- Everything the player changes stays changed.

### Interface

- No heads-up display by default: no minimap, no markers, no floating numbers.
- State is shown in the world. Health is read from vision and breathing, the tool in hand shows its wear, the bag is opened to see what is in it.
- Other players are recognised by sight and sound. A name appears only when looking straight at someone close by.
- Holding a key brings up a minimal overlay for those who want it.

### Nothing breaks the spell

- No loading screens inside a map, and no visible pop-in. Detail fades in, and the quality governor never makes a sudden change.
- Even frame pacing matters more than peak frame rate. A steady 45 feels better than a 60 that stutters.
- Scale and speed stay true: a person-sized body, walking pace, real distances.
- Other players are present: their footsteps, tools and lamps are heard and seen from a distance.

### Immersion tests

| Test | Pass when |
| --- | --- |
| Eyes closed | A tester can say whether they are in a cave, in woodland or on open ground from sound alone |
| Ten minutes | A new player plays for ten minutes with no overlay and does not ask for one |
| Break list | A recorded walk of the test course shows no pop-in, camera clipping, sliding feet or silent impacts |
| Dark | A tester in an unlit cave navigates back to daylight by sound and a carried lamp |

## Vanilla world

The first build ships a plain test world with no setting. Nothing from Hibernia is reused except the engine code.

| Piece | In the vanilla build |
| --- | --- |
| Map | One 4,096 unit baked terrain with hills, cliffs, caves, overhangs, water and every material, laid out as a test course |
| Game file | The engine defaults, trimmed: health, a few items, a handful of test bots |
| Characters | Plain figures from the `plain` theme. No character art yet |
| Quests, story, towns | None |
| Look | The `realistic` theme for terrain, materials, light and atmosphere |

The setting, map, characters and quests are added later on top of this, as data. When they are, the engine will need places with a height range, a dig quest step and an underground condition for bot rules.

## Persistence and data formats

A world is a folder of data files split into a read-only base and a writable edit layer. The same package layout serves the single-player save and the future server.

| File | Contents | Written when |
| --- | --- | --- |
| `zone.toml` | Zone id, bounds, voxel size, terrain package version, sea level, default weather | Authoring |
| `terrain_base.sqlite` | Baked SDF and material voxels for the whole zone | Authoring, never at runtime |
| `terrain_server.bin` | Compact collision form of the same terrain for the server | Authoring |
| `materials.toml` | Material id, name, texture set, physical properties, placement rules | Authoring |
| `kit.toml` | Kit piece id, mesh variants, sockets, footprint, allowed material sets | Authoring |
| `edits.sqlite` | Modified voxel blocks, chunk versions, operation log | Runtime |
| `objects.sqlite` | Placed kit pieces: id, piece, transform, attributes | Runtime |

### Requirements

- **Stable ids.** Material and piece ids never change meaning once shipped. New entries get new ids.
- **Definitions, not state, in authored files.** Authored files describe what exists and how it behaves. Runtime state lives only in the edit and object stores. This follows the same split `mmo-engine` uses for its database.
- **Versioned.** Every file carries a format version, with a migration step on load.
- **Autosave.** Edits flush every 60 seconds and on quit. A crash loses at most one minute.
- **Reset is cheap.** Deleting the two runtime files restores the pristine zone.
- **Hot reload.** Changes to `materials.toml` and `kit.toml` apply without restarting, to keep look iteration fast.

## Built so far

A playable offline slice exists as a patch against `mmo-engine` at commit `643a01d`: the terrain crate, its Godot binding and a demo scene. The crate has 25 tests and the demo has a headless check of 51 points; all pass under Godot 4.6.2.

| Area | Built | Not yet |
| --- | --- | --- |
| Terrain crate, `crates/terrain` | Sparse chunk storage, bedrock, dig, fill, paint, smooth and flatten, distance and gradient sampling, raycast, push-out, surface nets meshing with closed seams, a digest for comparing two worlds | Level of detail, dual contouring, saving to disk |
| Slumping | Sand, soil and turf fall to their angle of repose and conserve volume. Rock holds | Loose roofs over a hollow falling in |
| Godot binding | `TerrainWorld` in the existing `mmo_godot` extension, on stock export templates | Meshing on worker threads |
| Movement | Walk, run, jump, crouch, slide on steep ground, climb ledges to 2 units, wade and swim | Fall damage, breath limit, ladders. All of it is GDScript for now and moves into the shared Rust step with the server |
| Objects | Boulders that fly, bounce, roll, stop, knock each other apart, can be shoved and sink | Carrying, other shapes, a real physics library on the server |
| Water | One pond filled to just under its spill level, with swimming, floating, a splash and an underwater view | Flowing water, water found by digging |
| Look | Triplanar ground shader reading photographed 2K sets from ambientCG (Ground 037, Ground 103, Rock 061, Ground 080, Ground 067: colour, normal, and occlusion, roughness and height packed in one image), with height deciding the join between materials. Falls back to plain colours without the textures. Instanced grass in the wind, sun and sky by time of day, eye adaptation, a lamp | Parallax depth, hiding the repeat at distance, wetness, trees and clutter, weather |
| Sound | Footsteps by material and speed, landing, dig, fill and impact sounds, reverb and outdoor ambience driven by enclosure, muffling under water | Occlusion of individual sounds |
| Camera | First person with bob and landing dip, third person kept out of rock | The player’s own hands and tool |
| Server | Nothing | Everything in Fit with mmo-engine |

Two things have only been checked by logic and not by eye or ear. The sandbox that built it has no graphics card and no sound device, so SDFGI, volumetric fog, eye adaptation and all audio are untried. The engine gate still has to be judged on a real machine.

## Milestones and acceptance tests

Seven milestones, with the engine decision at the end of the first. Effort is a rough estimate for one person working part time with AI assistance.

| Milestone | Scope | Done when | Effort |
| --- | --- | --- | --- |
| R0 Look spike | A first `realistic` theme on an existing heightfield world, run through `godot/tools/preview.gd` with no server. Materials, grass, sun, global illumination, fog | The three engine gate tests pass, or the client moves to Unreal | 2 weeks |
| R1 Terrain crate | `crates/terrain` with storage, edits, sampling and surface nets. A baker that turns a world file’s heights into a distance field and adds caves and overhangs. Godot draws it through `mmo_godot` | An offline fly-through of a baked 4,096 unit map with caves holds the target frame rate | 5 weeks |
| R2 Movement in 3D | Walk, run, jump, crouch, slide, mantle, swim and fall as capsule movement against the terrain in `proto`, shared by server and client prediction. Server loads the terrain package. Height in snapshots | Two clients walk into a cave and see each other. Server and client agree exactly over 3,000 random inputs, as the current lockstep test proves for 2D | 4 weeks |
| R3 Digging online | Terrain edit actions, the edit store by region, the HTTP feed, predicted edits, plot checks | A second player sees a dig within 200 ms, and it survives a server restart | 3 weeks |
| R4 Physics | Loose ground that slumps. Rigid bodies simulated on the server. Push, carry and throw. Cosmetic debris on the client. Surface navigation for a few test bots | A boulder pushed off a ledge comes to rest in the same place for two players. An undercut sand bank falls in | 4 weeks |
| R5 Structures | 3D block chunks on the server. The theme draws blocks as merged walls, slabs and roofs with bevels and weathering | Brick building in fog hero scene signed off. A hut built inside a cave stands | 4 weeks |
| R6 Atmosphere and immersion | Time of day, weather, wetness, the sliding quality scale and its governor. Material footsteps, cave reverb, world reactions and the minimal interface | Both reference machines hold their target frame rate on the benchmark, and the four immersion tests pass | 3 weeks |

### Order of work

Look comes before tools on purpose. If the terrain does not look real standing still, no amount of editing features will fix it, and it is cheaper to find that out in week two than in month three.

## Risks and open questions

The largest risk is that Godot’s lighting cannot reach the realism bar, which is why the first milestone exists to test exactly that.

### Risks

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Godot GI falls short of the realism bar or leaks after edits | Medium | High | M0 gate. Fallback lighting path, then Unreal |
| Smooth terrain material blending looks soft or muddy | Medium | Medium | Height blending and noise in the shader. Placed rock meshes on hero cliffs |
| Custom engine build locks the Godot version | High | Low | Pin a version per milestone. Upgrade only between milestones |
| Server cannot reason about terrain cheaply | Medium | High | Baked server collision form and shared Rust edit code, proven in M6 |
| Apple Silicon misses 60 fps at Medium | Medium | Medium | Tiers and upscaling. Accept 30 fps on base chips if the look holds |
| Asset quality is inconsistent across sources | Medium | High | One material standard, albedo validation, every asset reviewed in the same test scene |
| Scope grows toward a full MMO before the look is proven | High | High | Non-goals list. Nothing from it starts before M5 |
| 0.5 m voxels make the base database too large | Low | Medium | Store only blocks near the surface. Fall back to 1 m outside a central detailed area |

### Open questions

**Decide first: how far physics goes in the first build.** This document puts movement, digging, slumping ground and rigid bodies in, and leaves collapsing structures and flowing water for later.

- [ ] **Setting.** Natural landscape with scattered buildings, or something more urban? Concrete and brick suggest urban, and the server notes mention cyberpunk. This changes the material and kit lists.
- [ ] **How destructible.** Is digging allowed everywhere, or only in designated areas? This is the decision that hurt EverQuest Next most.
- [ ] **Your Mac’s chip.** The Medium tier target depends on it.
- [ ] **Rust simulation core from the start,** or GDScript first and port at M6? Rust first is more work early and far less rework later.
- [ ] **Relationship to the MMO.** Is this the client for the existing MMO project, or a separate game that borrows its server?
- [ ] **Name.** The project needs one before the repository is created.

## Sources

- [Voxel Tools documentation](https://voxel-tools.readthedocs.io/en/latest/), including [smooth terrain](https://voxel-tools.readthedocs.io/en/latest/smooth_terrain/) and [getting the module](https://voxel-tools.readthedocs.io/en/latest/getting_the_module/)
- [Voxel Tools repository](https://github.com/Zylann/godot_voxel)
- [Godot SDFGI documentation](https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/using_sdfgi.html)
- [Procedural World blog on EverQuest Next and Voxel Farm](https://procworld.blogspot.com/2013/08)
- [Unreal Engine macOS requirements](https://dev.epicgames.com/documentation/en-us/unreal-engine/macos-development-requirements-for-unreal-engine)
