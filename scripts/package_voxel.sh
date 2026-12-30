#!/usr/bin/env bash
# Package the voxel game for other people to play: an app that opens on a start screen (play alone, or a server
# to join), its server field filled in with SERVER if one is given.
#   scripts/package_voxel.sh [SERVER]            -> dist/mmo-world-mac.zip   (Apple silicon)
#   scripts/package_voxel.sh --windows [SERVER]  -> dist/mmo-world-windows.zip (cross-built: see package_windows.sh)
# Needs Godot on the PATH and its export templates for the same version. The Mac app is signed with a Developer ID
# and notarised when the certificate and the notarytool keychain profile are there (as package_godot.sh does).
set -euo pipefail
cd "$(dirname "$0")/.."
windows=""
if [ "${1:-}" = "--windows" ]; then windows=1; shift; fi
server="${1:-}"
printf '%s' "$server" > godot/default_server.txt
version=$(date -u +%Y%m%d.%H%M%S)
echo "$version" > godot/version.txt
trap 'rm -f godot/default_server.txt godot/version.txt' EXIT
mkdir -p dist
if [ -n "$windows" ]; then
  CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc cargo build --release -p mmo-godot --target x86_64-pc-windows-gnu
  mkdir -p godot/bin
  cp -f target/x86_64-pc-windows-gnu/release/mmo_godot.dll godot/bin/
  rm -rf dist/voxel-windows dist/mmo-world-windows.zip dist/mmo-world
  mkdir -p dist/voxel-windows
  godot --headless --path godot --export-release "Voxel Windows" ../dist/voxel-windows/mmo-world.exe
  [ -f dist/voxel-windows/mmo-world.exe ] || { echo "export failed (see above)" >&2; exit 1; }
  [ -f dist/voxel-windows/mmo_godot.dll ] || cp -f godot/bin/mmo_godot.dll dist/voxel-windows/
  (cd dist && mv voxel-windows mmo-world && zip -qr mmo-world-windows.zip mmo-world && mv mmo-world voxel-windows)
  echo "dist/mmo-world-windows.zip (version $version${server:+, server $server})"
  exit 0
fi
scripts/build_godot.sh release
rm -f dist/mmo-world.zip dist/mmo-world-mac.zip
godot --headless --path godot --export-release "Voxel macOS" ../dist/mmo-world.zip
[ -f dist/mmo-world.zip ] || { echo "export failed (see above)" >&2; exit 1; }
identity=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)
if [ -n "$identity" ]; then
  work=$(mktemp -d)
  ditto -x -k dist/mmo-world.zip "$work"
  app=$(find "$work" -maxdepth 1 -name '*.app' | head -1)
  codesign --force --timestamp --options runtime --sign "$identity" "$app"/Contents/Frameworks/*.dylib
  codesign --force --timestamp --options runtime --sign "$identity" "$app"
  codesign --verify --strict --deep "$app"
  rm dist/mmo-world.zip
  ditto -c -k --keepParent "$app" dist/mmo-world.zip
  profile="${NOTARY_KEYCHAIN_PROFILE:-notarytool}"
  if xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
    xcrun notarytool submit dist/mmo-world.zip --keychain-profile "$profile" --wait | tee "$work/notary.log"
    grep -q "status: Accepted" "$work/notary.log" || { echo "notarisation failed" >&2; exit 1; }
    xcrun stapler staple "$app"
    rm dist/mmo-world.zip
    ditto -c -k --keepParent "$app" dist/mmo-world.zip
  else
    echo "signed as $identity, not notarised: no notarytool keychain profile \"$profile\"" >&2
  fi
  rm -rf "$work"
fi
mv dist/mmo-world.zip dist/mmo-world-mac.zip
echo "dist/mmo-world-mac.zip (version $version${server:+, server $server})"
