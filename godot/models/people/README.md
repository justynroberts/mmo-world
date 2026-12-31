# People

The body and its clips are Quaternius' two **Universal Animation Libraries** (Standard), both CC0 1.0
(<https://creativecommons.org/publicdomain/zero/1.0/>).

- `mannequin.glb`: the second library's `Unreal-Godot/UAL2_Standard.glb`, unchanged: the mannequin (65
  bones) with 43 clips (chopping, planting, throwing, climbing up, carrying, a lantern held, swords).
  <https://opengameart.org/content/universal-animation-library-2>
- `moves_1.res`: the 45 clips of the first library (walk, jog, sprint, crouch, jump, swim, sit, strike),
  baked for that body by `godot/tools/make_moves.gd` from its `Unreal Engine/AL_Standard.fbx` (the same
  skeleton, in centimetres). <https://opengameart.org/content/universal-animation-library>
- Author: Quaternius, <https://quaternius.com>

The person drawn on those bones is Quaternius' too, both CC0 1.0, both made for that skeleton:

- `male.glb`, `female.glb`: **Universal Base Characters** (Standard), `Exports/Godot - UE/`, unchanged: a man
  and a woman with eyes, brows and hair. <https://quaternius.itch.io/universal-base-characters>
- `Male_*`, `Female_*` (`.gltf` and `.bin`), `T_Peasant_*.png`, `T_Ranger_*.png`: **Modular Character Outfits -
  Fantasy** (Standard), `Exports/glTF (Godot-Unreal)/Modular Parts/`, unchanged: its two outfits as the pieces they
  are made of (top, sleeves, legs, feet; hood, pauldron, belts, bracers, knee guards), each for the man and for the
  woman, and each outfit's cloth in three weaves; the pictures made 2048 across from 4096. The pack's
  `*_Ranger_Arms` (bare arms, which the body has) are left out.
  <https://quaternius.itch.io/modular-character-outfits-fantasy>

`godot/scripts/terrain_figure.gd` stands the mannequin's bones up, gives them the man's proportions, hangs him
and whichever pieces he wears on them (any top with any legs: nobody is a kind of person), dyes cloth, skin and
hair, and chooses the clip. Hats, the cap, the scarf, the pack and hair tied up are plain shapes made there,
and what is on a face is painted there: none of those is the pack maker's. The mannequin itself is not drawn.
