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
  meshing, sampling, raycast and push-out. No dependencies. 30 tests.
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
godot --path godot terrain_demo.tscn             # the 16 km country; -- --square for the 256 m square
cargo test -p terrain --release
godot --headless --path godot --script res://tools/check_terrain.gd   # with no window: in one, whoever is at the mouse disturbs it
godot --path godot --resolution 2560x1500 --script res://tools/bench_terrain.gd -- --governed 1 --only plain   # frame times
godot --path godot --resolution 1280x720 --script res://tools/soak_terrain.gd -- --secs 300    # the bake-in, below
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
- Bounce light: SDFGI is off unless G is pressed. It cost 3 ms a frame and, whatever was in view, a frame of 30 to
  50 ms every time its cascades moved with the player (about one frame in twenty while running). In its place
  (`_fill`): more of the sky's light, part of it the sun's colour as if come off the ground, turned down by how shut
  in the player is; and `mesh.rs` `cover` says of each vertex how roofed over it is (five columns, eight heights),
  which the ground shader darkens by (`roof_dark`) and uses to lay earth and rubble, not turf, on a cave's floor.
- Caves: the tunnel is roughened in `demo.rs` (hollows, pits, shelves); rock is laid two ways in patches with beds
  of other colour and wet streaks under a roof, and has next to no sky reflection there. The mist keeps above the
  ground (`terrain_mist.gdshader` reads the ground's height from the flow map), where it once drew rings down the
  tunnel. Eye adaptation is held back in the dark (`auto_exposure_min_sensitivity`), so a cave is dim, and the lamp
  (L) is worth having.
- Finish (key C turns it off): `_grade`, `terrain_finish.gdshader`. The PRD's default is no vignette.

## Together (2026-12-27)

Several people in one world, which may all dig it. `crates/voxel-net`: the server (`voxel-server`, which runs on a
Mac too), the client that `TerrainWorld.join`/`net_step` wrap, and their messages, in `proto::secure`'s sessions.

```sh
cargo build --release -p voxel-net
target/release/voxel-server                       # the country, this computer only; --listen 0.0.0.0:7870 for the network
godot --path godot res://terrain_demo.tscn -- --join 127.0.0.1 [--server-key HEX]      # once for each player
cargo test -p voxel-net --release                 # through a relay that loses and shuffles packets
scripts/check_together.sh [PICTURES DIR]          # three copies of the game; draws only if given a folder
target/release/voxel-server --square              # the 256 m square it began as (data/voxel.world)
godot --path godot res://terrain_demo.tscn -- --square --join 127.0.0.1
scripts/check_country.sh                          # three copies of the game in the country, and the server started again
```

- A client sends only keys and where it looks. The server moves the body, casts the digging ray and makes each change
  to the ground, slumping too. What it did reaches each player as one run of bytes of their own, in order, each part
  sent again until it is known to have come (`msg::Frame`: a change to make, a chunk as it now stands, a tree that is
  down). In the square everybody is sent every change. In the country (2026-12-29) a player is sent the changes within
  `server::NEAR` columns (224 units); ground changed while they were away is sent as it stands when they come near
  again, and a change that reaches into ground they have not got is sent as the chunks it left, not as a change, so
  what a player holds near them is always what the server holds.
- A part lost on the way is sent again as soon as the player says later parts have come (`Say::next`), not after a
  wait, and what came after it is kept, not sent twice.
- `crates/terrain/src/body.rs` is the only movement code: the server, the client running ahead of it, and the demo
  alone all use it. Changing it, or a message, means raising `VERSION` in `voxel-net/src/lib.rs`.
- Everybody makes the same ground from the seed: `demo.rs` may use only plain arithmetic (no `exp`, `sin`, `atan2`),
  and a test pins its digest (the same on Apple and Intel Macs and Linux on ARM). A client whose ground differs is refused.
- Whoever comes late is sent the samples that differ from the ground as made (`changes.rs`): all of them in the
  square, those near where they stand in the country.
- In the country the server holds the ground two columns round each body (made two a step) and what has been
  changed, and nothing else; it fells trees (`Land::tree_struck`, the same rule the game alone uses), gives the wood,
  and trunks and stumps are in the way for everybody. Tested (`in_a_country_each_is_told_of_what_is_near`): two dig
  and have the same ground; one 700 m off is told nothing and has it right on coming back; a felled tree is down for
  both and for who comes later; three people cost the server 35 columns held.
- Measured, one packet in ten lost each way and about 190 ms there and back: no corrections in 1,700 updates
  walking; 35 in 4,200 while two dug at once (0.6 units at worst); all grounds the same after 275 changes. With two real
  players a step of the server takes 0.1 to 0.3 ms.

- The world is kept in `data/voxel.world` (`--world FILE`, or `none`): every ten seconds if anything was changed, and
  when the server is stopped (`keep.rs`). A killed server loses at most about the last ten seconds. It holds only what differs from the
  ground as made, so a change to `demo.rs` makes old saves unusable: the server then says so and does not start, and
  leaves the file alone. Players, and ground still slumping when it stopped, are not kept.

Not done: nobody's place, bag or health is kept between visits (everybody starts where the country begins); the
country's save is one file written whole (regions next); digging shows after the trip to the server and back; plants'
rocks are not in the way online, and boulders are not thrown; each player is told of the 31 nearest others (`PEOPLE_MOST`: what fits one packet); a server takes 32 unless `Server::most` is raised, which nothing but the load sweep does yet (see How many can play); no names, accounts or ownership; nothing to do with the engine's own server yet.

## Weather, the day and the moon (2026-12-28)

`crates/terrain/src/weather.rs` is the weather, the hour and the moon as plain arithmetic on (seed, seconds),
so the server and every client have the same sky with nothing sent: online the seconds are the server's tick
(`net_step`'s `tick`), offline a clock of the demo's own that starts at a clear moment. `TerrainWorld` gives
it to Godot as `weather`, `strike`, `hour` and `weather_when` (the next moment of a kind, which is how the T
key moves on). A test pins its bits and its shares: cloud half the time, rain 22%, storm 10%, about 57
strokes of lightning an hour over the day, fallout and the ethereal about 8% each.

- **Fronts**: cloud, rain past `RAIN_FROM`, storm past `STORM_FROM`, wind and mist. The sky greys over
  (`terrain_air.gdshaderinc` `overcast`, `gloom`), the sun dims, fog thickens, grass and leaves blow harder,
  the ground wets over 25 s and dries over 150, with puddles and rain rings on level open ground and on the
  pond. Rain is 18,000 GPU particles stopped by a height field of the ground, so none falls in a cave.
- **Lightning**: `strike(seed, second)` gives each stroke's bearing and distance; the one shadowed lamp is
  borrowed for the flash, a ragged bolt is drawn, the cloud glows, and thunder comes `far / 343` s later.
- **The day runs** (`DAY` = 20 minutes, starting on the evening the game opens on) and the moon goes round
  in 8 days: stars, a moon lit as a ball so she waxes and wanes, and moonlight from the same lamp once the
  sun is down, by how full she is. `,` `.` still put the hour on or back offline; K stops the clock.
- **Strange weather**, seldom and one at a time. Fallout: a sick green sky and air, ash alight coming down,
  dust that settles glowing on the ground and is a minute and a half going, a Geiger counter ticking.
  The ethereal: lights in the sky (curtains, green low and violet high), veins of light wandering over the
  ground, the tips of the grass alight, motes rising, singing bowls.
- Shader globals (`project.godot` `[shader_globals]`): `weather_wind`, `weather_wet`, `weather_rain`,
  `weather_flash`, `weather_bolt`, `weather_glow`, `weather_time`. The sky shader must not read `TIME` (Godot
  then makes the sky's light again every frame: 33 fps from 80); what moves in it reads `weather_time`. The
  sky is `PROCESS_MODE_INCREMENTAL`, and its uniforms are set only when the hour or the weather has moved
  enough to see.
- Sounds are real CC0 recordings (`godot/sounds/*/CREDITS.md`): rain, a downpour, five thunders, the Geiger
  counter, the bowls.
- Not done: the weather does nothing to play (fallout does not hurt, rain does not fill the pond), the
  rain's splashes on the ground are unchecked, and none of the sounds has been judged by ear.

## People (2026-12-28)

`godot/scripts/terrain_figure.gd` (`TerrainFigure`) is a person (what is drawn is now "People from MakeHuman", below): Quaternius' CC0 mannequin
(`godot/models/people`, its README says where each file is from), scaled to the body's height, in a coat of
the player's colour. The body comes with the second Universal Animation Library's clips; the first's are
baked for it by `godot/tools/make_moves.gd` into `moves_1.res`, so one figure has all 88. It is told each
frame how fast it goes and how it stands (`pose`) and picks idle, walk, jog, sprint, crouch, jump, swim,
with the feet's pace fitted to the speed; `act` plays a thing once over that: a two-handed swing for a dig
(`TreeChopping`), planting for a fill, an overhand throw for a boulder.

- The player's own figure is seen in third person (V) and, through their own eyes, only as a shadow.
- Other players are the same figure. Nothing more is sent for it: speed is worked out from where they
  are from one telling to the next, swimming and falling from the water and ground under them.
- Not done: others are not seen to dig or throw (an op does not say whose it is), climbing borrows the
  swimming clip, the head does not turn with the look, nothing is held in the hands, and nobody has
  watched it move on a screen: only stills were looked at.

## People from MakeHuman (2026-12-31)

The figures are MakeHuman people now, not the cartoon pack's: `models/people/man.glb` and `woman.glb`, each a
body with all it can wear in the one file (`models/people/README.md`, made by `scripts/make_people.py`; all
CC0). `TerrainFigure` keeps the mannequin unseen for its clips and carries each bone's turning over to the body
every frame (`carry`), so every clip there was still plays. A look is still eight bytes (`CHOICES`), meaning
other things than before: body, skin, 20 cuts of hair in 10 colours, beards, 8 eye colours, height, build, head,
then a top, legs, feet, something on the head, a cloak, and a dye for each. Skin under a garment is not drawn
(`person_skin.gdshader`); cloth that takes a dye and hair keep only the light and dark of their pictures
(`person_cloth.gdshader`, `person_hair.gdshader`); one garment over another is let out or taken in a few
millimetres. Nobody is ever bare: underwear is always on where nothing covers it.

The first screen offers the person and only the plain things to wear (each list's `true`, and the first five
dyes): the rest (mail, the habit, the apron dress, cloaks, boots, the bright dyes) is there to be come by in the
world (below).

**Faces and ages.** Each body's file carries nine shapes of the head as blend shapes (`make_people.py` `FACES`:
`mid` and `old`, two of other peoples', five by their features; each is another MakeHuman person's head, taken
as its difference from the body's and faded out down the neck, and given to hair, beards and hats too so they
still sit), and `models/people/skins` has MakeHuman's photographed skin for three peoples at three ages, man
and woman (`make_people_skins.py`). A look's `face` is one of eight, `age` one of three, and `skin` chooses a
people's skin and a tint for it (`SKINS`). The old are mostly grey (`anybody`).

**Owning clothes.** What a newcomer may not have is come by, each thing once and for good
(`terrain::craft::WEARS`, 25 of them, a bit each in `Kit::owns`, kept and sent with the rest of the kit): made
out of the bag by one who knows how (mail of bronze; black, white and yellow dye), bought of the trader for coin
(most garments; red, blue, green and purple dye), or given for a thing done (`Kit::earn`: carrying so much at
once, having made a tool, knowing every craft; a diamond found is an eyepatch). The server decides
(`key::MAKE` with a `material` of `msg::WEAR` and up; buying only by the trader) and tells everybody what each
other owns beside who they are (`FromServer::Who`), so a look that claims what is not theirs is drawn without
it (`TerrainFigure.allowed`, by `OWNED`, which must keep `WEARS`' order). In the game O turns the pages of the
clothes in the making panel: a number makes or buys a thing, puts on or takes off what is theirs, or lays a dye
on the top, the legs, then hat and cloak (`terrain_demo.gd` `_wardrobe`, `_wear`, `_dress`); what they would
wear is kept in `user://voxel.me`. Not done: nothing is found lying in the world or handed over by a person
with an errand, clothes cannot be given or sold on, and a newcomer's own plain clothes are changed only on the
first screen.

**Their own face** (2026-12-31, a first try). `scripts/face_from_photo.py PHOTO OUT.png` finds the marks of the
face in a photograph (MediaPipe; `scripts/face_setup.sh` fetches it into `.face/`, once), draws the photograph
over a front view of the game's own head mark on mark, and from that every triangle of the head that faces the
front into its place on the skin (`scripts/face_layout.npz`, made by `--layout` from `godot/tools/face_head.gd`'s
output: run both again if the head or its skin layout changes, and set `TerrainFigure.FACE_RECT` to what it
prints). `person_skin.gdshader` lays the patch over the skin in the chosen skin's own colour. The first screen
offers it ("Own face: From a photo") only when run from the checkout with the tool fetched; it is kept in
`user://face.png`, and the skin and eyes nearest the photograph's are chosen with it. Not done: other players
do not see it (it is not sent), the head's shape is not theirs, a packaged game has no tool, and only a face
looking straight at the camera comes out well. Tried on two made-up faces (thispersondoesnotexist.com).

**A face of their own, seen by the others** (2026-12-31). The setup screen's "Take a photo" opens the camera's
picture with an oval to put the face in (`face_camera.gd`; "A photo instead" takes a file). The patch is kept not
as the photograph's colours but as how each place differs from the skin about it, so it takes whichever skin is
chosen (`face_from_photo.py` `EVEN`, `person_skin.gdshader`); it is `user://own_face.png`. Online it is shrunk
(384 across, WebP, about 23 KB; `PIC_MOST` 48,000) and sent up a piece at a time (`PicUp`/`PicHas`), `Face::pic`
says which picture somebody wears, and the others ask for it (`PicAsk`/`Pic`) and stand them again when it is
whole. The server keeps it only while they are in: it is sent again on joining. Who everybody is now goes 16 to
a packet. Not tried: the camera itself (tried with a still standing for it: the game has not asked this Mac for
the camera yet), two real clients seeing each other's faces (the test has two clients over a lossy link).

**The head's shape from the photograph** (2026-12-31). `face_head.gd -- DIR shapes` draws the head in each of the
eight shapes a face can be chosen in, `face_from_photo.py --shapes DIR` measures them (`scripts/face_shapes.json`:
nine widths and lengths against each other), and a photograph is given the nearest (`face` in its sidecar, which
the setup screen takes with the skin and eyes). A coarse likeness: one of eight, and a smile throws it off.

**The head fitted to the photograph** (2026-12-31). Before, a face was laid on the one head whatever its own
proportions. Now `face_from_photo.py` `fit` lays the photograph's marks (with their depth) on the head's, turned
and sized to match, and what is left over, at 75 of them (`CONTROL`, where they are on each body in
`models/people/face_fit.json`, made by `--fit DIR man|woman` from `face_head.gd`), is the push that makes the
head theirs: evened side to side, half as much in depth, 1.8 times what was measured (`MORE`). It is in the
sidecar (`fit`), goes before the picture when sent (one byte of how many, then three 16-bit numbers each), and
`TerrainFigure.fitted` moves every mesh of the head by it (`TerrainWorld.warp`, in the extension). The photo
also covers the jaw and chin now. Seen on one real webcam picture: wider and shorter as it should be, but a
full face and neck are not something the marks say, and a soft picture gives a soft, young skin. Not tried:
a fitted head with hats and long hair, in motion, or sent between two real clients.

**The fit, measured** (2026-12-31, later). `face_head.gd -- DIR fit FACE.json OUT.png` draws the head as a fit
makes it and `face_from_photo.py --check PHOTO OUT.png` says how far its marks are from the photograph's (laid
eye on eye; hundredths of the distance between the eyes). That showed the first fit doing almost nothing for a
full face: theirs was laid on the head's as a whole, which made a broad face into small features on a usual
one. Now it is laid on, then sized and put so the eyes match, so breadth of cheek and jaw comes out as that;
ridge 0.1, `MORE` 1.5 (1.4 to 1.5 measured best: on one webcam picture 5.6 off came to 2.2, four made faces
2.2 to 5.7 came to 1.5 to 2.4). Under each mark of the jaw there is one on the neck that goes out 0.7 as far
(`under` in `face_fit.json`), or a broad jaw sits on a stalk. Beards: "Goatee" is the chin beard and the
moustache worn together (six beards: a look kept with five is read as it was packed, `pieces` 6 now). The
first screen stands them at ease (`TerrainFigure.stands`, "idle-listening"), not in the game's ready stance.
Still to do: glasses are painted on the skin; a beard in the photograph shows only as paler skin; nothing
tells a beard, glasses or hair cut from the photograph.

**Sliding ground shown whole** (2026-12-31). Ground that slid changed several chunks at once and they were
meshed one a frame (two frames in three), so for frames on end some were as they had been and some as they
were, and through where they no longer met the sea, grass or dark showed; and it slid again before the last
slide was drawn, so it never caught up while sand was moving. Now what a slide changes is worked out over the
frames it takes (`batch`, `SLIDE_MS` a frame) and shown in one (`_mesh_some`), and nothing slides until it has
been (`_settle`). Not seen in a run by me: the checks pass, the cause is as read from the code. A dig across
several chunks still shows the nearest at once and the rest a frame or two later (`_edited`).

**Building from the first, and a castle** (2026-12-31, after the ship: not on the server yet). Nobody could
build with blocks without first carrying 60 of soil and felling a tree for a mould, and nothing said so. Now
brick making is known by whoever carries soil, which is everybody, and a first mould comes with it
(`Kit::discover`, `Kit::newcomer`); a pressing gives 8 bricks for 4 of soil. A newcomer in a window: B, Tab, 6,
Tab, 0, E and clicks laid bricks. F9, or the Castle button in build mode, raises a castle of brick ahead of the
player with its gate towards them (`_castle`, `_raise`): curtain wall with a walk and battlements, four corner
towers and a keep, about 2,500 blocks laid on the blocks' own grid 48 a frame, its floor the ground at the
gate. A gift (nothing from the bag), and alone only. Seen in pictures from the gate; not walked through, and
ground higher than the gate inside it is left standing in the yard.

**Out of a deep hole, and what lies under one's feet** (2027-01-01; in the body's rules, which the server has
too: shipped at `39347ffc`, release `voxel-20270101.0857`). A face too high to reach the top of is gone up hand over hand: Space held, walking
into it (`Body::faced`, `SCALE` 1.3 units a second, `Felt::scaling`), until there is a top within reach, and
then onto that as onto any ledge. Let go and they come down. No state is kept for it, so the server and the
game running ahead of it agree from the keys alone. The figure plays `climb-wall` (for others, told by how
they rise with a face before them), and "Hold Space to climb" is said to somebody walking at a wall. Tested
in the rules (`a_deep_hole_is_climbed_out_of`) and in the game: out of a shaft 9.7 deep in six seconds. A
miner feels the seams under their feet (`Land::seams_under`, `craft::SENSED_AT`, `prospect`): coal at Mining 1,
bronze at 2, silver at 4, gold at 6, said over the clock with how far down ("Below: coal 9 m"). Tested against
the rock as it is made; coal lies 36 units from where everybody begins and bronze 16. Mining is learned three
a blow now. Not seen yet: the "Below" line on the screen with something in it.

**The lamp, and the whole path played** (2027-01-01; not shipped). The lamp is held at the eye, and its
shadows of its carrier's own arms and body fell across the face being dug: black wedges over the work. It
throws none of them now (`lamp.shadow_caster_mask`, the player's own body on render layer 2:
`TerrainFigure.drawn_on`), and a second light with no shadows (`lamp_fill`) stands in for what comes back off
the walls. Seen in a shaft in both views. A miner of level 6 feels diamonds too (`seams_under` looks for
pockets under the mountains). The thirteen steps of "Next" were played to the end in the country
(`path2.gd` in the scratchpad): 1 to 8 by keys and the mouse, 9 to 13 by digging calls and being put where
the sense said to go (coal and bronze 36 units from home; diamonds 1,845 away and 50 down, which is a long
walk with nothing on the way: something to do about).

**What falls is seen falling** (2027-01-01; shipped in voxel-20270101.1925; the client alone, so it works against the server
as deployed). `World::fall` notes each block of what it takes away (`take_fell`, at most `FELL_MOST`), and the
game draws them coming down (`_rubble`): brick or timber blocks that tumble, knock on the ground (the terrain's
own `distance` and `normal`, as boulders use), lie a breath and sink into the earth the fall left. 46 blocks in
the air from a castle wall cut at the foot. Jolt (Godot's built-in physics) was looked at for this and left:
it would need colliders made for the ground, which nothing else wants. Terrain3D is a heightmap (no caves);
Voxel Tools does in Godot alone what `crates/terrain` does for the game and the server both.

**Under ground** (2027-01-01; shipped in voxel-20270101.1925; the client alone but for the trade). Rock under cover that has
stood a while carries lichen (`terrain_pbr.gdshader`: grey-green crusts, small rust ones, a green film where
water runs), and rock lately cut is bare: the game keeps the last eight places dug (`_cut_at`, its own digs
and others'), tells the shader (`fresh`), and the lichen comes back over them in `LICHEN_SECS` (four
minutes). Not kept between sessions. Water drips from the roof (`_underground`): up to seven places near
whoever is under ground, each in its own time, a drop that swells, falls and splashes, heard as a small
plink (a water footstep played far higher; a recording of a real drip would be better). Seen in a dug
gallery. The trader sells a diamond for 150 coin (a tenth trade, key 0; the server as deployed has nine and
will refuse it until it is deployed again).

**Several at once, measured** (2027-01-01). Four real clients on one local server of the square, two of
them laying bricks on the one pile (`build2.gd` in the scratchpad): each saw the other's blocks as they went
down and both ended with the same 137 built samples. The client at 1920x1080 drew 47 frames a second with the
other three and a fifth copy of the game all on this one Mac, so that number is a floor and not a measure.
The server alone (`how_many_can_play`, 600 steps, the machine busy): 2 people digging 1.8 ms a step (8 at
99%), 4 2.4 (11), 8 3.4 (18), 16 6.2 (23), of 16.7; 16 walking 0.7; 23 kB a second each at 16 digging.
A steep bank of earth (too steep to walk, not a wall) is scrambled up with Space held now (`Body::faced`
looks at the knee too): somebody in the pit they dug could not get out. A server rule: not deployed.

**The path by hand, and out of one's own pit** (2027-01-01; a server rule, not deployed). Earth that has
slumped lies at 40 degrees and a little over, which was the steepest that could be walked: whoever dug a wide
pit could not walk out of it. `WALKABLE` is 45 degrees now. With that, steps 9 to 12 of "Next" were played
by the keys and the mouse alone (`hand.gd` in the scratchpad; it is told where the seam is, as a player reads
it off "Below"): 36 units on foot to the seam, 15 down with the pick in 19 s for 8 coal and 5 bronze, a bronze
pick made there, a heading driven to Mining 6 in under three minutes, out by the way it cut (a pick aimed at
the face cuts a way that climbs; aimed at its foot, one that dives), 47 units to the trader, ore sold. Step
13 was not: 25 coin in the purse and two diamonds are 300, or a walk of 1.8 km to where they lie. Seen on the
way: a heading that dives goes out through the bottom of the world and the body is put back on top.
"Hold Space to climb" is no longer said to somebody with the pick at work.

**Small life and the air under ground** (2027-01-01; shipped in voxel-20270101.1925; the client alone). Fireflies at dusk and by
night in fair weather (`terrain_life.gd` `_night`, 56 of them, each with its own time of flashing:
`terrain_firefly.gdshader`); moths round a lamp carried in the open after dark; dust on the air under ground
seen in the lamp (`_cave_dust`: fine dust, flecks, a puff where the pick strikes, brown in earth and pale in
rock); glow-worms on the roofs of caves long undisturbed (in `terrain_pbr.gdshader` with the lichen). A frame
at night in the country, sync off: 8.97 ms with the fireflies and 9.01 without, so nothing that can be
measured. Not yet looked at: the moths and the glow-worms in a picture. Thought of and not made: dragonflies
over water by day, fish rising on still water, bats at a cave's mouth at dusk, frogs by night (a recording
is wanted), shooting stars, mist lying in hollows at dawn, embers and smoke from a fire, footprints.

**The whole of "Next" by hand** (2027-01-01). All thirteen steps were played in the country by the keys and
the mouse, to "Made a diamond pick" (`hand.gd` in the scratchpad; its only help is being told where bronze is
felt, as "Below" tells a player, and being stood by the first tree): ten shafts sunk on the seam with the
pick, each 19 down and left in 13 s by Space and W at its wall, to Mining 6 with ore worth 225 coin; 79 units
on foot to the trader; bronze and coal sold, two diamonds bought at 100 coin each (key 0), and the pick made
(=). What it took to get there: slumped earth walkable, banks scrambled, the trader's diamonds, and a player
who looks up to dig their way up (the way a pick cuts follows the eye: down at the face it dives for ever).
A window that loses the pointer lets the mouse button go, which is how three runs stopped digging.

**Trees grow again** (2027-01-01; shipped in voxel-20270101.1925; the server's rule, and the client's alone). A tree down three
days of the world's clock (an hour) stands as it did, once nobody is within two columns of it (alone: 70 units)
to see it come: `Server::regrow` every ten seconds (`regrow_ticks`, `regrow_clear`; told as `Felled(id, 0)`,
which a client of the release before would draw as nothing), `terrain_trees.gd` `regrow`. When each fell is not
saved: a tree down before the server started is counted from its start. No sapling is drawn between. Caves
falling in is proposed and not made: only diggings nobody has been near for about a week, from the deep end,
never near built blocks or where timber props stand, the seams coming back with the fill.

**Old diggings fall in** (2027-01-01; shipped in voxel-20270101.1925; the server's rule, in a country kept by region). A region
nobody is near, in which nothing has been done for a week (`Server::cave_secs`, by the age of its file), has
its chunks under the ground put back as the land made them, seams and all (`Server::cave_in`, a region a
minute at most, each looked over once a day): but not a chunk with brick or timber in it nor any beside one
(a prop holds a working open), nor one within 2 units of the surface (a shaft's mouth stays a pit, which may
be 16 deep). Anybody who comes near later is sent each fallen chunk as made (`fallen`), for a client keeps
what it saw dug: the test has a player see a digging, go 3000 off, and come back after it fell to the server's ground (the test's player, not the game's own window). It is all at once and
unseen, not little by little; playing alone nothing falls in. Test `old_diggings_fall_in_but_not_a_propped_one`.

**Water finds its level** (2027-01-01; shipped in voxel-20270101.1925; the client alone). Ground dug away beside a lake or river,
lower than its surface, is let in to (`terrain::flood`: from where the land made the water, square by square
through whatever is open 0.3 under its level, 24 units at most), so a pit cut into a bank fills to the river's
level instead of the sheet ending in the air over it. The game asks again for the water of the nine columns
about each dig, a third of a second after and once more 2.5 s on when loose ground has slumped, and for each
watery column as it comes (`_water_finds_its_level`, `TerrainWorld.water_again`: 3.9 ms a column, one a
twentieth of a second at most). Alone, the body swims in it and the eye is under it (`flooded`). The server knows it too (`Server::let_in`, by column, worked out again at most twice a second after ground near
changes, never for a column with no water near: `flood::any_near`), and so does what a joined client foresees;
and a body in a pit cut through to a river swims as the server has it, and stands dry in one with the bank left (test `a_pit_cut_through_to_the_river_is_swum_in`, added after the release). Tests `water_is_let_in_to_what_is_dug_beside_it`
(nor does it come through a bank left standing). Not done: it
is a sheet, so it neither runs down a slope nor drains the lake, nor enters a tunnel whose mouth is wholly
under the surface; the sea is one sheet at its level everywhere as before. Dragonflies over shallow water by
day (`terrain_life.gd` `_over_water`, ten of them) are seen in a picture: at 6 units a fleck ten dots across, as a real one is; their wings were toned down after.

**Shipped** (2027-01-01, 19:30): commit `4422dfa2` on `main`, the server on Coolify at it (image scanned: 422
findings, none with a fix), release `voxel-20270101.1925` for the Mac (signed, notarised) and Windows. A
client of this commit joined the live server as a guest and played (12 recipes, the diamond pick among the
things to make). A client of the release before would draw a tree grown again as nothing: it needs this one.

**After the release** (2027-01-01; not shipped; the client alone). Mist lies in the low ground at dawn, and a
little at dusk (the environment's height fog under the lowest ground within 80 units, `HOLLOW_MIST`): near
ground clear, trunks far off veiled. Grass walked through lies flat for ten minutes, springing back over the
last two (`_tread`: a mark each half unit anybody on the ground goes, ours and other players' within 60,
drawn into a 128-unit map about the player that the grass shader lays blades down by, `trodden_map`): a frame
14.2 ms walking against 14.0 standing. Each player sees the trails made while they were near; they are not
sent, so who comes later sees none.

**What to do next** (2027-01-01; after the release, in the game only: no change to the server). Top left, the
first thing not yet done of thirteen (`TODO`, `_todo`): dig, lay ten blocks, fell a tree, saw timber, carry
20 rock, cut bricks, a stone pick, a stone axe, find bronze and coal, a bronze pick, sell ore to the trader,
Mining 6, a diamond pick. Each is done or not by what the kit and the bag already say (skills, what is known,
what was ever made: `kit()` gives `ever` for each recipe and `done` for each skill now), so it is kept with
them and is the same alone and joined; how it is done is said under it, with a bar where it is a matter of
how much, and "Done" said large as each is. Made things have pictures of their own (pick, axe, saw, mould).
Seen in pictures; the list is not yet played through past the second.

**Shipped** (2027-01-01): `main` and the server at `85c99ef1` (protocol 8; the image scanned, nothing with a
fix), and release `voxel-20270101.0745` for Mac (notarised) and Windows. A guest joined the live server from
this build. Earlier releases cannot join.

**Talking, and who is here** (2027-01-01; protocol 8). Enter opens a line to type on
in a joined world (`chat_box`, a `LineEdit`; nobody walks or digs on its letters), Enter sends, Esc puts it
away. It goes up as `FromClient::Talk` a few times over with a number (the server takes each number once, and
no more than a line in half a second from anybody), and comes down to everybody in as `Frame::Said` on the
stream that is not lost, the one who said it included. What was said is listed bottom left for 14 seconds
(all of it while the line is open), and stands over the speaker's name for 7. Top right, who is in the world
and how far off. Tested on the server over a link losing three packets in ten (`what_is_said_is_read_by_everybody`)
and with two real games against a local server: each read the other's line, and the picture shows it over
the speaker's head. The bottom of the screen is framed now: health and wind, pictured squares for what is
carried (a bar for how much is left in a tool), a legend of keys going about (Build, Make, Map, Clothes), the
hour and place.

**Skills, more to make, and a making window worth the name** (2027-01-01; protocol 8). `terrain::craft`: four skills, each so much done (`Kit::skill`, kept and sent with the kit, 29 bytes now;
older kits read by their length) and so a level (`level_of`: 40 done for the first, 8,400 for the twentieth and
last). Mining rises with every blow of the pick and digs 2.5% quicker a level; woodcutting with every blow at a
tree, 2% fewer blows a level; building with every block laid, each block taking 2% less a level (`spares`,
given back by the server's `tool` and the game's `carried`); crafting with everything made, 5% more of it a
level (`yields`). Some recipes want a level (`Recipe::skill`, `Why::Skill`). Seven things are made now (a stone
pick, a quarter quicker; a diamond pick, three times as quick, wanting Mining 6; a saw) and twelve recipes
(sawn timber, 14 from two wood with a saw and Woodcutting 2; dressed stone, 10 bricks from four rock at
Crafting 3). The making window (Tab, which lets the mouse go) has a row for each with its picture, pressed
with the mouse or by its key (1 to 9, 0, -, =), and beside it the skills with their levels and bars and what
is known. A skill being worked at shows over the clock for a few seconds, and a level made is said large.
Tested (`skills_come_by_doing_and_make_the_work_lighter`; on the server with two players,
`who_digs_is_the_better_at_it_and_what_is_built_falls_when_it_is_cut_from_under`) and played in a window
(dug, laid, opened the window, clicked earth bricks: 8 more bricks). Not done: every tool's row shows a pick;
skills do nothing for ore found or for health.

**The build bar** (2027-01-01). Build mode is one bar of pictured slots along the bottom (`SLOTS`,
`TerrainHud._modes`): 1 pick, 2 brick, 3 timber, 4 soil, 5 rock, 6 sand (each shown by its own texture, with
how many there are, counting what the soil and wood carried would make), 7 flatten, 8 smooth. A number or a
click on one (mouse let go) takes it in hand, and takes up build mode; the left button uses it, the right
button (Option and a click) always digs, a block's worth with a material in hand, so what is laid wrong is
taken out. Timber is sawn from wood as it is laid, as bricks are pressed. The block to be laid is shown as
a faint solid block as well as its edges. By the crosshair: what would be struck, and a ring filling as hard
ground is worked (in place of "Hard going"). Out of build mode there is one button, Build. Q, Z, E, 0 and -
still work. Driven in a window by keys and buttons and seen in pictures.

**What is built must be held up** (2027-01-01; protocol 8). `terrain::support`:
after a dig that touches anything built, what is built within 8 units is gone through sample by sample. A
built sample on or against natural ground is held, what is over a held one is held, each step sideways or
down costs one of `SPAN` (6: three units of overhang, a floor six across), and what nothing reaches comes down
as half as much loose soil where it lands (`World::fall`; `Op::fall`, `FALL`, from the server's `tool` and the
game's own dig). The sides and bottom of the box count as holding, so a long wall comes down stretch by
stretch as it is cut. Natural ground is not asked the same. The castle's keep is seven across now, its roof
within the span. Tested (`support::tests`) and seen: a castle's wall cut along its foot lost that stretch and
kept the rest. The look is 8 units to each side, 4 under and 12 over the dig, read a chunk at a time: 0.09 ms
in the test (it was 15 ms a dig when it asked for every sample by itself).

**Laying bricks in one step, and the castle from the server** (2026-12-31, late). The owner was playing joined
to the server all along, where the castle was refused and nobody had a mould. Now: E (Lay) takes bricks in
hand; laying with none left presses soil into more as it goes (`EARTH_BRICKS`, alone and through the server);
everybody always has a mould and it does not wear; a line over the buttons says what a click does
(`hud.hint`). The castle's plan is `terrain::castle` (tested), the game alone lays it from
`TerrainWorld.castle_plan`, and joined the game asks with one step of `key::CASTLE` and the server lays it
(`Server::castle`, `raise`: 12 blocks a step, one castle rising at a time, not on anybody nor on the
trader's ground). Seen through the real game joined to a server on this machine. Nothing stops anybody
asking for castle after castle.

**Shipped** (2026-12-31, 22:28 UTC). `0cbafd1f` is GitHub's main, the server at voxel.apps.fintonlabs.com:7777
(protocol 7; its image scanned with nothing that has a fix) and the release `voxel-20261231.2226` (Mac signed
and notarised, Windows unsigned). A guest joined it from the game and reached play with seven recipes. The
release before it cannot join.

**Going about, and building** (2026-12-31). Two modes (`building`), shown as buttons over the bag
(`TerrainHud._modes`): Normal, in which a click does nothing to the ground and no pick is in hand, and Build (B),
in which the left button uses the tool chosen: the pick, or Lay (E), Flatten (Q), Smooth (Z), each a toggle that
goes back to the pick. Right click, or Option and a click, still lays whatever the tool. With the mouse let go
(Esc) the buttons are pressed with it (`hud.button_at`, `_hud_button`). The ground a click would change is lit
as a ring as wide as the tool reaches (`_aim`, the ground shader's `aim`, level for flatten); blocks keep their
drawn edges. Boulders are thrown with J now. One function says what is being done (`_doing`), for the game
alone and for the keys sent to a server. Driven in a window by key and by button and seen in pictures; the game
begins in Normal.

**A mould** (2026-12-31). A fourth made thing, the brick mould (`craft::BRICK_MOULD`: 2 wood, by whoever knows
brick making, good for forty pressings), and a recipe may want a made thing to hand (`Recipe::with`,
`Why::Wants`), wearing it: earth bricks want the mould. A kit is two bytes longer; one kept with three things
is still read (`Kit::from_bytes`). Only bricks have a mould so far.

**Earth bricks, and in the air** (2026-12-31). A sixth recipe, at the end of `craft::RECIPES` (its place
travels): 4 of soil makes 4 bricks, for whoever knows brick making (`EARTHWORK`, the fifth thing known), which
comes of carrying 60 of soil: more than the 40 anybody begins with, so of digging. They are the bricks cut
from rock, drawn the same. In the air a figure is as somebody leaping (`TerrainFigure.LEAP`, "jump-running"
held near its middle and played slowly; the library's "Jump" holds the arms straight out to the sides), and
after 1.1 s of it falling ("freefall"). Seen in a row of stills, not in a run. The server that is deployed
knows five recipes.

**More clips** (2026-12-31). `models/people/moves_2.res`: 75 of Mesh2Motion's CC0 clips, carried over to the
mannequin by `tools/make_moves_2.gd` (thirty times a second, each bone turned from its own rest as far as theirs
is from its: the two skeletons share names but not quite a rest). `EMOTES` is now 54 (H for a page of nine, H
again for the next, then a number), each with a byte of its own in the input and in what others are told. At a
walk, going backwards or sideways plays its own stride, and climbing its own clip. Not looked at in motion:
whether each emote marked as going on loops without a jerk, and the sideways stride's direction.

**How people move, and emotes** (2026-12-31). A jump is the spring, the hold in the air and the landing (the
landing at a run too, shorter); walk, jog and sprint each hold a little past where they were taken up; the body
leans into a bend and tips with a start or a stop (`terrain_figure.gd` `_lean`). H and a number does one of
seven things to be seen (`EMOTES`: nod, shake head, talk, fold arms, dance, sit, lie down; all clips of the
library already here), ended by moving off, and told to the others in the top of the input's brush byte and of
each other's flags byte. A new figure stands in its clip from its first frame (no arms-out frame). The first
screen draws its figure at twice the screen's dots under three lights and goes close for the face. Nothing is
dug, heaped or built round the trader's post from four units under the turf up (`terrain::craft::kept`;
deeper a tunnel passes). Not tried: emotes between two live clients by eye; feet still slide a little on slopes
(no foot placing); no wave, clap or bow (the library has none).

**Seen**: line-ups near and far, the first screen at 1280x720, nine of them stood and walking on the moor at
midday beside the first-person arm. `check_terrain.gd` 0 failed, `check_together.sh` all as it should be.
**Not right yet**: a figure is 35,000 to 70,000 triangles (the old were about 40,000) and nothing has timed a
crowd of them; skin has no normal map, and some face shapes are slight (`f6` moves 3 mm); the arm seen through your own
eyes is thin and its hand not well on the handle; hems cross trousers in a long stride. The two files are 30 MB
each, their pictures kept inside them (`gltf/embedded_image_handling=2`). Windows untried. The dev build still
cannot join the live server (protocol 7 against its 6).

## Mining, the bag and how the player is (2026-12-29)

**Seams.** Five more materials lie in the rock (`terrain::demo`: coal 4, bronze 5, silver 6, gold 7, diamond 8,
`NAMES`, `WORTH` in coin a unit: 1, 3, 8, 20, 60). `demo::ore` puts them there: each of the first four is a bed
about a unit or two thick that follows the lie of the land at its own depth (coal about 9 under the surface,
bronze 16, silver 24, gold 32), wandering up and down, there in a third or less of the country and pinched along
its length; diamonds are small pockets under height 9, far down. About 2% of the rock in all (a test counts it:
each rarer than the last). The cave cuts the coal and the bronze, so both show in its walls. The ground's digest
changed with this, so worlds saved before are refused.

**How they are drawn.** The mesher gives each vertex how much of each ore the rock round it is (`Mesh::ores`),
which goes to the ground's shader as a channel of its own (`CUSTOM0`: coal, bronze, silver, gold; diamond rides
beside the roof cover in `UV.y`). The shader draws coal as black beds with stone partings, bronze as green stain
with brown metal in threads, silver and gold as bright metallic threads and knots, diamond as single bright
stones in darkened blue rock. Under 4 they are still rock to walk on, slump (they do not) and sound.

**The bag.** `terrain::bag`: what somebody carries of each material in cubic units. A change to the ground is
measured before and after (`World::tally`), and what came out goes into the bag, what went in comes out of it
(`bag::carry`). Nobody builds with what they have not got; everybody starts with 40 of soil. Alone the extension
keeps it (`TerrainWorld.bag`, `bag_add`); in a world a server keeps, the server does, per player, and tells each
their own in every state (18 bytes); `voxel-server --free` lets everybody build with anything. It is not saved:
somebody who leaves comes back with a new bag (there are no accounts yet to keep it by). Keys 1 to 9 choose what
to build with, ore too.

**The HUD** (`godot/scripts/terrain_hud.gd`): a compass strip at the top (north is -z; others in the world are
marks under it), health and wind for running at bottom left with air when the head is under water, the hour,
weather and where one is at bottom right, the bag along the bottom with what it is worth. The long line of
numbers and keys is now behind F1.

**Health** is the player's own for now (the server knows nothing of it, so online nobody falls for good):
a landing faster than 9.5 units a second hurts, a breath lasts 22 seconds, fallout hurts out in the open and
not under a roof, running uses wind (none left: no running). It mends after six seconds unhurt. At nothing the
picture goes dark and they wake where the game starts.

**A pick** is in the right hand while the body digs (`TerrainFigure`, made of plain shapes), and others in a
shared world swing when a change is made within their reach. E fills and Z smooths, for trackpads.

`voxel-server --most N` lets more than 32 in (each is shown the nearest 31).

## Trees and wood (2026-12-29)

The country has woods. Where every tree stands is the land's own (`Land::trees`, by column, the same on every
machine: `Land::wooded` lays woods in stretches of the low country with thickets and clearings in them, thinning
up the hills, none on rock, sand or in water; firs on the higher and colder ground, broad-leaved trees below,
mixed where they meet; sizes from saplings to a few great ones). `TerrainWorld.stream` gives a column's trees
with its ground and `scripts/terrain_trees.gd` draws them: three shapes of broad-leaved tree and two of fir are
grown in code (trunk, limbs and boughs as bent tubes of photographed bark; leaves as sprays cut from Poly Haven's
scans, `tools/make_tree_cards.gd`), about 1,500-1,700 triangles each, turned and sized tree by tree. Within 48
units a tree is whole; beyond, a post and a few dozen sprays (80-260 triangles); past the ring of held ground
the far country is tinted where the woods are. Shadows are thrown by plain flakes (`_flakes`), not by the leaves:
cut-out leaves in the shadow pass cost 60 ms a frame in a wood, the flakes under 1. Leaves are lit by their own
`light()`: lit in front, glowing with what comes through from behind, green under the canopy.

**What they cost, and the floor of a wood (2026-12-29, later).** Every picture a tree is drawn with must be
imported with mipmaps and compressed for the card (`mipmaps/generate=true`, `compress/mode=2` in its `.import`,
as the ground's are): the leaf and bark pictures were not, and every leaf drawn small read the whole picture,
which was three quarters of what the woods cost (6.5 ms of a 21.8 ms frame at 720p; 1.5 with them) and why
crowns looked blotched. A new picture copied in gets Godot's defaults, which are neither: set them. Past 112
units a tree is a third of the sprays, each bigger (`plainer`), far leaves are one-sided, and the flakes that
throw a shadow are a quarter as many past 56 units and none past where shadows end. The game keeps a canopy
map (`terrain_demo.gd` `_tend_canopy`: `TerrainWorld.canopy` splats every standing tree's crown into a picture
384 units across round the player, a dot a unit, made again when trees come, go or are felled or the player has
walked 48 units; the global uniforms `canopy_map` and `canopy_at`, read through `terrain_canopy.gdshaderinc`).
Under the crowns the ground shader lays leaf litter in place of turf (Poly Haven's Forest Leaves 02, dulled
from its autumn colours) and lets in less of the sky's light, and the grass shader shrinks most tufts away.
What grows there knows the shade too (`_scatter_plants` is given the crowns over its column and those round
it, `TerrainTrees.crowns_near`): ferns three times as thick under trees and bushes twice, sorrel and dandelions
an eighth. Leaves come down under the crowns (`leaf_fall`, GPU particles whose shader
`terrain_leaffall.gdshader` starts each only where the canopy map says a crown is; a few in still air, many in
a wind), each a leaf shape cut in `terrain_leaffall_leaf.gdshader`. Broad-leaved trees are of two greens, the
darker and bluer in stands of its own (`_draw` puts which in the instance's custom blue), and footsteps on turf
under a crown are those of earth.

**A correction to the sizes below (2026-12-30).** Everything in the next four paragraphs that says "2880x1620",
"4.7 million dots", "Retina" or "25 million dots" is wrong about the size, though right about the times. The
viewport texture's `get_size()` answers in the stretched canvas's units (the project's canvas is 1280x720),
so it read 1.5 times too big each way in a 1920x1080 window and 2.25 times on the whole screen; a saved
picture shows the truth. A 1920x1080 window is 1920x1080 dots (2.07 million), and the whole of this screen
2880x1740 (5 million). So, put right: **drawn in full at 1920x1080 the game takes 23.7 ms at noon (42 frames a
second)**; it holds 60 drawn at about 0.64 of that each way, which is 1229x691, sharpened up to the window;
on the whole screen it holds 60 at about 0.4 (1150x700). About 10 ms of a frame does not depend on size and
about 6.7 ms is paid per million dots. The governor now counts the window's own dots (`_gov_dots`): it starts
at about 0.85 million and may go as low as 0.6 million. The bench prints the size truly drawn.

And the "floor" spoken of below (the machine "drawing nothing at all" in 4 to 8 ms) is no cost of drawing: with
the screen's sync off this machine still shows no more than 120 frames a second, so no frame reads under 8.33
ms whatever is in it (the game deleted and 3D turned off: 8.33). Nothing under that can be measured by
hiding things, and the tables of what an empty frame costs were tables of that cap. What can be said: at a
quarter size the whole game is 9.4 ms, at half 13.4, at 0.667 15.7 and in full at 1920x1080 23.7.

What the 23.7 ms at 1920x1080 is made of, taking things away one after another in one run (2026-12-30): trees
2.4, grass 1.2, plants 1.6, the sun's shadows 1.3, far ground 0.8, water 0.3, the near ground's material
2.8 to 4.7 (its photographs 0.6 of that, its noise 0.4, its maps 0.2; the rest not found), the ground as bare
lit triangles 0.9, glow 1.3, FXAA 1.0, and the rest at or under the cap. No one thing would give 60 at that
size. The ground's noise is now read from a picture of random dots (`noise_map`: one reading for four
hashes, some two dozen times a dot) and glow is scaled up plainly, about 0.4 ms each. To find a shader's
cost, give it a `uniform int probe` and switch parts off within one run: runs differ by half a millisecond.

Later that day. The sky's air and cloud are worked out at half size each way (`use_half_res_pass`; the sun,
stars and moon still at full): a frame that is all sky cost 1.3 ms of sky and now 0.7. To time what sits
under the screen's cap, hide the scene and draw at `scaling_3d_scale = 2.0`: four times the dots lift sky and
finish above 8.33 ms. Broad-leaved trunks wear a furrowed bark (ambientCG `Bark012`, darkened in its furrows
by its own occlusion picture) in place of the mossy one that read as blotched plaster. And the pictures of
the plant, rock and pick models had been imported with no mipmaps and no compression, their `.import` files
not kept in git: they have both now, and `godot/.gitignore` keeps every texture's `.import`, so a fresh
clone draws what this machine does (it did not before for the trees' pictures either). No change to the
frame's time here; less shimmer on ferns far off.

**The game is drawn by Godot's Mobile renderer (2026-12-30).** `renderer/rendering_method="mobile"` in
`project.godot`; `--rendering-method forward_plus` on the command line still gives the old one, and every
difference is behind `lite` in `terrain_demo.gd`. It draws the same noon at 1920x1080 in full in 15 ms where
Forward+ took 23.3. As played: a 1920x1080 window is drawn in full (scale 1.00, no sharpening up): 62 frames
a second standing, 69.5 crossing country, 99% of frames under 21.8 ms, none of 556 over 33. The whole
2880x1740 screen settles at 0.60 (1722x1040, where Forward+ managed 1024x619): 60 standing, 64 crossing
country, none of 510 over 33. What Mobile lacks and what stands in for it:

- No volume for mist. The mist is plain haze, thicker while it lies and bright toward the sun (`LOW_MIST`,
  `fog_sun_scatter`). Forward+'s volume is itself full of light, so where it would have been (`air_lit`: low
  sun, night, weather) the exposure is raised to match: 1.65 at a clear noon (Mobile shows the same scene
  about 0.6 times as bright) up to 3.1, fitted to Forward+'s picture at five hours of the day. Dawn, golden
  hour, night, rain, fallout and the ethereal were compared side by side and are close; Forward+'s misty
  dawn has more glow in the air, and its ethereal is bluer.
- Rain is not stopped by the ground over a cave, so none falls while the player is under a roof. Seen so in a
  dug chamber in rain, lamp lit.
- It keeps its picture in ten bits a colour. A night lifted far past what a screen shows has no bands worth
  the name; a first reading that it had was distant trunks in rows.

Looked at since: under water (clearer than Forward+'s murk, and sound), a lightning stroke in a night storm
(as it should be), the whole screen as played (sharp at 0.59), and a crown from underneath. Haze over
distance was added for depth across the water (`FAR_HAZE`). A stormy night between strokes was black on the screen (under Forward+ as much: measured the same), so with
neither sun nor moon the sky's own light is made more of (`EYE_OPENS`, `_light_air`): the land can be made
out and the cloud seen. Under a moon the land takes more of the sky's light too (`EYE_MOON`, through `_fill`; the sky itself
is left dark: raised with the rest it turned a moonlit night to dusk): a little, seen in the meadow's grass. It must be the light that is raised and not the exposure: at an exposure of 8 the
ten bits show as bands of colour across the sky. The lamp on ore thirty metres down was looked at under both renderers (2026-12-30: a shaft and a gallery
dug, and the ground shader's `ore_show` putting gold, bronze and coal in all the rock, since a seam is rare):
the same picture, gold and bronze catching the lamp as metal. Credits have a page of their own (F2,
`CREDITS_PAGE`), which also names "Water Wading" by Motion_S, a CC BY recording the wading steps use that
the old line in the help left out. Pictures shrunk by `sips` show fine upright stripes in dark places that are
not in the picture: judge darks from a crop at full size.

**Great trees (2026-12-30).** A wood was all young trees of 6 to 9 units: a tree's size only scaled the one
grown shape, so a bigger tree was the same tree with bigger leaves. Now one tree in eight or so is a giant
(`land.rs` `trees`: size up to 2.2, where 1.45 was the most), and a broad-leaved tree of size 1.12 or more
is drawn from a shape of its own (`terrain_trees.gd` `GRAND`: grown 1.7 times the size with more limbs,
boughs and sprays of the same leaves, and drawn that much smaller to fit its size). 67.6 frames a second
crossing country at 1920x1080 in full, as before. Firs still scale as they did.

**Every timing above was taken on a busy machine (found 2026-12-30).** Counting frames that miss the screen's
sync while standing still gave about 100 in 1,800 whatever the drawing size, and whether the hour moved or
not: and an empty scene (one camera, nothing else) gives 113 in 1,800 the same, 301 over 12 ms with sync
off, worst 37 ms. The Mac was running a browser, a music workstation and more beside (load average 6 to 7,
its window server at half a core). So late frames counted here are the machine's, not the game's, and the
frame times written down in this file are ceilings: on a machine left to the game they will be lower.
`bench_terrain.gd` prints the load beside its numbers; a count of late frames means nothing without an
empty scene's count taken at the same time (the game's own script is half a millisecond a frame, and of 96
late frames 84 had nothing of the game's in them).

**The game's own hitches, found by timing each part of its script a frame at a time (2026-12-30).** Half a
millisecond is the usual frame, but walking for 40 s the worst were 14 ms landing a chunk's plants, 17 ms
tending the grass and 9.5 ms meshing, and those are the game's, busy machine or not. Each had its own cause:
- Plants: the rocks among them were read back one by one from the MultiMesh (`get_instance_transform`, a
  question to the renderer each); they are read from the list that made it. 14 ms to 0.8.
- Grass: a chunk's one list of tufts was given a new shape of blade as the player came and went, and the
  engine fetched every tuft back from the card to find its bounds again. Each chunk now has the same tufts
  three times over, one list for each shape, shown at its distance by the engine (`_plant`; the lists are
  small, it is the blades that are many), with its bounds said once. 17 ms to 3.
- Meshing: crossing into a new chunk brings some 56 to make, and the 6 ms a frame given to them was a string
  of late frames. Now a chunk a frame, every third frame left to what grows, and the 6 ms only past
  `MESH_RUSH` waiting (a new place, a long fall); grass and plants begin, and plants land, only in a frame
  that has done little else (`_spare`). 9.5 ms to 3.
- `TerrainWorld.mesh` handed its six lists to the engine an element at a time; it hands them over whole.
No part is now over 3.1 ms in 2,400 frames walking. Crossing country, same busy machine: 1920x1080 in full
66.4 fps, 99% of frames under 18.0 ms and the worst 19.2 (before: 22.1 and 23 or more); the whole screen
62.8 fps at 0.58, 99% under 19.0, worst 20.2 (before: 20.6 and 23.2). **Crowns have a lit side and a shaded one (2026-12-30).** A spray of leaves is given the roundness of its
crown to be lit by, but the engine turns the back of a two-sided picture to face the eye, so half the sprays of
every crown were lit as if on its far side and a tree came out one even green. The leaf shader turns it back
(`terrain_tree_leaves.gdshaderinc`, `FRONT_FACING`): tops and sunward sides bright, undersides and far sides
dark.

**A meadow, not a lawn (2026-12-30).** The grass shader reads the noise picture by where a tuft stands
(`terrain_grass.gdshader`): taller stands and shorter over some 9 m, greener stretches and drier over some
37 m. Flowers were tried as blooms on
the seed stalks and taken out again: a stalk has one joint to widen, and a bloom came out a pale spear as
tall as the grass. Flowers want a model of their own, scattered as the plants are. They have one now: `_make_flower` makes
four (daisy, buttercup, knapweed, poppy: stems, a leaf, petals round a middle, half a metre and more so the
heads clear the grass), the last of `PLANTS` (`WILD`), scattered as the others in the open and in drifts,
nodding in the grass's wind (`terrain_flower.gdshader`). Seen: all four, stood before the camera (white, yellow, violet, red), and about a thousand
standing round the start. Their colours are given as they look on a screen and turned to light's own in the
shader: given raw they were all washed to white in the sun. Dawn was set beside Forward+'s again with them in
(2026-12-30): the two are close, the Mobile one a little darker in the shade under the trees. 68.2 fps crossing country at 1920x1080. No cost that shows: 65.2 fps crossing country at 1920x1080, 99% of frames under 18.3 ms.

**The whole screen, part by part (2026-12-30; medians over 240 frames, which the busy machine hardly moves:
the same to 0.1 ms run after run).** At 2880x1740 drawn at 0.60: 15.9 ms a frame, at 0.70 18.3. Of that the
sharpening up (MetalFX spatial) is 1.9 ms over plain stretching, and worth it: stretched at 0.70, which costs
the same as sharpened at 0.60, is plainly the softer picture. The finish (corners, grain) was a sheet over
every dot of the screen and 0.85 ms; under the Mobile renderer it is now a sheet over the 3D view, drawn at
the view's size (`terrain_finish_3d.gdshader`, written at twice its value since that renderer keeps its
picture at half brightness; middle and corners measure as before). 15.1 ms at 0.60, 17.5 at 0.70. The rest
of what is on the screen (bars, compass, words) is 0.2 ms. Crossing country on the whole screen: 65.9 fps
at 0.58, 99% of frames under 18.1 ms, worst 19.7 (before: 62.8, 19.0, 20.2).

**What of a frame is the dots, and the sun's shadows (2026-12-30).** At 1920x1080 a 14 ms frame is about
7 ms that shrinks with the size drawn and 7 that does not (7.2 ms at a quarter size; some 4 of that is there
with the whole scene hidden). Settings tried one at a time, twice over, by the median: the sun's near and far
shadows not blended into one another saves 0.5 ms and no seam was found at noon or the golden hour, so under
Mobile they are not (`directional_shadow_blend_splits`); softer edges from fewer samples (very low) saves
0.4 more and shows as dots along every shadow's edge, so it stays at low; medium costs a millisecond more;
debanding is nothing either way. Crossing country after: 71.1 fps at 1920x1080 in full, 99% of frames under
17.3 ms; the whole screen 64.2 fps drawn at 0.62 (1787x1079), 99% under 18.7.
Of the trees' 2.3 ms, 1.6 is the whole trees within 48 m (the plain ones beyond, the plainer and all that
throw the shadows are 0.1 to 0.3 each), and nearly all of that is dots, not corners. Leaves that take no
shadows would give back 0.25 ms of it and lose a tree standing in another's shade: left as it is.

**The bench carries its own control (2026-12-30).** After the run across country it measures again with
nothing of the world drawn and the game's script stopped, and says how far the slow frames stand from the usual
one in each. On this Mac as busy as it has been all through: nothing drawn, half of frames under 3.8 ms and
99% under 19.2, worst 22.3 (the whole screen: 5.7, 14.8, 27.5); the game running, 14.0 and 18.3, worst 19.1
(15.7, 19.2, 21.1). An empty frame is thrown 9 to 15 ms late by the machine and the game's frames 4: the
spread in the game's numbers is the machine's and not the game's. It also gives the quickest tenth of the
running frames as an estimate of an undisturbed machine: 12.1 ms (82 fps) at 1920x1080 in full, 14.3 ms
(70 fps) on the whole screen at 0.62. An estimate, not a measurement: only a run with nothing else open is that.

**A clean run at last (2026-12-30, the browser, the music workstation and the rest paused for it; the
machine by itself then throws a frame 1 ms late, not 9 to 15).** Crossing country, as played:
- 1920x1080 in full: 76.9 fps, half of frames under 12.4 ms, 99% under 16.9, the worst 17.6. Every frame
  inside a 60th of a second but the last in a hundred.
- The whole screen (2880x1740): 85.2 fps, half under 11.7 ms, 99% under 14.0, worst 15.7, drawn at 0.52
  (1507x910). It was drawn that small because the governor had gone down on the late frames of the first
  minute's loading and was waiting out its minute before going back up, with 25 frames a second in hand.
  So it no longer judges by frames while a pile of ground is being made, and far clear of 60 (over 70) it
  goes up at once. Its own clean run: the governor took the whole screen up to 0.64 (1830x1106, more dots than 1920x1080)
  and held 62.5 fps there, half of frames under 16.1 ms, 99% under 19.1, worst 21.3. So on this Mac the whole
  screen is 85 frames a second at 0.52 or 62 at 0.64, about 6.8 ms for each million dots drawn and sharpened
  up; the governor spends what is over 60 on sharpness, as it was made to.
- That left nothing in hand at 0.64 (16.1 ms of a frame's 16.7), and the governor went back to try the size
  that had just failed every minute, stumbling there each time. Now a size that proves too much straight
  after a step up to it is left alone twice as long each time, to ten minutes (`gov_hold`): the game settles
  a step under what the machine can just hold. Five minutes on the whole screen with the screen's sync on,
  walking and turning, the machine busy again: up to 0.65, down, and settled at 0.55 and then 0.50, with 232
  of 15,169 frames late (1.5%; an empty scene on this machine as busy had 6%).
- **CORRECTION to everything below about "late frames" (2026-12-30, evening): they were mostly not
  missed frames.** Those counts were of gaps over 20 ms between one frame's start and the next, by the clock.
  With the sync on a gap of 25 ms followed by one of 8 is two frames in two beats of the screen: the main
  thread was let run a little late (a busy machine) and nothing was missed. The engine's own frame time,
  which the governor goes by, is smoothed to whole beats and never saw them (20 s of it: 0 to 2 late of
  1,200 while the clock counted 15 to 35). What is missed is told by counting: frames shown against the
  screen's beats in the same time. By that measure, five minutes across country, whole screen, sync on,
  governed, the owner's programs running:
  **the built-in screen (2880x1740): 15,272 frames in 15,300 beats, 28 missed (0.19%), none over 27 ms,
  drawn at 0.65 to 0.70** (load 3.6 to 4); **the 1920x1080 monitor at its every dot: 15,301 frames in
  15,301 beats, none missed** (load 5 to 8). An empty scene, a minute on each: 3,600 frames in 60.00 s on
  both. So the built-in screen's "jitter", and the guess that its scaled desktop caused it, were this
  mistake (and a busier hour); the five runs "43, 205, 193, 4 late" on the monitor had 1, 2, 0 and 0 gaps
  over 30 ms between them. `gov.gd` in the scratchpad prints both counts now.
  Twice more on each screen the same evening (load 3.4 to 4.4): the monitor **0 and 0 missed of 15,301**
  (three runs of three with none), at its every dot throughout; the built-in screen **16 and 30 missed
  of 15,301 (0.11%, 0.20%)**, drawn at 0.59 and at 0.65 to 0.70. What it misses there are the moments it
  tries a size up and is sent back (0.64 to 0.59, 0.70 to 0.65; the second time in one run by the
  steadiness step, 0.70 to 0.66).
- **With the sync on the governor climbs only after three clean minutes (2026-12-30, night).** On the
  built-in screen (whole screen, sync on, five minutes across country) it missed 28, 16, 30, 17 and 26
  beats of 15,300, and the runs all had one shape: it began near 0.60, climbed to 0.65-0.70 after a
  minute, stumbled there and was sent back to where it began. With the sync on, sixty a second says
  nothing of what is in hand (the engine's GPU time reads 0 under Metal), so every climb is a trial and
  a failed one is seen. Now (`CLEAN_FOR`, `gov_clean`, `gov_trial`): a bigger size is tried only after
  180 s with no beat missed, one step for each such spell; a step that misses two beats in its first
  second is taken back at once; and the steadiness rule acts on one late frame in 400 over twenty seconds
  (was 150). Runs since: **8 (two steps at once, before "one step" was added), 0 (held 0.51), 1 (0.60,
  then 0.65 held)** of 15,300; and one of 41 while the machine's load went to 22 from something else
  (nine frames over 27 ms: nothing a size drawn can answer). With the sync off nothing is changed.
  Three more with the rules as they are (load 3 to 4): **0, 1 and 1 missed of 15,301**, at 0.60 (one of
  them 0.65 from the third minute). Four runs of four at 1 or none, where it was 16 to 30.
- **Counting late frames with the sync on, on the whole screen, measures this Mac's desktop and not the game**
  (found the same day, with the owner back at the machine). An empty scene, one camera, on the whole screen
  with the sync on has 6 to 18% of its frames over 20 ms (in a window 2 to 4%), whichever of the full-screen
  kinds and sync kinds is asked for; the game drawn at 0.49 had 9 to 15% in the same hour, no more than the
  empty scene. The clean run of that test (others paused) had 8.7% and settled at 0.49, which says as little:
  paused programs' windows are still the desktop's to draw. What can be trusted is the run with the sync off
  and its control (above): 62 fps at 0.64, 85 at 0.52, and no spread of the game's own.
- **On the 1920x1080 monitor beside it the game holds 60 at the panel's every dot (2026-12-30).** That
  screen has none of the built-in one's jitter (an empty scene, whole screen, sync on: 0 of 1,800 frames
  late), so it is where steadiness can be measured with the owner's programs running. A window there is
  still made of the fine screen's dots (3840x2100, which the system shrinks to fit), and the governor took
  it for an 8-million-dot window: drawn at 0.41 to 0.46 and sharpened up to dots nobody sees, 2.8 ms a
  frame for nothing. It now knows the most worth drawing on the screen the window is on (`_gov_top`: half
  each way there) and does not sharpen on such a screen. Five minutes across country, whole screen, sync
  on, load 5 to 8: before, 0.41-0.46 with 5 of 15,272 frames late; after, **0.50 throughout (the panel's
  own 1920x1050, never sent down), 43 of 15,300 late (0.3%), one over 30 ms**. With the sync off the
  same picture takes 14.7 to 15.0 ms (0.46: 13.3 to 13.9).
- **Sixty on average is not steady, and the governor now goes by late frames too.** Two more of those
  five-minute runs on the monitor had 205 and 193 of 15,300 frames late at the panel's every dot (one in
  75; the first run's 43 was the best of three): the average never fell under 57, so nothing sent the
  size down. With the sync on, more than one frame in 150 late over twenty seconds now takes the size a
  small step down (0.04) for ten minutes; if that does not halve the late frames the step is taken back
  and lateness is not gone by again on that screen (the built-in one misses beats with nothing drawn).
  Tried with made-up frame times (`steady.gd` in the scratchpad: cured, not cured, too few to matter, each
  as meant). Not yet seen to settle in a live run: the runs after it was written had the owner at the
  machine, windows over the game for 110 and 222 s of 300 and the load at 13.
  A fifth run, the window in sight throughout and the load at 15 to 18 (another program's work): 0.50
  from the first minute on, **4 of 15,298 frames late, none over 30 ms**. So the five runs at the panel's
  every dot had 43, 205, 193, (disturbed) and 4 late: what makes the difference is not the load figure.
  A later run saw the rule at work, the window in sight throughout while another program took the load
  from 6 to 25: 0.50, then sent down to 0.45 by the frame rate, 16 frames late in the next quarter
  minute, a steadiness step to 0.41, and 1 to 6 late a quarter minute from there; kept. 49 of 15,285
  late in all (0.3%), 4 over 30 ms.
- **The built-in screen, taken apart again the same day** (whole screen at 0.64, sync off, 15.4 ms): the
  script is free (stopped, the frame takes as long: the graphics card is what is waited for). 2.8 ms is there
  with no 3D at all, sharpening 1.9, the sky 0.6, FXAA 0.9, sun shadows 1.1, fog 0.6, the sky's light
  mirrored in surfaces 0.7, water 1.2; at a quarter of the size (dots nearly free) the whole is still 8.9,
  and no one kind of thing is worth more than 0.75 of it. Unshaded it is 11.4: lighting is 4 ms in all.
  Without FXAA the far trees and the grass come out of the sharpener in stair-steps: kept. And the panel is
  2560x1600 showing a 2880x1800 desktop (the system's scaled mode), so everything on it is shrunk by the
  system each frame, which is the likeliest cause of its jitter and nothing a game can change.
- Two things the governor learnt from it: a window behind another, or on another desktop, runs frames that
  cost nothing, and going by them took the size drawn to 0.94 to stumble when the window came back. It now
  asks whether the window can be drawn (`window_can_draw`) and takes a rate well past the screen's own,
  with the sync on, as not being shown; and it goes up at once (over 70) only with the sync off.

**The bench after the day's changes (2026-12-30, the machine busy: load 7 to 9).** Crossing country,
governed, sync off. 1920x1080 window at every dot: **79.6 fps, half of frames under 12.5 ms, 99% under
15.3**, worst 19.7 (the same bench, as busy, that morning: 71 fps, half under 14.0, 99% under 17.3 to
18.3; with the owner's programs paused 76.9 and 16.9). The whole built-in screen: 62.2 fps at 0.63, half
under 15.9, 99% under 19.4: the governor spends what was saved on a bigger picture, as it is meant to with
the sync off. Tried and left: fewer steps in the water's mirror (0.1 ms with a lake in view), a smaller
map of the sky's light (nothing). And the near trees' leaves drawn for their depth first and lit after,
writing no depth (there is no depth-equal test to be had in a shader here): leaves that are never cut away
take 1.35 ms less, which is what the gaps between leaves cost, but the second drawing of them took back all
that the first saved (12.2 to 12.8 ms either way, four runs).

**The haze's sky tint is worked out once a frame, not by the dot (2026-12-30).** Under the Mobile
renderer the haze took a third of its colour from the sky behind each dot (`fog_aerial_perspective`), 0.4 ms
a frame on the whole screen at 0.64. It is 0 there now, and `_air` gives the haze the sky's blue by how high
the sun stands (`HAZE_BLUE`) and the lifted night sky's share at night (`HAZE_NIGHT`). Noon, golden hour,
dawn and the view from a height compared side by side: the same but for a little more blue on far hills.
Night by the numbers: far trees as before (0.024 for 0.026 in a storm, 0.016 fair); the ground in a storm
at night a little darker (0.011 for 0.015).

**Clouds' shadows go over the land (2026-12-30).** Wide soft patches, a hundred metres and more across,
drifting with the wind over the ground, the grass, the trees, the plants and the far hills
(`terrain_cloud.gdshaderinc`, `cloud_shade`): from a height they are what makes the far country look lit by a
sky. Worked out at the corners of things, not by the dot: 0.2 ms a frame at 1920x1080 (14.94 to 15.13,
half of frames, a busy machine). Strongest under broken cloud, less on a fair day, none under an overcast
sky or at night. They darken a thing's colour, so the sky's light is cut with the sun's (a real cloud cuts
only the sun). The scattered stones take them too: their models' own materials are done again as `terrain_stone.gdshader` (`_clouded`), the same close up.

**A low sun's shade is cool (2026-12-30).** At golden hour and dawn bark and the forest floor were
terracotta on every side: the part of the fill light that stands for sunlight come back off the ground
(`BOUNCE_SHARE`) took the low sun's orange, so shade was as orange as what the sun lit. A low sun rakes the
ground and little comes back: under a sun height of 0.45 that share turns to the sky's cool (`_fill`,
`SHADE_COOL`), and the picture has what the hour is known for, gold light across grey-brown trunks and
green ferns in shade. Noon and a moonlit night are as they were.

**Water mirrors the sky as it is shown (2026-12-30).** A lake toward a low sun was a white band, brighter
than the sky over it. Not the sun's own glint (turned off, the picture was the same): the sky is drawn
dimmer than it is worked out when the sun is low (`SKY_HELD`) and the water mirrored it as worked out. It
is handed the same measure (`sky_shown`); the lake is the colour of its sky. Noon is unchanged.

**A build to send to somebody (2026-12-30).** `scripts/package_voxel.sh [SERVER]` makes
`dist/mmo-world-mac.zip` (Apple silicon; signed and notarised where the certificate is) and with `--windows`
`dist/mmo-world-windows.zip` (cross-built, not signed, never run on Windows). The packaged game opens on a
start screen (`godot/voxel_start.tscn`, `scripts/voxel_start.gd`: play alone, or a server's address to join,
kept in `user://voxel.server`; its look is the HUD's own ink, gold and Alegreya), which hands
`join_asked` to `terrain_demo.gd` (a server that does not answer says so after 12 s, and Enter goes back to the start screen); `-- --join HOST` or `--alone` passes it over. The presets are
"Voxel macOS" and "Voxel Windows" (feature `voxel`, by which `run/main_scene.voxel` is the start screen).
Needs Godot's export templates for the same version. The Mac app unpacked: Gatekeeper accepts it, it opens
on the start screen, and joined a running `voxel-server`. A server for people outside the house must be
reachable by them (`voxel-server --listen 0.0.0.0:7870`, UDP 7870 forwarded or on a hosted machine).

**The eye's adapting turned off: it did nothing (2026-12-30).** Automatic exposure cost about 0.5 ms a frame at
1920x1080. Measured with it and without at noon (level, down at the ground, up at the sky, toward the sun),
under a low sun toward it and away, at dawn and at night: the picture's mean brightness the same to 2 in
100 at most, and to 1 in 100 in eight of nine. It is off. Not measured in a cave (the darkest view
measured, the ground at night, is as dark).

**The sky under a low sun held back further (2026-12-30).** `SKY_HELD` 0.65 to 0.42: at dawn the sky keeps its
blue and the far peaks show against it where they were lost in white. Seen side by side at dawn and late
afternoon. The pale band over far water late in the day is the haze, and is as it was.

**Sunset: the sky kept, and twilight on the land (2026-12-30).** Two faults at about 18:14 (the sun just under
the horizon, the moon's lamp not yet lit), seen in a wood looking toward the sunset. The sky was a sheet of
plain white behind the trees: it was held back by how strong the sun's light was, and let go as that went
with the exposure still raised; it is now held by where the sun stands, to well under the horizon. And the
wood itself was near black, with no lamp on it at all: the land now takes a cool light from no side
(`TWILIGHT`, added to the ambient colour) from the sun touching the horizon until well after. Turning up
the ambient energy did little for it, where a colour does: measured after, the energy does act (no limit
to 64), but it multiplies the sky's own light, and at sunset the sky overhead has little to give (the
picture's brightness 0.127 with none, 0.161 at 8, 0.192 at 16). Seen at 17:45, 18:14, 18:43 and a moonlit 05:45; the last two a little lighter than they were.

**Far hills at a low sun take more of the sky behind them (2026-12-30).** `LOW_SUN_SKY` 0.5 to 0.85: across a
lake late in the day the far range was a flat peach shape with a hard edge; it is now paler and nearer the
sky's own colour, so it sits in the air. Still one flat tone (the haze is whole at that distance), with
nothing of its slopes showing. Seen side by side at 17:31 and at dawn.

**The far land's haze is its own, and never hides it whole (2026-12-30).** The engine's haze is complete at a
few kilometres, so a range across a lake was one flat tone. `terrain_far.gdshader` now writes its own
(`FOG`): the engine's sum worked out again from the same numbers (`_far` hands them over each step: the
haze's colour and the sun's made linear as the engine makes them, the density, the brightening toward the
sun, and at a low sun the sky behind, read from the sky's own shader with the evening photograph blurred,
`sky_soft`, for which that picture now has mipmaps), but never more than 0.78 of it (`haze_most`). From 60 m
up at noon the ridges and slopes of the far ranges show where they were a silhouette; at a low sun they
show faintly in the mist; near to, the join with the real ground looks as it did. Different on purpose: by
night the far land has no glow toward the moon (the engine's was a white blot over the whole lake). Timed
after, old shader against new switched within one run at 1920x1080 from the ground: 0.1 ms a frame more at
noon (10.05 to 10.14), 0.2 at a low sun (10.84 to 11.03), where the sky is read for each far dot. Not timed
from a height, where far land fills more of the picture.

**A lake's water stands in its banks; building without a right button (2026-12-30).** Asked for by the player.
A hole dug beside a lake stayed dry: the lake's surface was drawn only over ground made under water, and its
last squares dipped into the bank, which is also one way the water's edge came out in steps on a gentle
shore. `Land::water_by` now gives the lake's level under the low ground along its shore too (no more than
`BANK`, 1.5, over the water), and the surface is drawn out flat under that ground, so its edge is the
ground's own shape and a hole dug there shows water, in which a body swims (the same on the server:
`pool_at`). Seen: a hole dug a stride back from a lake fills. Rivers the same after (their far bank showed a sawtooth of the sheet's squares: the level now runs 2.5 out
from the river's edge under ground no more than `BANK` over it; seen gone on the bank photographed). The sea's
shore needed no drawing (its edge is smooth, and a hole dug in the beach already showed the sea), but a body
in such a hole did not swim: the sea's level now stands under beach no more than `BANK` over it as well
(read back from the land: 48.0 under sand 0.8 to 1.4 over the sea, nothing under sand higher). Not done: a tunnel under such a bank counts as under water; water does not spread through what is dug
further than that strip. And a trackpad's two-finger click was not coming through as the right button:
E, or a click with Option held, lays what is in hand (`_lay_pressed`), alone and on a server; tried by a
script with a brick. The server must be deployed again for swimming in such a hole to agree when playing
together.

**Plants go with the ground dug from under them (2026-12-31).** The player saw grass and things hanging
while digging. A chunk's plants were only set again some seconds after its ground changed (longer with a
dig going on), so ferns and stones hung in the air over the hole. `_prune_plants`, from `_mesh_now`, takes
away at once any whose ground has dropped a hand or more. Seen over 24 frames of a dig into a lake's bank:
none left hanging, where before several were in every frame. Not looked at: plants buried by filling, and
whether this was all of what the player saw (they spoke of water too, which beside a lake is now meant).

**Turf's edge on dug ground (2026-12-31).** Beside a hole the turf ended in a hard line with square teeth.
Not the materials (the grass share is smooth there, seen drawn as a colour): the rule that bares turf on a
slope, which went from all to nothing over a narrow band of the normal, and dug or slumped ground has a
lumpy one. `steep` in `terrain_pbr.gdshader` is now wider (0.18 to 0.46, was 0.24 to 0.36) with twice the
raggedness; the edge wanders. Seen at one dig and one woodland view. Not looked at: mountainsides, where the
same rule decides how far up the grass goes, and whether the grass blades (laid by another rule) still end
where the turf does.

**Far land goes into a storm's cloud (2026-12-30).** In heavy rain a far range stood pale and whole, with a hard
edge, against the dark deck of cloud behind it. Its haze now takes the colour of the sky behind it by how
overcast it is (`terrain_far.gdshader` `behind`): the range darkens into the cloud toward its top. A thin
pale line is left along the very crest. Seen in a storm at noon, before and after.

**A hide glove on the hand that holds the pick (2026-12-30).** The fingers of the figure are plain shapes in one
flat skin colour, and so near the eye, beside a photographed pick, they were a toy's. In first person the
hand now wears a worn hide glove to the wrist, with a turned cuff (`terrain_arm.gdshader` `glove`, where the
forearm's bone takes over from the hand's: `arm`); the forearm above it is the player's own skin or sleeve.
Seen on a peasant (bare forearm) and a ranger (bracer). Others see the figure as before, bare-handed.

**The whole picture held at 1920x1080 with the sync on (2026-12-30).** Five minutes walking, the window seen and
with the keyboard throughout, load 5 to 7: the whole picture (1.00) from first second to last, every one of
15,301 beats of the screen shown, none missed; 17 frames late, none over 30 ms. And a second straight
after, load 7: the whole picture throughout again, no beat missed, 4 frames late (1 over 30 ms).
A third with everything since in (the far land's haze, twilight, the lake under its banks), the installed
game open behind on its start screen, load 4: the whole picture throughout, every one of 15,301 beats
shown, not one frame late.

**The ground's shader, taken apart (2026-12-30).** Of the 1.9 ms it costs over a flat colour at 1920x1080
(switched within one run, 15.3 ms the frame): every read of the materials' pictures together 0.85 (the
normal maps alone 0.15, roughness and height alone 0.15, drawing fewer sides of a slope 0.1); the strange
glow, the wet band by the shore and the litter under trees 0.1 each, which is the noise of the measure.
The rest is spread through its sums and its dozen reads of noise. Nothing in it is worth a millisecond by
itself, so it was left as it is.

**A moment's grace after a change of size (2026-12-30).** A second run like the last: the whole picture for
the first 92 seconds, every frame on the beat; then somebody came back to the machine (the window unseen
for 82 s of the rest, so the run says nothing as a whole), and the size went 0.91, 0.87, and a second later
0.75. That last step answered the stumble the step before it had made: changing the size is itself a few
frames of 18 to 33 ms. `_govern` now goes by nothing for a second and a half after any change
(`gov_settle`); a step up's trial second begins after it. Not yet seen in a run. Then a run with the machine in use by
somebody else throughout (the window seen all five minutes, the keyboard elsewhere for 74 s): frames of 20
to 21 ms at the whole picture from the start, so 0.88 at 7 s, and at 28 s 0.75, where it stayed; 2 of
15,302 beats missed, 33 frames late. The second step was a twentieth that fell in the gap between the
smoothed and sharpened sizes and so became an eighth; coming down, 0.85 is now tried first.

**No rock at the lip of a hole (2026-12-30).** A hole dug in a meadow showed a band of grey rock round its lip:
the ground shader bares steep turf to stones and then rock, right for a cliff and wrong for turf over earth.
It now bares to rock only where the ground there has rock in it (the land's own cover puts rock on anything
steeper than about 42 degrees, so cliffs are as they were), and to earth otherwise (`terrain_pbr.gdshader`,
`rocky`). Seen before and after on a pit dug in a fresh world.

**A little under the whole picture, smoothed and not sharpened (2026-12-30).** Stepping from the whole picture
down to nine tenths each way bought almost nothing: Apple's sharpener (MetalFX spatial) costs about 1.1 ms
a frame at 1920x1080, beside 1.7 saved by drawing a fifth fewer dots. Switched within one run (a busy
machine, so the sizes matter and not the numbers): the whole 19.1 ms; 0.90 sharpened 18.5; 0.90 only
smoothed up (bilinear) 17.4; 0.95 smoothed 18.7; 0.83 smoothed 16.7; and in another, 0.83 sharpened 1.1
under the whole. So 0.90 smoothed is cheaper than 0.83 sharpened, and looks a little softer than the whole
picture where the sharpened one looks a little harsh. `_draw_at` now smooths down to 0.85 and sharpens from
0.75 down, with nothing drawn between (there, less would cost more). Then seen with the sync on (1920x1080, five minutes
walking, the window seen and with the keyboard throughout, load 4 to 5): the whole picture for the first 25
seconds, then 0.96 smoothed to the end; every one of 15,301 beats of the screen shown, none missed, 1 frame
late, none over 30 ms. The step from the whole to 0.96 was the steadiness rule answering the first seconds
(the world still settling), with every frame before it 16 or 17 ms.

**A run with the one-stopped-frame rule (2026-12-30).** 1920x1080, sync on, five minutes, the window seen
throughout, the machine very busy at the start (load 20, 4 by the end). Down to 0.83 in the first minute
(frames of 31 to 33 ms every few among 16s while the load was high), then 0.83 held for the four minutes
left: 15 of 15,301 beats missed (0.10%), 21 frames late. In those four minutes four spells had a frame or
two over 27 ms and none took the size down, which is the rule doing what it was made for.

**Shadows softened with fewer readings (2026-12-30).** The sun's shadow edges were softened at the engine's
"low"; at "very low" a frame is 0.3 ms shorter at 1920x1080 (switched within one run: 14.5-14.7 ms as it
was, 14.2 at very low, 14.3 hard, 15.05 at medium) and the two pictures side by side cannot be told apart.

**One stopped frame no longer shrinks the picture (2026-12-30).** Two more five-minute runs at 1920x1080 with
the sync on, the window seen throughout, the machine busy with other things (load 7 to 8). One held 0.82 for
three minutes, then fell to 0.63 in a burst of 29 slow frames. The other, which printed the frames before
each step down: from the whole picture to 0.90 in the first seconds (frames of 17 to 18 ms: at full scale
this scene is about a tenth over what there is), 0.90 held three and a half minutes, then a step down for a
single frame of 61 ms among frames of 16, and 0.81 to the end; 12 of 15,301 beats missed (0.08%). That
single frame was nothing drawing less could help, so a second's worst frame is now left out of the count
that sends the size down (`_govern`, `gov_worst`). Not yet seen in a run: the one tried after it had the
window hidden. So on this M1 at 1920x1080: about nine tenths each way, sharpened up, at the screen's 60.

**A ranger's clothes too (2026-12-30).** The pack's other outfit (hood, pauldron, bracers, tall boots) is a
second kind of clothing: chosen on the first screen beside the peasant's ("Outfit"), and worn by half of
those who chose nothing. The cloth's byte of a look now says both (the dye, once for each kind:
`TerrainFigure.CHOICES`), so a client from before sees a ranger as a peasant in the same dye, and the server
is unchanged. Under the hood no hair is drawn. A ranger is about 39,000 triangles with the body under it.

**Clothes in pieces, and nobody a kind of person (2026-12-31).** There are no classes here and will be none: what
somebody can do is what they have learned (`craft.rs`), and what they wear says nothing of it. So the two
outfits are no longer chosen whole. Each is taken apart into the pack's own pieces (`models/people/README.md`)
and a look is any top with either arms (sleeved or bare), any legs, any feet, three weaves of cloth, a dye for
the top and another for the legs (8 each: undyed, woad blue, madder red, green, weld yellow, black, purple,
bleached; strong ones, since a dye multiplies cloth that is pale or drab), and over them a hood, a pauldron,
belts, bracers and knee guards, each worn or not.

The person under them is chosen too, with what the free body has to give (it comes with no shapes for the face
or the muscles and no other hair: those are in the maker's paid set): short, middling or tall (the whole figure,
5% either way); slight, middling or sturdy (across, and the chest and arms by the spine's bone, undone at the
neck); the head even, long or broad (the head's bone); 7 skins; eyes brown, blue, green or grey (the eye's
picture with its brown painted over, made once: `_eye`); hair cut short, worn long, none, or tied up (the short
hair with a knot on it, a ball on the head's bone) on either body, in 7 colours. No clip scales a bone, so the
bones stay as set.

**More to choose, and eight bytes to say it in (2026-12-31).** A look is now eight bytes (`msg::LOOK`, and the
version is 7, so the game and the server must both be of this build: the server running is not yet). All of
it is one number, a digit for each choice of that choice's own size (`TerrainFigure.pack`, `unpack`,
`CHOICES`): some 3,500 million million looks, with room for a few thousand times more. Added to the above:

- five heights and five builds; five heads (small and large too); 8 skins; 7 eyes; 10 colours of hair;
- the face: freckles, stubble, a beard, a moustache, a band of woad across the eyes, stripes of ochre on the
  cheeks, a scar, kohl. Each is a picture laid over the skin's and multiplied into it (the material's detail
  layer, `_marks`: 512 across, made once for each body and mark, and for the hair ones each colour of hair),
  so they darken any skin and a beard is the colour of the hair;
- hair: a top knot, a bun, a plait, or long with a knot, made of plain balls on the head's bone over the two
  cuts the pack has;
- on the head: the hood, a felt hat, a straw hat, a close cap (plain shapes on the head's bone; hair cut short
  is not drawn under them, it would stand through);
- a scarf (the neck's bone) and a pack with a bedroll (the chest's);
- a dye for the sleeves apart from the top's, a weave for the legs apart from the top's, 12 dyes, and five
  leathers for boots, belts, bracers, knee guards and the pack.

The first screen has the choices beside the figure in three leaves (Person, Clothes, Colours), "Turn round"
and "Somebody else" (a look at random, which is also what a new player starts from; most at random go
bare-headed, clean-faced and near the middle in height and build); whoever chose nothing is somebody out of
their colour (`anybody`). Seen: every piece on both bodies, each hair and hat from the sides and behind, the
builds and heights side by side, heads, eyes and each mark close, the dyes, the pack and scarf, the first
screen at 1280x720. Not seen: any of it in the game itself beside another player (the checks pass, which join
two). Not done: a kept look from before is not carried over; faces are painted, not shaped (the free body has
no shapes for the face: those, and more hair, are in the maker's paid set); what is made of plain shapes (hats,
plait, pack) is plainer than the pack's own pieces; dyes are all there from the start, not made or found.

**Looked for more of the frame, and what was not there (2026-12-30).** All switched back and forth within one
run at 1920x1080, sync off, a frame about 14.3 ms. A frame with nothing in it at all (no game, no 3D, no
HUD) is 3.9 ms here, so the picture is about 10.5. Triangles are not what costs: the small plants and grass
are over half of the 1.1 million in a frame and cost 0.2 ms; it is pixels. Smoothing (FXAA) 1.05 ms, the
eyes' adjusting to light (auto exposure) 0.5, glow 0.1 to 0.3: each could go only by changing the picture.
Not worth doing, so not to be tried again: sharper-at-a-slant texture reading from 4x to 2x gives 0.15 ms
and off 0.4 with the ground blurred; drawing the ground after the grass and trees, or the far land last,
gives nothing (this chip throws away hidden solid pixels itself, and the ground's shader never discards).
Nor is any one kind of thing dear as a caster of shadows: with the small plants, the trees or the ground
casting none, a frame was 0.1 to 0.25 ms shorter each (on a busy machine, 22 ms a frame: within the noise).

**The hand on the pick is the player's own (2026-12-30).** Through one's own eyes the hand was four rings and
a ball. Now a copy of the player's figure, as chosen, stands unseen where its right hand closes on the pick
(as it stands at the start of the swing, both hands shut round a handle): the handle goes through the ring
its middle finger makes, and it is turned whichever way brings the forearm in from the bottom right
(`terrain_demo.gd` `_held_arm`). Only what hangs on the bones of that forearm and hand is drawn
(`terrain_arm.gdshader`, by the weights each corner carries), a little duller than on a figure far off. It
goes with the pick as it swings. The left hand is not shown. Costs a second figure's corners while in first
person; not measured.

**With the sync on, after the sky's light (2026-12-30).** Five minutes walking, the window seen throughout,
other programs running (load 4 to 5). In a 1280x720 window: the whole picture at full scale from start to
end, 2 of 15,301 beats of the screen missed, 4 frames late. In a 1920x1080 window: 0.85, then 0.81, then 0.63
from 75 s to the end, 36 of 15,302 beats missed (0.23%), 78 frames late, one over 30 ms; the window was
without the keyboard for a third of it. So 1920x1080 at full scale is still not held on this M1 with the
sync on: with it off a frame there is 14.4 ms of the 16.7 there are, which is no room.

**A name and a look of one's own (2026-12-30).** The first screen asks a name and shows the player as others
will see them, with what may be chosen: man or woman, six cloths, five skins, five hairs (`voxel_start.gd`,
kept in `user://voxel.me`; `TerrainFigure.CHOICES`). It goes to the server as a message of its own
(`voxel_net::msg` `Me`: a `Face` of a name of at most 20 bytes, made fit to show, and four bytes of look),
said again every second since one may be lost; the server keeps the latest and tells each player who those
near them are twice a second (`Who`, by number, apart from where they are). Both are new kinds of message
that an older end takes no notice of, so old and new clients and servers still play together: an old server
only leaves everybody "Player N" in a look by their number, as before. Nothing of it is kept by the server
between visits: the client says it each time. Seen with two players against a server here: each saw the
other's name over the other's head and their chosen look. The player's own name is not shown to themselves.

**The sky's light, half the size (2026-12-30).** The game's own script costs under a millisecond of its own
time, yet a frame with it running was 1.2 to 1.4 ms longer than with it stopped: the hours going by make the
sky's light (what colours the shade and gleams on ore) be made again a little every frame, and at the size it
comes at (256) that was the cost. At 128 it is nothing measurable (switched back and forth within one run at
1920x1080: 15.6-15.8 ms at 256; 14.4 at 128, 14.3 at 64, 14.4 at 32; 14.6 with the script stopped), and the
picture is the same.

**People are people (2026-12-30).** The mannequin, however painted, was a strongman in a second skin. Its
maker's base man and peasant outfit (CC0, the same 65 bones: `godot/models/people/README.md`) are hung on the
mannequin's skeleton in its place (`terrain_figure.gd`): the bones are given the man's rests, so the clips
made for the mannequin move him at his own proportions, and every clip the game uses (walk, run, swim, dig,
plant, throw) carried over untouched. Cloth in one of three colours and a light dye, skin and hair by the
person's colour. The painted-clothes shader and its pushed-out cloth, below, are gone with the mannequin's
skin. A man or a woman, by the person's colour (she keeps to the first cloth: in the paler two her hose is the
colour of skin). Every clip seen on both in a lineup. The pack's ranger outfit is not used yet. The hand held in view through
one's own eyes is still plain shapes.

**Clothes stand off the body (2026-12-30).** Painted on, a tunic was a second skin over the mannequin's
muscles. It is pushed out along the body's normals in `terrain_person.gdshader` (breeches a finger, the
tunic two, its skirt belling out below the belt to the hem). The body is made in pieces with hard edges, and
came apart at every joint until `terrain_figure.gd` `_dressed` gave the corners that share a place one
normal between them, which also takes the hard edges off its muscles. Still a strongman's build under it.

**Where a frame goes (2026-12-30).** Each part switched off and on in turn within one run (twelve spells of
1.2 s each way, so the machine's own wandering cancels; the bench's one-after-another numbers do not), at
1920x1080 with the sync off, about 15.5 ms a frame: the ground's shader 2.3 ms, trees 1.7, water 1.0, shadows
1.0, FXAA 0.9, grass 0.5, the far land 0.4, glow 0.2, the finish 0.1, rays and motes nothing. That is 8 ms; the
rest was not divided (sky, rocks, flowers, people, the game's own work). A leaner ground shader tried the
same way (one mottle for level ground, no rubble noise away from a roof) made no difference (16.1 against
16.3) and was not kept. Nothing here is one large waste: what is left is many small things.

**A server away from home (2026-12-30).** `Dockerfile.voxel` and `docker-compose.voxel.yml` run `voxel-server`
by itself (UDP 7870 published, its key and world in the `/data` volume; `VOXEL_ARGS` adds flags). On Coolify
it is the app `mmo-world`, apart from Hibernia's `mmo-engine` (its own container, volume and port), built
from this repository's `main`. The host's upstream cloud firewall lets no UDP in but 7777, which was Hibernia's: Hibernia's app is stopped
(its owner's choice, 2026-12-30; it deploys itself on a push to `mmo-engine`, and would then want the port
back) and this one publishes 7777 (`VOXEL_PORT`). Joined from a home link: playing in 2 s. The address for
the start screen is `voxel.apps.fintonlabs.com:7777`, which the builds of that day have filled in.

**Timed again after the day's look changes (2026-12-30).** The bench at 1080p, the start of the day against
now, twice each in both orders: 14.6, 12.8, 14.3, 18.1 ms before and 18.1, 13.4, 13.2, 16.2 after, on a
machine in use: the noise is far larger than any difference (best 12.8 against 13.2). Two more five-minute
runs on the built-in screen with the sync on: 5 missed of 15,301 beats (at 0.55-0.60, nobody at the machine)
and 11 (at 0.60, its owner back at it by the end). So: 0, 1, 1, 1, 5, 11 under the final rules.

**The water's edge is soft (2026-12-30).** Played, the shore read as jagged: the flat sheet met the ground
in straight pieces with corners, facet by facet, under a hard white line (the water came to full strength
over its first 8 cm of depth). The edge now wanders in and out by a hand's breadth with the lap of the
water, thins away over 30 cm of depth, and the froth line is fainter (`edge` in `terrain_water.gdshader`).
Seen in pictures at full and at 0.6 draw size, on a lake shore and a river bank, by day and at dusk.

**The pick is in the hand (2026-12-30).** Through their own eyes a player saw nothing of themselves: the
body is drawn only as its shadow. The pick is now held at the right of the view (`_held` in
`terrain_demo.gd`, the same scanned pick the body carries, hung on the camera), goes a little with the
step, and swings back and down in time with the body's own swing when they dig. Not in the third-person
view, swimming or under water. A hand and a sleeve of their own tunic hold it: four fingers curled round the handle, the back of the hand, a thumb across, a forearm (plain shapes still). (It is drawn a third the size at a third the distance, so no wall comes between it and the eye.)

**Lamplight is not orange paint (2026-12-30).** A dug chamber by lamplight was orange from wall to wall:
a warm lamp on warm rock at the day's raised colour. The lamp is a paler flame and under ground the
picture keeps 0.95 of its colour (`LAMP_COLOUR`), not 1.2: brown rock with its beds, an ochre floor. The
strange weathers were looked at too (fallout's sick green air, the ethereal's lit pools) and left alone.

**A cave is lamplit, and its air is dark (2026-12-30).** Walking into a cave was walking into black with
a blue murk down the tunnel: nothing said there was a lamp (L), and the haze kept the sky's colour under
ground, brighter than the rock. Whoever goes under ground now lights their lamp and puts it out coming
back into the day (`_fill`; L still works it by hand, and a lamp put out by hand stays out until they have
been out and in again), it reaches a little further (18 m for 14), and the haze under ground is a tenth as
bright (`HAZE_UNDER`). Warm rock with its beds showing near at hand, dark beyond, daylight at the mouth.

**People wear clothes (2026-12-30).** The trader, and every other player, was the mannequin in one flat
colour. The same body is now dressed by where on it each part lies: a tunic in the person's own colour
with a belt and long sleeves, breeches, boots, skin at the hands, neck and head, hair over the crown, the
skin and hair differing from person to person (`terrain_person.gdshader`). The shader is handed vertices
the bones have already moved, so `terrain_figure.gd` `_dressed` writes each vertex's place on the body as
made into its colour, once for all figures. No new model, no new triangles. A face the same way: eyes under brows and a mouth, plain marks that read as a face from a few steps off (close to, they are plain marks).

**The stall has a canvas over it (2026-12-30).** The cloth over the trader's stall was a flat red board
that glowed at noon (the lantern under it burned all day). It is striped canvas hanging slack between the
posts, stirring a little, the day coming through it (`terrain_cloth.gdshader`), and the lantern is lit only
as the light goes. The trader is still the plain green mannequin: the weakest thing in the picture now.
(Also tried: asking the engine for the GPU's time a frame, so the governor could know its headroom with
the sync on and not have to try a size to find out. Under Metal it answers 0.)

**Far rock is scree, not snow; far shores are wet (2026-12-30).** From a hill, the bare slopes of the far
mountains were pale blobs like snow patches on green (far rock was twice as bright as far grass, and haze
took it to white): it is two thirds as bright. And far ground beside water darkens as wet ground does, so
a sandbank out in a lake is less of a pale slab lying on it; far sand is a quarter darker and mottled besides, which through the haze was what made them white.

**No steps where near water gives way to far (2026-12-30).** From a hill the lake's near water ended
wherever the squares of ground held happened to end, in a stepped line with a change of tone across it.
Its last 16 m now thin out in a ring round the eye (`gives_way` in `terrain_water.gdshader`, set beside the
far ground's `hole`), over the far water that lies under it there: no line from above, none from the shore.

**Far hills at a low sun belong to their sky (2026-12-30).** With the haze's share of the sky behind it
taken out (0.4 ms), the hills across the lake at golden hour were flat peach shapes under a grey-blue sky.
It is back while the sun is low only (`LOW_SUN_SKY`, gone by a sun height of 0.4 and at night), where it
shows; the middle of the day keeps the saving.

**No pale blobs in the meadow, no leaf in the face (2026-12-30).** Two things a close look at the
forest picture showed. Turf "worn thin" was all earth, and the join by height cut it out as pale blobs with
sharp edges, lying about a meadow like stepping stones: it is thin, yellowed turf now with a little earth
only at the heart of a patch (`thin` and `worn` in `terrain_pbr.gdshader`). And a falling leaf an arm's
length off was a flat gold sticker a tenth of the picture wide: leaves are two thirds the size, duller, and
none is drawn within 1.6 m of the eye (`terrain_leaffall_leaf.gdshader`).

**A moonlit night can be walked in (2026-12-30).** Nine pictures on one sheet showed the night as the
one poor one: a lit sky over black ground. A full moon's light is 0.8 where it was 0.42 (`MOONLIGHT`;
`check_terrain` holds it under a quarter of the noon sun's, and 1.1 failed that), which lights the meadow
and throws the trees' shadows on it; and by night the picture keeps 0.7 of its colour where the day has 1.2
(`NIGHT_COLOUR`; not under ground, where a lamp keeps its colours), or a moonlit wood in full green is a
day with the lights turned down. A storm at night, with no moon through it, is as it was or a little
darker by the numbers (sky 0.149 for 0.176, trees 0.017 for 0.024): outlines against the cloud.

**A low sun is gold, not orange (2026-12-30).** Its colour on the horizon was (1.0, 0.50, 0.20), and dawn
and golden hour came out red-brown all over, leaves included; it is (1.0, 0.60, 0.33), and the leaves keep
their green in it.

**A low sun's sky is not plain white (2026-12-30).** With the exposure raised for a low sun under the
Mobile renderer, the sky toward the sun was white from the horizon half way up, at dawn and at golden hour.
The sky is shown 0.65 times as bright then (`SKY_HELD`) and the land given that light back in `_fill`: cloud
and colour can be made out in it again. Held to 0.45 the sky was better still, but the haze over the land
takes its light from the sky and without it the whole picture went orange.

**Lakes far off are level (2026-12-30).** Seen from above the trees for the first time
(a camera 38 m up, four ways): every lake past the near ground was a stretch of blue dunes, its bed drawn at
the bed's height in the water's colour. `far_tile` now puts a lake's corners at its surface, level, and the
far shader does not sink them where they meet the near water, and shows water dark when looked down on and
the sky's only at a glancing angle, as the near water is. The far water mirrors the sky only gradually with distance from where it takes over, so the
two are one deep blue there. The pale band left along the near water's far edge was the far surface lying in the same place under
it (the near water took itself for shallows there and went clear): the far surface is sunk 10 m under the
near water and comes up to level past it. A faint change of tone is left where one takes over.

To time the parts again: clear `spent` before each frame and read it after (`_took`; `_tend_jobs` adds a
`job <kind>` for each kind it lands). A trap met on the way: giving the camera a `CameraAttributes`
changes the picture's brightness by itself, so it is no way to test exposure.

**Where the frame goes (M1, 2026-12-29).** At 1280x720 drawn in full: 14-17 ms by the view, of which about 4 is
this machine drawing nothing at all. At a 1920x1080 Retina window drawn in full (2880x1620, 4.7 million dots):
26 ms, down from 36; about 10 ms of a frame does not depend on size and 3.5 ms is paid per million dots, so 60
a second there wants about 0.58 of full size, which is what automatic resolution settles near (72 a second
running across country, 99 in 100 frames under 21 ms). No one thing is left that costs more than 2-3 ms: the
sun's shadows (2048 now, 0.6 ms less than 3072), the mist's volume, grass, ground. The sun's rays read the
depth 9 times a dot, near the sun only, where they read it 16 times all the way.

Later the same day: the mist's volume (Godot's volumetric fog) costs 3-4 ms a frame at that size whatever is in
it or how coarse it is (not in any material's use of it: leaving it off grass, leaves or ground saves nothing),
so the game has it only when there is mist to see (`_light_air`: toward either end of the day and at night, in
weather, under ground, under water; `mist_on` is the F key's say) and the hollows' mist is gone by the time the
sun is high. Leafy plants seen a long way (ferns, bushes) have a third of their leaves past 18 units
(`plant_plain`). With those: 24.4 ms at noon and 25.7 in the evening drawn in full at 2880x1620; drawn at
1920x1080 and sharpened up to that window (0.667), 16.4 ms at noon and 17.5 in the evening. `bench_terrain.gd`
now waits 45 s for the world to settle before timing.

As it is played (governed) in a 1920x1080 window on the Retina screen, which is 2880x1620 dots: the game starts
drawn at about 1.9 million dots (0.63 of that window each way) and sharpened up by MetalFX, and the governor
steps down when fewer than 57 frames a second come (with the screen's sync on, one frame in twenty late).
It settles at 0.59: 62.9 frames a second standing at the start, 67.6 crossing country, 99% of frames under
22.3 ms and 1 of 541 over 33. With the screen's sync on and drawn at 0.667, 7 frames of 360 came late; at 0.8,
33; at 0.9 and in full, all of them: the whole 2880x1620 at 60 is not to be had from an M1 with this picture.

On the whole screen it is another matter, and was badly wrong: this screen at full size is 6480x3917, 25
million dots, and the governor could go no lower than half of that each way (6.3 million): 46 frames a second
standing, 50 crossing country. It now goes by dots (`_gov_start`, `_gov_floor`: it starts at about 1.9
million, may go as low as 1.2 million or a quarter each way, and starts again when the window changes size
by a fifth), counting the dots the picture is really made of, not what the window says. On the whole screen
it settles at 0.40 (2592x1567): 59 frames a second standing, 63 crossing country, 99% under 21.5 ms, none of
503 over 33. That is more dots at 60 than the 1920x1080 window gets (0.59 of 2880x1620 is 1700x956): a
window's picture goes through the desktop's compositor, and the whole screen's does not.

The mist's volume was in fact never put away on a fair day as first written: fair weather has a little mist
in it (0.13) and the rule asked for none. Now the volume gives way to plain haze little by little as the sun
climbs past 0.42 of its height (`air_clear`, unless the air is thick: rain, mist over 0.2, strange weather)
and is put away at 0.6, about 08:25; pictures either side of that moment are the same to the eye. Noon then:
23.7 ms in full, 15.6 drawn at 1920x1080.

**The water's edge.** The game keeps a shore map beside the canopy map (`_tend_shore`, `TerrainWorld.shore_map`:
the level of the country's water over each 3 units of a square 432 across round the player, and for two dots
beside any water the level of that water; 7.6 ms to make, again when the player has walked 60 units; global
uniforms `shore_map`, `shore_at`, `terrain_shore.gdshaderinc`). The ground is wet and dark in a band along
the water's edge, grass and plants are not set out under a lake or river or at its very edge (jobs on other
threads take the map with them, `_with_shore`; before, only ground below the sea counted and bushes grew on
lake beds), stones still lie in the shallows, and the water's shader draws a thin broken line of froth that
laps where it meets the shore. Water is heard too (`_water_heard`, from the same map): the sea breaking from
86 units off, a lake's edge quietly from 40 (`shore.ogg`, slowed a little for a lake), and by night the
crickets and an owl (`night.ogg`); both recordings were in the repository unplayed, both CC0. A river is
heard as a river (`river.ogg`, where the water found runs: `water_way`). That recording and the rain's are
CC-BY, and the help (F1) now begins with the credit they are owed (`CREDITS` in `terrain_demo.gd`).

**Broad leaves that are leaves.** The broadleaf trees' boughs are now made of whole scanned leaves (ambientCG
`LeafSet005`, CC0, by `tools/make_tree_cards.gd --leaves DIR`), each apart from the next, where the old
pictures' feathery sprays blurred into flat strokes of green; the leaf shader's `richer` (how much greener
than the scan) is 1.1 for them and their tint warmer. No change to the trees' shapes or what they cost.

**Turf with depth.** Within 30 units the ground under the grass is a mat of blades and the dark between them
(the grass photograph's own relief taken to near black in its hollows, and less of the flat far-off meadow
colour mixed in), and the short blades of a near tuft are 1.7 times as broad: a meadow looked down on is no
longer blades standing on green felt. Grass under a high sun is less bleached (less straw, less shine).

**Firs with boughs.** The fir's pictures were thin sprigs and a fir far off was a pole with wisps on it. Each
sprig is now a bough of a dozen of itself (`make_tree_cards.gd --firs`), far firs' boughs hang (level, they
were lines seen from the side) and the furthest have eight tiers for six; far trunks of both kinds are brown,
not black, and the broadleaf's slimmer.

**Stones sit on the ground.** A third map (`_tend_stones`, global uniforms `stone_map`, `stone_at`, 128 units
across at four dots a unit, made by the canopy map's own function) says where stones lie; the ground and the
grass are darker at their feet.

**Small life.** `scripts/terrain_life.gd`: sixteen butterflies low over the ground within 34 units of the
player and seven birds wheeling 46 units up, on a fair day only (not by night, in rain or much wind, in
strange weather, under ground or under water). Two draws, moved from the game's own script; for the eye
only, unknown to the server.

**Felling.** Aim at a trunk and dig: each blow is a recorded axe on wood, a tree of ordinary size takes six, a
great one twelve; it comes down away from you over 3.2 s (to a recording of one), leaves a stump with its rings,
and gives wood (9-11 for a tree of size 1, by the square of its size), carried in the bag as the tenth material.
Trunks and stumps are walked round. A tree whose ground is dug away goes over too, roots and all. What is felled
is kept with the country (`felled` in `user://country.save`). `tools/tree_lineup.gd` stands every shape in a row
to look at.

Not done: wood cannot be built with or made into anything yet; trees do not grow back; only the country has
them (not the old square, nor the server); nothing shows a blow landing on the trunk (no chips, no shake).

## Making things, and knowing how (2026-12-29)

`crates/terrain/src/craft.rs`, the same rules for the server and a player alone. A kit (`Kit`) is what somebody
has made (a stone axe, a bronze pick, a bronze axe) and what they know; timber and bricks, which are also made,
go into the bag as materials. Knowledge opens recipes
and never stops anybody digging. It comes by doing (`discover`, from what is carried and made): wood in the bag is
woodworking, 20 of rock is stone cutting, having sawn timber and cut bricks is tool making, and bronze ore with coal to
smelt it is bronze working. It comes by being taught: whoever stands within 5 units of somebody making a thing has
learned what it takes (`Server::make`, `Kit::taught`). Learning from something found is not built.

- Tab lists what can be made and what there is to know and how; a number makes it. What is learned is said large.
- A stone axe fells a tree in two thirds of the blows, a bronze axe in a third; a bronze pick digs nearly twice as
  fast (`Kit::blows`, `Kit::pick`, used by the server and `TerrainWorld.effort`/`tree_blows`).
- Together: a client asks with one step of `key::MAKE` (the recipe in `Input::material`), the server makes it out of
  the bag it keeps and sends the kit in the player's stream when it changes (`Frame::Kit`). Alone it is kept in
  the country's save.
- Tested: `craft::tests`, `what_is_made_is_known_and_taught` (two players through the server), and
  `scripts/check_country.sh` fells a tree, learns woodworking by it and makes planks with the real game.

**Who you are.** A player is an identity, an X25519 secret as in the engine's handshake (`proto::secure`): the
game makes one the first time it joins a server and keeps it in `user://voxel.identity`. The server knows them by
its public half and remembers where they stood, what they carried and what they had made and knew
(`keep::Kept`, `Server::remember`): on leaving, on going quiet, and every ten seconds, written beside the world as
`<world>.people` by the save thread. Coming back, they are as they left; the session's keys need the secret, so
whoever only claims an identity can neither hear nor say anything, and nothing is remembered until the first
packet proves it. The same identity coming in a second time lets the first go. `--guest` joins as nobody (the
checks do), `--identity HEX` as somebody for one run. `--name NAME --passphrase WORDS` is the
same person from any computer (the engine's `identity_from_passphrase`: the secret is made from the two, so it is
as hard to guess as the passphrase). Not done: a screen to sign in on, and a recovery code.

**Health is the server's** (2026-12-29) in a world it keeps (`server.rs` `fare`, `Player::harm`), by the rules the game
has alone: a landing faster than 9.5 a second hurts, a breath lasts 22 seconds with the head under and then the
water does harm, and six seconds unhurt it mends. With none left they lie a moment and wake where everybody
begins, well, with what they carried. `State::health` says how each is (0: fallen), the game shows it, and it is
kept with the rest of a player between visits. Not done: the weather is not the server's, so fallout does no harm
together; stamina is still the game's own.

**Building with what is made.** Brick (10) and timber (11) are ground materials (`demo::BRICK`, `TIMBER`), drawn
from photographed cut stone and boards (`terrain_pbr.gdshader`, the mesh's `built`). They are not heaped as a ball
but laid as blocks (`Kind::Block`, `edit::block_at`): cubes on a lattice of their own size (a unit across with a
brush under 2, a unit more for each unit of brush), so blocks side by side or one on another meet face to face and
make flat walls and floors along the grid; the block laid is the empty place of the lattice that was looked into.
With one in hand the edges of the block a click would lay are drawn (`_block_ghost`; red with none to lay). They stand as laid and do not slump. Keys 0 and - take brick and timber in hand. Digging one out gives it back.
`/` turns the blocks an eighth of a turn (`edit::block_at`'s `turned`, `key::TURNED` to a server): they lie on a
lattice of their own across the grid, so a wall that way is as flat as one along it, and the shader draws a wall
along itself whichever way it runs (courses whole, by eighths of a turn). Where a turned wall meets a square one
the corner is the builder's to fill. A block stands where it was laid whatever is dug from under it, as the
ground itself does over a cave: that is how this ground is, not something left undone.

**A country is saved by region** (2026-12-29). `<world>` names it and lists the trees that are down; the ground is in
`<world>.d/<rx>_<ry>`, a file for each 256 units square with anything changed in it (`keep::REGION`, 16 columns).
A save writes only the regions changed since the last (`Server::unsaved`), so it costs what was dug lately, not
all that ever was; a region that fails to write is tried again. A country saved in one file before is taken up
and goes into regions at its next save. A damaged region is said so and nothing is taken up. The square is still
one file. A region is in memory only while somebody is near: at the start each region file is looked at (so a save that
cannot be used is still refused) and left on disk (`Server::asleep`); it is taken up when a player comes within
sight of it or a change reaches it (`wake`), and once nobody is near, it is written and its ground is at rest, it
is let go of again (`sleep`, each second). So what a country much dug costs in memory is what is dug near the
players, not all of it. `wake_all` takes everything up, for tests. Not done: a region is read on the world's own
thread, a hitch if it is big; fallen trees are all held.

**The trader** (2026-12-29). A figure stands at a stall at `Land::post`: gentle dry ground back from any shore
and clear of trees, a walk from where everybody begins (160 units in the country of seed 7), the same place for all because it comes from the land; gold on the compass.
Within `craft::TRADE_REACH` (6), Y opens what they offer in the making panel (`craft::TRADES`): coal, bronze,
silver, gold and diamond sold for coin at `demo::WORTH`, and timber, bricks, coal and bronze bought for more than
they are worth. Coin is material 12 (`demo::COIN`), carried like wood and never ground, so the bag, the save and
the wire carry it with no more said. Together the server makes the trade (`key::TRADE`, the trade in
`Input::material`) and only for somebody standing there. The stall (a counter, posts, a cloth, ore laid out, a lantern) is the
game's own dressing, not ground: it cannot be dug or walked into. Not done: the trader is one, never moves, and
has no end of coin or goods.

**Tools wear** (2026-12-29). `Kit::made` is the blows left in each tool (`craft::LASTS`: stone axe 150, bronze
pick 900, bronze axe 500), spent by `struck` (a dig that took ground) and `chopped` (a blow at a tree, of the best
axe), on the server and alone alike. A worn-out tool is said, and the work goes on with what is left (the stone
axe, the first pick). Another can be made once the one in hand is three parts gone. The bag row shows each as a
percentage.

Not done: nothing is learned from things found; a server forgets a player's kit when they leave.

## A country too big to hold (2026-12-29)

The plan for a map bigger than any one machine should hold, and its first stage, which is built.

**The idea.** The ground is not stored. It is a function of the seed (`crates/terrain/src/land.rs`, `Land`), and
any chunk of it can be made alone, the same on every machine. A machine holds only the columns of chunks near
somebody (`World::load_column`), lets go of them behind (`drop_column`), and keeps only chunks that have been
changed (`World::edited`), which are the one thing the seed cannot give back. Deep rock is not made at all until
something is about to be done to it (`World::realise`), so ore costs nothing until it is dug toward.

**The country.** 16.4 km across (268 square km, 63% of it land), sea all round so there is no wall at the edge:
downs, meres, dry sandy country, mountains to 349 over the sea, caves in about four squares in nine, seams
everywhere and diamonds only deep under mountains. Measured on this Mac, one thread: a column takes 1.4 to 6.5 ms
to make (mountains the most); 192 m each way round a player is 625 columns, 1.2 s and about 100 MB in the downs,
2.6 s and 165 MB in the mountains; 64 m each way (what a server needs for one body) is 81 columns, 0.1 to 0.5 s,
12 to 26 MB.

**Built and tested** (`cargo test -p terrain`): a chunk made alone is the chunk a loaded column holds; the ground
runs across column borders with no step; a hole outlasts its column being dropped and loaded again, and only
changed chunks are kept; making deep ground real is not a change. `the_cost_of_a_country` (ignored) prints the
figures above.

**The stages**, in order (1 to 6 are built; since 2026-12-29 the country is what plays, on the game and the server alike, and the
square wants `--square`; the tools in `godot/tools` that measure the square still load it unless given `--country`):

1. **Done, alone only** (`godot --path godot terrain_demo.tscn`): the client holds a ring of
   columns 192 units each way round the player (`TerrainWorld.stream`, made on worker threads, nearest first)
   and drops what is three columns past it. Start: 0.6 s to make the ring, about 5 s to mesh it. Carried 400
   units east at 8 units a frame: worst frame 55 ms, the hole dug there still there after going away and back.
   The sea is a sheet that goes with the player, and is water only where the land as made lies under it. Not
   there yet: the old square's crag and pond.
2. **Done** (`voxel-server --country`): the server holds two columns round each player and nothing else but what
   was changed (`Server::hold`). Ground slumping where nobody stands is made real for the change and let go.
3. **Done**: the server tells a client only of changes near it, and sends a changed chunk as it stands when it
   comes near (see Together). Joining costs what is near, not all that was ever dug: 14 kB for the check's hole.
4. Saving. **Alone, done**: `user://country.save` holds the seed, where the player is, what they carry and
   every changed chunk whole (`World::changed_bytes`, packed by Godot), written every minute and on closing the
   window and taken up at the start (`-- --fresh` neither reads nor writes it). A dig is about 77 kB. For the
   server it must be by region: files of changed chunks, only the regions that changed written.
5. **Done**: the far country (`TerrainWorld.far_tile`, `terrain_far.gdshader`, `terrain_demo.gd` `_far`):
   squares of `Land::height` alone, 32 cells a side, 256 units across near the player and doubling with
   distance to the whole country (about 200 squares), with skirts, cut away under the real ground. Diggings
   and buildings past the ring are not seen in it.
6. **Done, alone**: water that obeys the land (`crates/terrain/src/hydro.rs`). The country is sampled on a
   512 square map (32 units a square), every hollow is filled to its lip from the coast inward, lowest first,
   and each square learns the neighbour its water leaves by; where 260 squares drain through one there is a
   river. So rivers rise in high ground, never climb (tested), cross lakes at the lake's level and end in the
   sea. Hollows over 10 deep are lakes at their own levels; shallower ones have silted up into level valley
   floors, which is where the rivers wander. `Land::height` cuts a bed and banks along each river;
   `Land::water` says where there is water, how high and which way it runs. 82 ms to work out: 170 km of
   river, 30 square km of lake. Drawn near as a sheet a column (`stream`'s `waters`, running the river's way)
   and far as dark, bright water in the far country; swum in at its own level. Not done: rivers do not carry
   a swimmer along, falls where a river drops steeply, plants still grow on lake beds above the sea's level.
7. Positions in packets wide enough for 16 km (with stages 2 and 3).

**Limits that stay.** Positions are 32 bit: fine at 16 km (2 mm), grainy past about 30. Caves and overhangs do
not show in far country. What is dug is kept for ever, so the disk grows with play (about 100 kB a changed chunk
before packing). The whole-world `digest` becomes a check by the chunk.

## The map (2026-12-31)

M opens a map of the whole country over the screen; a small one is always in the top right corner with the
player in its middle. Sound, which M used to turn off, is P.

**How it is made.** `terrain::chart::rows` samples any square of the country at any scale: for each dot the
ground's height, the depth of still water over it, how much it is rock, sand and wood, and how far a river's
edge is (0.42 millionths of a second a dot). `TerrainWorld.chart_ask` draws one on other threads and
`chart_take` hands it over as two pictures. The whole country is drawn once at the start, 2048 dots each way (8
units a dot, about a second on three threads); when a map is looked at closer than that picture is good for, the
ground in view is drawn again finer and laid over it (768 dots for the big map, 256 for the corner one).
`terrain_map.gdshader` turns the pictures into a sheet: tinted by height and cover, lit from the north-west,
contours every 10 (every 50 heavier, the fine ones fading where they would run together), sea paler in the
shallows, lakes, rivers never thinner than can be seen, a square every kilometre.

**On it** (`terrain_map.gd`): the player as an arrow with the wedge they are looking at, other players by name,
the trader, the 40 highest tops with their heights over the sea and the 40 biggest lakes (`chart::features`),
each with a name made from where it is, so the same for everybody. Names give way to each other and to the
markers. A scale, north, the kilometre squares numbered, and along the bottom what is under the pointer. Drag
moves it, the wheel or a pinch zooms to the pointer (0.5 units a dot to the whole country), a click sets a mark
or lifts it: the mark is on the corner map and on the compass with how far off it is.

**Not done.** It is the country as made: diggings and buildings are not on it. Nothing is hidden until seen.
The mark is forgotten on leaving. Working it by hand (drag, wheel, pinch) is untried: the pictures were taken by
a script calling the same functions.

**What it showed of the country** was put right the same day: see The island.

## The island (2026-12-31)

The country was a round blob of the same land all over, mountains wherever a noise said. It is now an island
with parts (`land.rs` `Shape`), 107 square km of land in the 16.4 km square, the highest ground 374 over the sea:

- **Its outline** (`out`): long from north-west to south-east, the shore pushed about by the mile and cut into
  bays and headlands, open sea on every side. Skerries and small isles stand off it in groups (`isle`).
- **The spine** (`mountain`): one range most of its length, keeping to the north side and broken by passes,
  with tarns in it; lesser fells apart from it. Mountains come nearer the sea than the low country's rise does,
  so where the spine meets the north shore the ground is steep to the water.
- **The moor** (`moor`): a tableland 44 over the low country, less rolling, with no woods.
- **Dunes** (`sandy`, `Land::dry`): behind the south and west shores, ridges of sand in rows; their edge is
  ragged tongues of sand and turf, not a line.
- **Woods**: the east end is forest; pines take over toward the north coast as well as with height.
- **Where everybody begins** (`start`): open ground that lies easy for 24 units round, in the low country
  south of the mountains.

**Water** (`hydro.rs`): over level ground the flood now takes squares by lot, so rivers wander across flats
(132 km of river) where they ran dead straight; a lake is where a hollow is deep taken over the squares round
it too, so lakes are whole and rounded and there are no single-square pools; and the coarse map is looked up a
little way off, differently everywhere (`shifted`), so no lake's edge follows the squares.

**What it costs**: nothing more. A column is 1.4 ms to make in the low country and 2.1 to 2.7 in the mountains,
as before; the water is worked out in 86 ms.

**Old ground is not laid on new.** `terrain::land::MADE` counts the ways of making a country and is part of
`voxel_net::ground_id` and of the game's own save (`LAND` in `terrain_demo.gd`): a client made for the old
ground is refused by a server of the new, a server will not open a world file dug in the old (it says so and
stops: the file must be moved aside or the server given another), and the game leaves an old `country.save`
alone and begins again.

**Heath** (`Land::kinds`, `TerrainWorld.land_map`, `terrain_land.gdshaderinc`): a picture of the whole
country, 512 dots each way, says how much of each place is moor; the ground, the grass, the far country and the
map all read it. On the moor the blades are low wiry brown stems, about half the tufts in purple bloom, and the
ground under them and the moor seen from far off are brown and purple to match.

**Sea cliffs** (`Shape::height`): stretches of the north coast stand 30 to 70 over the sea to their edge. The
line of the edge is coves and points; the face comes down in three beds with ledges between, the ledges at no
two places the same height; gullies halve it here and there; fallen rock lies banked at its foot above a narrow
strand, and stacks stand off it in the sea. **Steep rock everywhere** (`chunk_of`) is no longer a smooth wall
with earth a stride inside it: bare rock is rock all the way in, and its surface is pushed in and out by beds a
few feet thick, joints and buttresses (up to about 1.8 either way). A mountain column costs 2.6 to 3.4 ms to
make for it, where it was 2.1 to 2.7; the low country 1.65. Far off (`terrain_far.gdshader`, `far_tile`) a face
too steep to hold anything is drawn and lit as rock, whatever lies at its top and foot. Far squares carry how steep the
ground is at each corner and round it (`steeps`), so a cliff is rock to its edge with no teeth along it, its
face the near rock's brown in beds, lit as a wall; the finest far squares are 128 across (4 units a cell) and
reach 560 off. The beds of steep rock rise and fall, thicken, thin and give out, and clefts run down it
(a mountain column 2.8 to 3.8 ms). Far trees' leaves are two-sided again: one-sided, a fir on a cliff top seen
from below was a bare pole.

**The water's roughness** (`water_rough`, the water shader's `rough`): the wind raises it and rain beats it up,
and through a day it is glass before dawn and roughest in the mid-afternoon breeze; a storm's sea is about four
times a fair midday's, its waves longer, with no calm patches. It is the surface's lean that changes: the water
is still a level sheet, nothing rises and falls.

**Seen**: the whole island on the map, and six places on the ground (dunes, moor, a tarn in the spine, the
north shore, an isle, the west shore). **Not yet**: the moor's turf is the same turf as everywhere (it should be
heath), there are no sea cliffs of bare rock as such, and nobody has walked it.

## Frame rate

On an M1, 2026-12-27, running across the ground: 1280x720 79 frames a second (half the frames under 12.7 ms, none
over 25); 2560x1500 57, drawn at 58% and sharpened up by MetalFX. Before that day's work: 54 and 46, with one frame
in twenty over 25 ms. What went: SDFGI (see The look), SSAO (2 ms, and no difference to be seen beside the mesher's
own cover), a smaller fog volume, MetalFX spatial for FSR (0.4 ms; MetalFX temporal is far slower here). What is
left at full size: grass 2.5 ms, plants 1.7, shadows 1.7. MSAA cost 6.7 ms over this much grass, so edges are
smoothed by FXAA.

`godot/tools/bench_terrain.gd` times the demo (`--only running` is the hard case; other programs on the machine move
the result by several frames a second, and a covered window draws nothing, so keep it on top).

## The bake-in

Two long runs that find what short ones do not. Both are to be run after any change to the mesher, slumping, the
demo's frame loop or the messages.

`godot/tools/soak_terrain.gd` plays the demo with nobody at the keys: runs and jumps about the ground and the cave,
digs, heaps sand, smooths, flattens and throws boulders a few times a second, and takes the day once round. Every
half minute it prints frame times, what the slow frames were spent on (`terrain_demo.gd` `_took`), memory, the
card's memory, objects, nodes and orphans, and at the end fails on frames grown slower, anything creeping up, or more
than one frame in a hundred over 33 ms. What it found, and what was done:

- The first sight of each kind of plant, stone, person and the lamp stopped the game for 50 to 200 ms while the card
  worked out how to draw it: 80 to 300 slow frames in the first half minute. `_warm` now draws one of everything,
  small, while the ground is being made.
- Slumping after heavy digging took 15 ms a tick and more, and each slow frame then owed more ticks. It has
  `SETTLE_MS` a tick now, sites taking turns, and what it moves is meshed within the frame's meshing time (`_soon`)
  and not there and then.
- Grass, plants and the coarse versions each had the chunk's surface worked out again on the main thread (3 ms a
  time); they use the one just made (`surfaces`).
- One wide brush over the corner of eight chunks meshed them all in its own frame (40 ms). A change now meshes
  for `EDIT_MS` there and then, nearest first, and the rest in the frames after.
- With ground always on the move the plants beyond the first hundred or so chunks never came (the chunks being
  dug were for ever the nearest wanting theirs set again): planting goes turn about now, and has one job's place
  to itself.
- After: 105 frames a second at 1280x720 through a minute of digging, no frame over 22 ms; at 2560x1500, governed,
  57 to 81 and none over 27 ms. Memory, the card's
  memory and node counts level over five minutes; nothing orphaned.

### How many can play (2026-12-28)

`cargo test -p voxel-net --release how_many_can_play -- --ignored --nocapture` (`SIM_PEOPLE`, `1,4,8,16,32,64,128`
if not given; `SIM_STEPS`, 1,200) fills a fresh server with each number of players three ways: all walking, half
with a tool in hand, all digging and heaping. Fair connections (1 to 3 steps of delay, 2% lost). It fails if anyone
ends on other ground than the server's. 600 steps each on the M1, other programs running (so the times are, if
anything, high); a step has 16.7 ms:

| players | play | mean ms | 99% ms | worst ms | changes/s | kB/s each | Mbit/s in all |
|---|---|---|---|---|---|---|---|
| 1 | digging | 1.53 | 3.77 | 4.6 | 239 | 7.1 | 0.06 |
| 8 | walking | 0.16 | 2.72 | 3.9 | 0 | 5.9 | 0.38 |
| 8 | digging | 2.87 | 5.72 | 6.9 | 407 | 14.7 | 0.94 |
| 32 | walking | 0.21 | 0.45 | 0.5 | 0 | 19.6 | 5.02 |
| 32 | mixed | 3.61 | 7.04 | 8.0 | 526 | 32.0 | 8.20 |
| 32 | digging | 3.59 | 6.57 | 7.4 | 592 | 36.3 | 9.30 |
| 64 | walking | 0.45 | 0.87 | 1.3 | 0 | 19.6 | 10.05 |
| 64 | digging | 4.94 | 9.58 | 10.7 | 736 | 44.9 | 22.98 |
| 128 | walking | 0.94 | 1.73 | 2.2 | 0 | 19.6 | 20.09 |
| 128 | mixed | 5.55 | 9.88 | 11.3 | 748 | 44.5 | 45.62 |
| 128 | digging | 6.82 | 14.74 | 15.0 | 1030 | 60.0 | 61.44 |

- Players alone cost almost nothing: 128 walking is under 1 ms a step. Digging is the cost, and it grows slowly
  with players (one digger 1.5 ms, 128 diggers 6.8; 239 changes a second against 1,030).
- 128 all digging still fits the step (99% 14.7 ms), with little room left. Past that the ground wants its own
  thread, or the step sharing out.
- The line gives out before the processor: 128 digging is 61 Mbit/s up from the server, 60 kB/s to each player.
  Positions are 19.6 kB/s each from 32 players on (the nearest 31, 60 times a second); sending those less often,
  or the far ones less often, is the first saving.
- The ground takes about 20 s to come to rest everywhere after the last stroke, whatever the number.
- `check_together.sh` failed now and then on a busy machine ("sees the ground change as they dig"): the one
  digging had finished before the other had walked in. It now waits for them.

`cargo test -p voxel-net --release a_full_house -- --ignored --nocapture` (`SOAK_STEPS`, 3,600 if not given; 1,800
takes about four minutes) fills the server: 32 players over poor connections (up to a fifth of packets lost, 100 ms
each way) who run, jump, dig, heap, smooth and flatten at random, some leaving and others taking their seats. Then
all must have the server's ground and be where it has them, as must one who comes late and a server started again
from its save; 99 steps in 100 must fit the 16.7 ms a step has. What it found:

- Changes to the ground went out a packet at a time, the next only when the last was known to have arrived: about
  100 a second over a slow connection, when a full house digging makes 400 and more. Players fell tens of seconds
  behind the ground (and were put right by up to 20 units, walking on ground that was no longer there), and three
  had still not caught up 200 seconds after everybody stopped. The server now sends on ahead (`AHEAD_MOST`), up to
  three states a telling, and again what is not heard of in a third of a second; the client keeps what comes
  before its turn (`early`). All agree 14 seconds after the digging stops, and the worst putting right is 3 units.
  The messages are as they were.
- A step of the server with a full house digging: 3.9 ms, 99 in 100 under 8.4, 17 at worst. About 55 kB a second
  down to each player then.

Not looked at: the first start, when making the shaders can stop the game for a minute; `digest`; joining
(`changes_from` on the server's own thread, which stalls the world in proportion to what was dug: a late joiner in
the full house took 1.7 MB and 11 seconds).

## Known to be wrong

- With the weather and the running day the bake-in at 1280x720 holds 75-82 fps (1 slow frame in 11,129)
  against about 100 before, measured on a busy machine; where the difference goes is not fully found.
- The textures repeat visibly on far hills, and there is no parallax depth.
- Loose ground forming a roof over a hollow does not fall in.
- Body and boulder physics are GDScript in the demo, so the server could not run them.

## Next, in order

1. **Done**: trees that are felled for wood, alone and together, sawn to timber and built with.
2. People who are not players: run by the server with the body code players have, shown to clients as the
   others are; a trader who buys ore is the first use for the coin.
3. The country (see "A country too big to hold"): what is left is its save by region, accounts (a player's place
   and bag kept), and making it what plays by default.
4. **Begun** (see "Making things, and knowing how"). Knowledge: anything learned, taught or discovered, kept by the server against a player as a set of named
   things known. It gates what can be made, not what can be dug. Early ones: shaping stone into brick-sized
   blocks; tools of wood, then of bronze (a better pick strikes faster: `bag::BLOW` times a tool's factor).
   Three ways to come by one: discovered by doing (enough rock dug, a first seam struck), taught by another
   player or a person of the world standing by, learned from something found. Needs making things (recipes
   from what is in the bag) first, which trees and wood also want.
5. Fewer bytes a player: far players' positions less often (the client already eases between tellings); the
   bag and health kept by the server against an account.
6. A deployment of its own, apart from Hibernia's. `docker-compose.coolify.yml` still
   publishes the same ports as Hibernia's and must be changed before this repository deploys anywhere.

## Open questions

- Structures: 2-unit blocks drawn as merged walls, or free-placed kit pieces.
- How far physics goes in the first build.
- Setting, map and characters: parked. The first build is vanilla, about play and physics.

**On the glass and in the air (1 January, evening; not shipped).** Over the finished picture, under the words (`terrain_demo.gd`, the layer the finish is on): rain on the glass (`_lens`, `terrain_lens.gdshader`: a few drops that bend what is seen through them, running down it when looking level, hardly at all looking up, blown back across it when running; dry in a few seconds under a roof); the sun's flare when it is looked toward and no hill or cloud is before it (`_glass`, `terrain_glass.gdshader`: a glow, a streak and six ghosts along the line through the middle; one ray cast ten times a second); ash settling on the glass in fallout and soft flakes in snow (the same shader's flecks). Snow is what rain is above `SNOW_LINE` (190 up, mixed over the 40 below and above it): the client's own doing from the height of the eye, so a server's weather needs no new kind. F3 shows the picture as a drawing (`terrain_toon.gdshader`: bands of light and ink on edges), for fun; F4 or F12 keeps a picture in Pictures/mmo-world. Seen in pictures: one drop in light rain, the flare, ash (since made less and smaller, not pictured again), snow falling on a mountain at 248 up. Not seen: the drops' slant when running (the rain had nearly stopped by then), flakes on the glass close up, snow lying on the ground (there is none: only falling). The play-through by keys and mouse against a server did steps 1 to 10 and was stopped at Mining 7 with 51 bronze, before selling and the diamond pick: the last three steps are unproven online.

**More kinds of weather (1 January, late; not shipped).** `weather::Sky` has `cold` (a snap that comes now and then), and the air has a gale (wind of its own, rain or none) and fog (mist at its full on a still dry day) besides the front. All of it is the client's reckoning from the seed and the clock, as before: no server or protocol change. In a cold snap what falls is sleet (rain and quick wet snow together) and then snow, down to the sea; snow that has been falling lies (`snow_line`, a global the ground, grass and far-land shaders read: 190 up in mild weather, brought down by the last four minutes' snowfall, so it is the same for everyone, and melts after). Fog takes the sky and is grey (`fog_sky_affect`); a gale carries leaves and grass across (`blown`). The words on the screen say fog, sleet, snow, heavy snow, blizzard, a gale. T goes through all ten kinds alone. Seen in pictures: fog, a blizzard with the ground white, a gale flattening the grass, snow lying on a mountain. Not judged: sleet against rain side by side, the blown scraps (too small in a still picture), and what any of it costs (the machine was busy with two other games while it was timed).

**The thirteen steps by keys and mouse against a server, in one run (2 January, small hours).** A client joined to a `voxel-server` on this machine, driven only by key and mouse events (no teleports, nothing given), went from "Dig" to the tracker reading all done: dug, laid ten blocks, felled a tree, sawed timber, cut bricks, made the stone tools, sank twelve shafts by what the HUD's "Below" said (Mining to level 6, 60 bronze, 43 coal), made the bronze pick, sold ore for 209 coin, bought two diamonds and made the diamond pick. No script errors. Getting there found three things, all mended: on a server a held click laid a block every 0.12 s, each on the face of the last, so one click ran a column of them up the line of sight to the builder's face, after which every click was refused without a word (now a block every 0.3 s, as alone: `BLOCK_EVERY`); a block that would shut the builder in is refused, alone and on a server, and nothing said so (now the outline is red and a click says "Too close"); and joining a server said the brick mould had worn out, which it never does. `check_together.sh` (two clients and a late third against one server: each sees the other, sees the ground change as the other digs, and all hold the same ground as the server, before and after it is started again) passes on the same build. Neither fix is on the live server until it is deployed.

**Shipped (1 January, 22:50).** `main` at `b6817d47`, the server deployed from it (the one-block-a-click fix is live), release `voxel-20270101.2247` (Mac signed and notarised, Windows). Everything above marked "not shipped" is in it.
