#!/usr/bin/env python3
"""A photographed face, laid out as the skin of the game's people is, to be worn over it.

    face_from_photo.py PHOTO OUT.png          the face in PHOTO, as a patch of the skin's picture (and OUT.json:
                                              the colour of their skin and eyes, as photographed)
    face_from_photo.py --layout HEAD_DIR      (once, when the head changes) from `godot/tools/face_head.gd`'s
                                              head.png and head.json

It finds the marks of the face (MediaPipe's 478: `scripts/face_setup.sh` fetches it and its model) in the
photograph and, once, in a picture of the game's own head seen from the front. The photograph is drawn over
that picture, each triangle of it between three marks going where those three are on the head; then every
triangle of the head that faces the front is drawn into its place on the skin from what now lies over it. The
patch is always the same piece of the skin's picture (`rect` in `scripts/face_layout.npz`, which
`terrain_figure.gd` `FACE_RECT` repeats); outside the face, and where the head turns away, it is clear.
"""
import json, os, sys
import numpy as np
import cv2
import mediapipe as mp
from scipy.spatial import Delaunay

HERE = os.path.dirname(os.path.abspath(__file__))
LAYOUT = os.path.join(HERE, "face_layout.npz")
MODEL = os.environ.get("FACE_MODEL", os.path.join(HERE, "..", ".face", "face_landmarker.task"))
PATCH = 512
EVEN = 0.4  # what stands for "as the skin about it" in the patch: `person_skin.gdshader` `EVEN`
OVAL = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136,
        172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
EYES = [[33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246],
        [362, 382, 381, 380, 374, 373, 390, 249, 263, 466, 388, 387, 386, 385, 384, 398]]
MOUTH = [78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191]
MARKS = 468  # the rest are the irises


def marks(picture):
    """Where the marks of the one face in a picture are, in dots: or None."""
    options = mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_path=MODEL), num_faces=1)
    with mp.tasks.vision.FaceLandmarker.create_from_options(options) as finder:
        found = finder.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(picture, cv2.COLOR_BGR2RGB)))
    if not found.face_landmarks:
        return None
    h, w = picture.shape[:2]
    return np.array([[m.x * w, m.y * h] for m in found.face_landmarks[0]], dtype=np.float32)


def tri_draw(src_img, src, dst, out, weight=None, into=None):
    """Draws the triangle `src` of a picture into the triangle `dst` of another."""
    h, w = out.shape[:2]
    x, y, bw, bh = cv2.boundingRect(dst.astype(np.float32))
    x0, y0, x1, y1 = max(x, 0), max(y, 0), min(x + bw + 1, w), min(y + bh + 1, h)
    if x1 <= x0 or y1 <= y0 or abs(cv2.contourArea(src.astype(np.float32))) < 0.05:
        return
    move = cv2.getAffineTransform(src.astype(np.float32), (dst - [x0, y0]).astype(np.float32))
    piece = cv2.warpAffine(src_img, move, (x1 - x0, y1 - y0), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT_101)
    inside = np.zeros((y1 - y0, x1 - x0), np.uint8)
    cv2.fillConvexPoly(inside, np.round(dst - [x0, y0]).astype(np.int32), 1)
    take = inside > 0
    if into is not None:
        take &= into[y0:y1, x0:x1] < (weight if weight is not None else 1.0)
        into[y0:y1, x0:x1][take] = weight if weight is not None else 1.0
    out[y0:y1, x0:x1][take] = piece[take]


SHAPES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "face_shapes.json")


def build(at):
    """How a face is made, from its marks: widths and lengths against each other, so its size and how far off it
    was do not come into it."""
    far = lambda a, b: float(np.linalg.norm(at[a] - at[b]))
    high, cheeks = far(10, 152), far(234, 454)
    return [cheeks / high, far(172, 397) / cheeks, far(58, 288) / cheeks, far(48, 278) / cheeks, far(168, 2) / high,
            far(61, 291) / cheeks, far(17, 152) / high, far(133, 362) / far(33, 263), far(10, 168) / high]


def shapes(head_dir):
    """Once, when the head's shapes change: how each of them is made, for a photograph to be set against."""
    made = []
    for n in range(64):
        path = os.path.join(head_dir, "shape_%d.png" % n)
        if not os.path.exists(path):
            break
        at = marks(cv2.imread(path))
        if at is None:
            sys.exit("no face found in " + path)
        made.append(build(at))
    json.dump(made, open(SHAPES, "w"))
    print("shapes:", len(made))


