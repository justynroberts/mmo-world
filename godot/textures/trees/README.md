# Trees

From [Poly Haven](https://polyhaven.com) but for the broad leaves, all CC0 (public domain), 1K:

- `jolcham_oak_bark_01_*.jpg` and `pine_bark_*.jpg`: the textures of those names (colour, normal, roughness).
- `broadleaf_cards.png`: four leafy boughs made by `tools/make_tree_cards.gd --leaves DIR` from the two single
  leaves of [ambientCG](https://ambientcg.com)'s `LeafSet005` (CC0; its 1K colour and opacity pictures): a twig
  with lesser twigs either side and about 110 whole leaves along them, 2048 across. (Before 2026-12-29 they
  were Poly Haven's `jacaranda_tree` sprays, whose feathery leaves blurred into one another at any distance
  and made crowns look painted; `--from DIR` without `--leaves` still makes those.)
- `fir_cards.png`: the twig scans of the model `fir_tree_01`, colour and cut-out in one picture, each twig then
  made a bough by `tools/make_tree_cards.gd --firs`: itself with a dozen smaller copies of itself either side of
  its stem (the scan as it was is kept in `godot/tools/src/fir_twigs_scan.png`, which Godot does not import).

The trees themselves are grown in `scripts/terrain_trees.gd`; no tree model is used.
