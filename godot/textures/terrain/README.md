# Ground textures

Five photographed sets from [ambientCG](https://ambientcg.com), all CC0 (public domain), 2K.

| Material | Set |
| --- | --- |
| grass | Ground 037 |
| soil | Ground 103 |
| rock | Rock 061 |
| sand | Ground 080 |
| stones | Ground 067 (laid by the shader between the others, not a material of its own) |

Each has three pictures: `_colour`, `_normal` (OpenGL style, green up) and `_orh`, which packs
ambient occlusion in red, roughness in green and height in blue. `scripts/terrain_pbr.gdshader`
reads them. Without this folder the demo falls back to plain colours.

Three more, the floor of a wood and the two that are built, from [Poly Haven](https://polyhaven.com), CC0, 2K, packed the same way (its
`arm` picture's occlusion and roughness, with its displacement as the height):

| Material | Set |
| --- | --- |
| litter (the floor of a wood, laid by the shader under the crowns of trees) | Forest Leaves 02 |
| brick | Stone Brick Wall 001 |
| timber | Weathered Brown Planks |