def layout(head_dir):
    head = cv2.imread(os.path.join(head_dir, "head.png"))
    at = marks(head)
    if at is None:
        sys.exit("no face found in the head's own picture")
    size = head.shape[0]
    corners = np.array(json.load(open(os.path.join(head_dir, "head.json")))["corners"], dtype=np.float64).reshape(-1, 3, 5)
    # How squarely each triangle faces the front (1) or is edge on (0); the picture is `across` metres wide.
    across = float(json.load(open(os.path.join(head_dir, "head.json")))["across"])
    p = corners[:, :, 0:3].copy()
    p[:, :, 0:2] *= across
    p[:, :, 1] *= -1.0
    normal = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
    facing = np.abs(normal[:, 2]) / np.maximum(np.linalg.norm(normal, axis=1), 1e-12)
    corners[:, :, 0:2] *= size
    # The piece of the skin's picture the face is on: where the triangle nearest the eye at each mark is. (Behind
    # the face lie the inside of the mouth and the sockets of the eyes, which are elsewhere in that picture.)
    seen = []
    for m in at[:MARKS]:
        a, b, c = corners[:, 0, :2], corners[:, 1, :2], corners[:, 2, :2]
        d = (b[:, 1] - c[:, 1]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 1] - c[:, 1])
        d = np.where(np.abs(d) < 1e-9, 1e-9, d)
        w0 = ((b[:, 1] - c[:, 1]) * (m[0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (m[1] - c[:, 1])) / d
        w1 = ((c[:, 1] - a[:, 1]) * (m[0] - c[:, 0]) + (a[:, 0] - c[:, 0]) * (m[1] - c[:, 1])) / d
        w2 = 1.0 - w0 - w1
        inside = np.where((w0 >= 0) & (w1 >= 0) & (w2 >= 0))[0]
        if len(inside):
            z = w0[inside] * corners[inside, 0, 2] + w1[inside] * corners[inside, 1, 2] + w2[inside] * corners[inside, 2, 2]
            seen.append(corners[inside[np.argmax(z)], :, 3:5].mean(0))
    uv = np.array(seen)
    lo, hi = np.percentile(uv, 4, axis=0), np.percentile(uv, 96, axis=0)
    pad = (hi - lo) * 0.14
    rect = np.array([lo[0] - pad[0], lo[1] - pad[1], hi[0] + pad[0], hi[1] + pad[1]])
    keep = ((corners[:, :, 3:5] >= rect[0:2]) & (corners[:, :, 3:5] <= rect[2:4])).all(axis=(1, 2)) & (facing > 0.08)
    np.savez_compressed(LAYOUT, rect=rect, marks=at[:MARKS], corners=corners[keep].astype(np.float32), facing=facing[keep].astype(np.float32), size=size)
    print("layout written:", LAYOUT, "FACE_RECT", [round(float(r), 4) for r in rect], int(keep.sum()), "triangles")


def patch(photo_path, out_path):
    lay = np.load(LAYOUT)
    rect, head_marks, size = lay["rect"], lay["marks"], int(lay["size"])
    photo = cv2.imread(photo_path)
    if photo is None:
        sys.exit("cannot read " + photo_path)
    # Big enough to find a face in, no bigger than is any use.
    most = max(photo.shape[:2])
    if most > 1600:
        photo = cv2.resize(photo, None, fx=1600 / most, fy=1600 / most, interpolation=cv2.INTER_AREA)
    all_marks = marks(photo)
    if all_marks is None:
        sys.exit("no face found in the photograph")
    at = all_marks[:MARKS]
    # The photograph over the head's own picture, mark on mark.
    over = np.zeros((size, size, 3), np.uint8)
    for tri in Delaunay(head_marks).simplices:
        tri_draw(photo, at[tri], head_marks[tri], over)
    # How much of it shows: all of it well inside the marks, less and less to nothing at their edge.
    shows = np.zeros((size, size), np.uint8)
    cv2.fillConvexPoly(shows, cv2.convexHull(np.round(head_marks).astype(np.int32)), 255)
    edge = size / 16.0
    rise = np.clip((cv2.distanceTransform(shows, cv2.DIST_L2, 5) - edge * 0.35) / edge, 0.0, 1.0)
    shows = (rise * rise * (3.0 - 2.0 * rise) * 255.0).astype(np.uint8)
    # Then each triangle of the head that faces the front, into its place on the skin: the squarest on first
    # where two would lie on the same place, and those turning away fainter.
    to = (lay["corners"][:, :, 3:5] - rect[0:2]) / (rect[2:4] - rect[0:2]) * PATCH
    out = np.zeros((PATCH, PATCH, 3), np.uint8)
    alpha = np.zeros((PATCH, PATCH), np.uint8)
    done = np.zeros((PATCH, PATCH), np.float32)
    done_a = np.zeros((PATCH, PATCH), np.float32)
    for k in np.argsort(-lay["facing"]):
        f = float(lay["facing"][k])
        src = lay["corners"][k][:, 0:2]
        tri_draw(over, src, to[k], out, f, done)
        tri_draw(shows, src, to[k], alpha, f, done_a)
    turn = np.clip((done - 0.07) / 0.13, 0.0, 1.0)
    alpha = alpha.astype(np.float32) / 255.0 * turn
    alpha = cv2.GaussianBlur(alpha, (0, 0), 1.5)
    # What is kept is not the photograph's colours but how each place differs from the skin about it: the
    # photograph over a blurred copy of itself (as light, not as the numbers a picture is stored in). The game
    # puts that over the chosen skin's own colour, so the face is the colour of the neck it sits on however
    # the photograph was lit, and brows, lips, lines and freckles are all still there. 1 is kept as `EVEN`.
    solid = alpha > 0.6
    middling = out[solid].mean(0) if solid.any() else np.array([128.0, 128.0, 128.0])
    has = (done > 0).astype(np.float32)[..., None]
    light = (out.astype(np.float32) / 255.0) ** 2.2
    broad = PATCH / 4.0  # broad enough that a beard, a flush or the hollows of a face are still "differences"
    about = cv2.GaussianBlur(light * has, (0, 0), broad) / np.maximum(cv2.GaussianBlur(has, (0, 0), broad), 1e-4)[..., None]
    differs = np.where(has > 0, light / np.maximum(about, 0.004), 1.0)
    filled = (np.clip(differs * EVEN, 0.0, 1.0) ** (1.0 / 2.2)) * 255.0
    rgba = np.dstack([filled.clip(0, 255), alpha * 255.0]).astype(np.uint8)
    cv2.imwrite(out_path, rgba)
    # And what the photograph says of them besides: the colour of their skin (as lit) and of their eyes (the
    # ring of each iris, the pupil and any glint left out), for whoever chooses the rest to go by.
    said = {"skin": [float(v) / 255.0 for v in middling[::-1]]}
    if len(all_marks) >= 478:
        ring = []
        for mid, rim in [(468, 469), (473, 474)]:
            r = float(np.linalg.norm(all_marks[mid] - all_marks[rim]))
            yy, xx = np.mgrid[0:photo.shape[0], 0:photo.shape[1]]
            far = np.hypot(xx - all_marks[mid][0], yy - all_marks[mid][1])
            ring.append(photo[(far > r * 0.5) & (far < r * 0.9)])
        iris = np.concatenate(ring).astype(np.float32)
        light = iris.sum(1)
        iris = iris[(light > np.percentile(light, 25)) & (light < np.percentile(light, 85))]
        said["eyes"] = [float(v) / 255.0 for v in iris.mean(0)[::-1]]
    # Their hair's colour, from a band above the brow; and whether it is grey: less coloured than their skin
    # is in the same light (a lamp makes grey hair brown, but skin browner).
    high = float(np.linalg.norm(all_marks[10] - all_marks[152]))
    up = (all_marks[10] - all_marks[152]) / high
    across = np.array([-up[1], up[0]])
    band = []
    for a in np.linspace(0.08, 0.3, 12):
        for b in np.linspace(-0.3, 0.3, 24):
            x, y = (all_marks[10] + up * high * a + across * high * b).astype(int)
            if 0 <= x < photo.shape[1] and 0 <= y < photo.shape[0]:
                band.append(photo[y, x][::-1] / 255.0)
    if len(band) > 40:
        hair = np.array(band).mean(0)
        skin = np.array([photo[int(all_marks[k][1]), int(all_marks[k][0])][::-1] / 255.0 for k in (50, 280, 151)]).mean(0)
        coloured = lambda c: float((c.max() - c.min()) / max(c.max(), 1e-3))
        said["hair"] = [float(v) for v in hair]
        said["grey"] = coloured(hair) < coloured(skin) * 0.8
    # And which of the head's shapes theirs is nearest (each measure counted by how much the shapes differ in it).
    if os.path.exists(SHAPES):
        made = np.array(json.load(open(SHAPES)))
        apart = (made - np.array(build(all_marks))) / np.maximum(made.std(0), 1e-4)
        said["face"] = int(np.argmin((apart ** 2).sum(1)))
        said["face_off"] = [round(float(v), 2) for v in np.sqrt((apart ** 2).mean(1))]
    json.dump(said, open(os.path.splitext(out_path)[0] + ".json", "w"))
    print("face written:", out_path)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--shapes":
        shapes(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "--layout":
        layout(sys.argv[2])
    elif len(sys.argv) == 3:
        patch(sys.argv[1], sys.argv[2])
    else:
        sys.exit(__doc__)
