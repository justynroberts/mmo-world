# People

`man.glb` and `woman.glb` are MakeHuman people (made with MPFB, MakeHuman's Blender extension), each one file
holding a body and everything that body can wear: clothes, hair, beards, hats. `terrain_figure.gd` draws only
what a person has on. `mannequin.glb` and `moves_1.res` are the skeleton the clips were made for and the clips
(Quaternius' Universal Animation Library, CC0): it is never seen, and its bones' turning is carried over to the
body's each frame. `eyes/` are MakeHuman's iris pictures.

`moves_2.res` is 75 more clips (waves, bows, claps, dances, sitting and sleeping, work with tools, walking
backwards and sideways, climbing), from Mesh2Motion's human animations (github.com/Mesh2Motion/mesh2motion-app,
its `LICENSE-CC0.MD`: "All 3d models, blend files, rigs, animations: CC0 1.0 Universal"), carried over to the
mannequin by `tools/make_moves_2.gd`. That set has about 250; the tool's `WANTED` says which are taken.

Made by `scripts/make_people.py` from `scripts/people_set.txt` (see the head of the script). What it does past
putting the pieces on:

- The body's second picture coordinates carry, at each corner, a number with one bit for each top, legs, shoe
  and glove that covers it (`person_skin.gdshader` does not draw skin under what is worn). Where a garment came
  with no list of what it covers, the script works one out: the corners from which a line straight out meets
  the garment close by, less their outer ring.
- Pieces over 9,000 triangles are thinned to that; pictures are 1024 across (the skin 2048), kept as WebP.
- Both files must be imported with `meshes/force_disable_compression=true`, or the numbers above are lost.

Nobody is bare: `under__579` and, on a woman, `under__21` are always worn where nothing lies over them.

Everything is CC0 (public domain): MakeHuman's own base mesh, skins, eyes and system assets, and these from
the MakeHuman community's library (makehumancommunity.org), named with thanks:

| Piece | What | By | Licence |
|---|---|---|---|
| `under__579` | simple Pants | vitalemarco | CC0 |
| `under__21` | Crude Bra | Joel Palmius | CC0 |
| `top__1763` | Mycenaean Tunic | WDG | CC0 |
| `top__657` | Male Chiton | Aethelraed_Unraed | CC0 |
| `top__1774` | 19th century rural people shirt | javherre | CC0 |
| `top__1187` | Fisherman Sweater | MargaretToigo | CC0 |
| `top__1849` | Leather Vest | namuhekam | CC0 |
| `top__144` | Germanic/Viking clothes | Aethelraed_Unraed | CC0 |
| `top__2617` | Tunic Viking | RehmanPolanski | CC0 |
| `top__3238` | Monk's robe | Donitz | CC0 |
| `top__143` | Viking dress | Aethelraed_Unraed | CC0 |
| `top__145` | Bronze Age female clothes | Aethelraed_Unraed | CC0 |
| `legs__27` | Crude Loose Pants | Joel Palmius | CC0 |
| `legs__1194` | Wool Pants | MargaretToigo | CC0 |
| `legs__2618` | Pants Viking | RehmanPolanski | CC0 |
| `feet__1700` | MJ Cloth Shoes | MargaretToigo | CC0 |
| `feet__1743` | Ankle Boots Male | MargaretToigo | CC0 |
| `feet__2548` | Male boots | culturalibre | CC0 |
| `feet__2619` | Boots Viking | RehmanPolanski | CC0 |
| `feet__130` | Topboots one | learning | CC0 |
| `feet__3184` | Kilt Hose | namuhekam | CC0 |
| `hands__1852` | Hand Gloves | MargaretToigo | CC0 |
| `head__24` | Crude Hat | Joel Palmius | CC0 |
| `head__78` | Newsboy cap | jujube | CC0 |
| `head__228` | Parthian Head Covering | brkurt | CC0 |
| `head__3235` | Monk's robe hood | Donitz | CC0 |
| `head__3237` | Monk's robe hood off | Donitz | CC0 |
| `cape__2406` | Hero cape 3 | culturalibre | CC0 |
| `cape__2411` | Hero cape 2 | culturalibre | CC0 |
| `cape__2048` | Heroine cape 1 | culturalibre | CC0 |
| `neck__73` | scarf | jujube | CC0 |
| `face__2510` | Eyepatch | culturalibre | CC0 |
| `hair__short02` | short02 | MakeHuman system assets | CC0 |
| `hair__short03` | short03 | MakeHuman system assets | CC0 |
| `hair__short04` | short04 | MakeHuman system assets | CC0 |
| `hair__2892` | mhair02 | culturalibre | CC0 |
| `hair__2445` | Hair 05 | culturalibre | CC0 |
| `hair__afro01` | afro01 | MakeHuman system assets | CC0 |
| `hair__long01` | long01 | MakeHuman system assets | CC0 |
| `hair__ponytail01` | ponytail01 | MakeHuman system assets | CC0 |
| `hair__2893` | fhair01 | culturalibre | CC0 |
| `hair__174` | junglebookhair | sonntag78 | CC0 |
| `hair__1471` | O4saken long01 | punkduck | CC0 |
| `hair__200` | Four Strand Braid | brkurt | CC0 |
| `hair__1334` | Unkempt French Braid 01 variation | Elvaerwyn | CC0 |
| `hair__2477` | Brown hair with bun and red velvet tie | RehmanPolanski | CC0 |
| `hair__3542` | Messy Bun | Umongus | CC0 |
| `hair__2616` | Scalp Viking | RehmanPolanski | CC0 |
| `hair__bob01` | bob01 | MakeHuman system assets | CC0 |
| `hair__1669` | Blunt Bob | MargaretToigo | CC0 |
| `hair__braid01` | braid01 | MakeHuman system assets | CC0 |
| `beard__877` | Beard Sigmund - wip | grinsegold | CC0 |
| `beard__2356` | Faun beard | culturalibre | CC0 |
| `beard__2614` | Beard Viking | RehmanPolanski | CC0 |
| `beard__2615` | Moustache Viking | RehmanPolanski | CC0 |

## Faces, ages and skins

`man.glb` and `woman.glb` carry blend shapes `mid`, `old`, `f1` to `f7` (other MakeHuman heads, as differences
from the body's: `scripts/make_people.py` `FACES`). `skins/<age>_<people>_<male|female>.webp` are MakeHuman's
own skins (CC0), made half size by `scripts/make_people_skins.py`.
