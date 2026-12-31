#!/bin/sh
# Fetches what `face_from_photo.py` needs, once, into .face/ (not kept in the repository): a Python of its own with
# MediaPipe and OpenCV, and MediaPipe's model of the marks of a face.
set -e
cd "$(dirname "$0")/.."
mkdir -p .face
if command -v uv >/dev/null 2>&1; then
    uv venv -q -p 3.12 .face/venv
    uv pip install -q -p .face/venv/bin/python mediapipe opencv-python numpy scipy
else
    python3 -m venv .face/venv
    .face/venv/bin/pip install -q mediapipe opencv-python numpy scipy
fi
[ -f .face/face_landmarker.task ] || curl -sL -o .face/face_landmarker.task \
    https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task
echo "ready: scripts/face_from_photo.sh PHOTO OUT.png"
