#!/usr/bin/env bash
# A voxel-server keeping the 16 km country and three copies of the real game in it: one digs a hole and fells a
# tree, one stands by and must see both, a third comes when it is done and must find both; then the server is
# started again and a fourth must find them still. Two or three minutes. With a folder given they play in windows;
# without, nothing is drawn, which is easier on the machine.
set -uo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
if [ -n "${1:-}" ]; then how="--resolution 960x540"; else how="--headless"; fi
port=47871
cargo build --release -q -p voxel-net || exit 1
target/release/voxel-server --country --listen "127.0.0.1:$port" --world "$out/world" > "$out/server" &
server=$!
trap 'kill $server 2>/dev/null' EXIT
for _ in $(seq 240); do grep -q key "$out/server" && break; sleep 0.25; done
key="$(sed -n 's/.*key //p' "$out/server" | head -1)"
play() { godot --path godot $how --script res://tools/check_country.gd -- --country --join "127.0.0.1:$port" --server-key "$key" --role "$1" > "$out/$2" 2>&1; }
play digger digger & a=$!
play watcher watcher & b=$!
bad=0
wait $a || bad=1
wait $b || bad=1
play late late || bad=1
# Stopped and started again, it has the same country.
kill $server; wait $server
target/release/voxel-server --country --listen "127.0.0.1:$port" --world "$out/world" > "$out/again" &
server=$!
for _ in $(seq 240); do grep -q key "$out/again" && break; sleep 0.25; done
key="$(sed -n 's/.*key //p' "$out/again" | head -1)"
play late again || bad=1
grep -hE '^(ok|FAIL|INFO)|SCRIPT ERROR' "$out/digger" "$out/watcher" "$out/late" "$out/again"
grep -hE 'joins|fells|saved' "$out/server" "$out/again" | tail -12
have="$(sed -n 's/^GROUND digger //p' "$out/digger")"
echo "the digger's ground: ${have:-nothing}"
for who in watcher late again; do
  theirs="$(sed -n "s/^GROUND late //p; s/^GROUND watcher //p" "$out/$who")"
  if [ -n "$have" ] && [ "$theirs" = "$have" ]; then echo "ok    $who has the same"; else echo "FAIL  $who has ${theirs:-nothing}"; bad=1; fi
done
[ $bad = 0 ] && echo "all as it should be" || echo "something is wrong: see $out"
exit $bad
