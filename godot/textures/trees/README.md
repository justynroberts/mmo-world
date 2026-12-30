# Trees

From [Poly Haven](https://polyhaven.com) but for the broad leaves and their bark, all CC0 (public domain), 1K:

- `pine_bark_*.jpg`: the texture of that name (colour, normal, roughness).
- `furrowed_bark_*.jpg`: [ambientCG](https://ambientcg.com)'s `Bark012` (CC0), its colour darkened in the furrows
  by its own occlusion picture. (Before 2026-12-30 broad-leaved trunks wore Poly Haven's `jolcham_oak_bark_01`,
  a bark in patches of moss and lichen that read as blotched plaster on a trunk seen across a wood.)
- `broadleaf_cards.png`: four leafy boughs made by `tools/make_tree_cards.gd --leaves DIR` from the two single
  leaves of [ambientCG](https://ambientcg.com)'s `LeafSet005` (CC0; its 1K colour and opacity pictures): a twig
  with lesser twigs either side and about 110 whole leaves along them, 2048 across. (Before 2026-12-29 they
  were Poly Haven's `jacaranda_tree` sprays, whose feathery leaves blurred into one another at any distance
  and made crowns look painted; `--from DIR` without `--leaves` still makes those.)
- `fir_cards.png`: the twig scans of the model `fir_tree_01`, colour and cut-out in one picture, each twig then
  made a bough by `tools/make_tree_cards.gd --firs`: itself with a dozen smaller copies of itself either side of
  its stem (the scan as it was is kept in `godot/tools/src/fir_twigs_scan.png`, which Godot does not import).

The trees themselves are grown in `scripts/terrain_trees.gd`; no tree model is used.
