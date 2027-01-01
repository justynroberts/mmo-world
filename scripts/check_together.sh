#!/usr/bin/env bash
# A voxel-server and three copies of the real game: two walk into the cave together and dig, a third comes when they
# have done, and all must end with the ground the server has, which must be there when it is started again. About a minute and a half. With a folder given they play in windows
# and put pictures there; without, nothing is drawn, which is easier on the machine.
set -uo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
if [ -n "${1:-}" ]; then how="--audio-driver Dummy --resolution 960x540"; shots="--shots $1"; else how="--headless"; shots=""; fi
port=47870
cargo build --release -q -p voxel-net || exit 1
target/release/voxel-server --square --listen "127.0.0.1:$port" --world "$out/world" --check > "$out/server" &
server=$!
trap 'kill $server 2>/dev/null' EXIT
for _ in $(seq 40); do grep -q key "$out/server" && break; sleep 0.25; done
key="$(sed -n 's/.*key //p' "$out/server" | head -1)"
play() { godot --path godot $how --script res://tools/check_together.gd -- --square --join "127.0.0.1:$port" --server-key "$key" --guest --role "$1" $shots > "$out/$1" 2>&1; }
play lead & a=$!
play follow & b=$!
bad=0
wait $a || bad=1
wait $b || bad=1
play late || bad=1
for _ in $(seq 12); do sleep 1; done # the server says what it has every ten seconds
grep -hE '^(ok|FAIL|INFO)|SCRIPT ERROR' "$out/lead" "$out/follow" "$out/late"
grep -E 'step takes|joins' "$out/server"
have="$(sed -n 's/.*now //p' "$out/server" | tail -1)"
echo "server's ground: $have"
for who in lead follow late; do
  theirs="$(sed -n "s/^GROUND $who //p" "$out/$who")"
  if [ -n "$have" ] && [ "$theirs" = "$have" ]; then echo "ok    $who has the same"; else echo "FAIL  $who has ${theirs:-nothing}"; bad=1; fi
done
# Stopped and started again, it has the same world.
kill $server; wait $server
target/release/voxel-server --square --listen "127.0.0.1:$port" --world "$out/world" --check > "$out/again" &
server=$!
for _ in $(seq 80); do grep -q now "$out/again" && break; sleep 0.25; done
again="$(sed -n 's/.*now //p' "$out/again" | tail -1)"
if [ -s "$out/world" ] && [ "$again" = "$have" ]; then echo "ok    the server started again has the same ($(wc -c < "$out/world" | tr -d ' ') bytes)"; else echo "FAIL  started again it has ${again:-nothing}"; bad=1; fi
[ $bad = 0 ] && echo "all as it should be" || echo "something is wrong: see $out"
exit $bad
