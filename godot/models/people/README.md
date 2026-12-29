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

`godot/scripts/terrain_figure.gd` stands the body up, tints it and chooses its clip.
