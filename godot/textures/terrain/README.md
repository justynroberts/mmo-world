# Ground textures

Four photographed sets from [ambientCG](https://ambientcg.com), all CC0 (public domain), 2K.

| Material | Set |
| --- | --- |
| grass | Grass 001 |
| soil | Ground 048 |
| rock | Rock 030 |
| sand | Ground 093 C |

Each has three pictures: `_colour`, `_normal` (OpenGL style, green up) and `_orh`, which packs
ambient occlusion in red, roughness in green and height in blue. `scripts/terrain_pbr.gdshader`
reads them. Without this folder the demo falls back to plain colours.
