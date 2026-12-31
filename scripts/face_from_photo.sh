#!/bin/sh
# A photographed face as a patch of the game's skin: `face_from_photo.py`, with what `face_setup.sh` fetched.
here="$(cd "$(dirname "$0")" && pwd)"
[ -x "$here/../.face/venv/bin/python" ] || { echo "run scripts/face_setup.sh first" >&2; exit 3; }
exec "$here/../.face/venv/bin/python" "$here/face_from_photo.py" "$@" 2>&1
