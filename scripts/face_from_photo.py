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


def marks(picture, deep=False):
    """Where the marks of the one face in a picture are, in dots: or None. `deep`: with how far off each is as
    well (in the same dots, less being nearer)."""
    options = mp.tasks.vision.FaceLandmarkerOptions(base_options=mp.tasks.BaseOptions(model_asset_path=MODEL), num_faces=1)
    with mp.tasks.vision.FaceLandmarker.create_from_options(options) as finder:
        found = finder.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(picture, cv2.COLOR_BGR2RGB)))
    if not found.face_landmarks:
        return None
    h, w = picture.shape[:2]
    if deep:
        return np.array([[m.x * w, m.y * h, m.z * w] for m in found.face_landmarks[0]], dtype=np.float32)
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


FIT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "godot", "models", "people", "face_fit.json")
OVAL = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58,
        132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
# The marks a head is fitted by: round the face, the eyes, brows, nose, mouth, chin and cheeks.
CONTROL = OVAL + [33, 133, 362, 263, 159, 145, 386, 374, 70, 105, 107, 336, 334, 300, 1, 2, 98, 327, 168, 6, 197, 48, 278, 61, 291, 0, 17,
                  13, 14, 199, 175, 50, 280, 205, 425, 187, 411, 117, 346]
NECK = np.array([0.0, -0.055, -0.03])  # from a mark of the jaw to the one under it on the neck
REACH = 0.028  # metres: how far round each mark what is done there is felt (`TerrainFigure.FIT_REACH`)
MORE = float(os.environ.get('FACE_MORE', '1.5'))
UNIT = 0.00002  # metres to one of the whole numbers a fit is kept in


def head_marks(head_dir):
    """Where each mark is on the head itself, in metres from its bone (x to its left as seen, y up, z towards
    whoever looks at it); nan where a mark is on nothing."""
    head = cv2.imread(os.path.join(head_dir, "head.png"))
    at = marks(head)
    if at is None:
        sys.exit("no face found in the head's own picture")
    told = json.load(open(os.path.join(head_dir, "head.json")))
    size, across = head.shape[0], float(told["across"])
    corners = np.array(told["corners"], dtype=np.float64).reshape(-1, 3, 5)
    a, b, c = corners[:, 0, :2], corners[:, 1, :2], corners[:, 2, :2]
    d = (b[:, 1] - c[:, 1]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 1] - c[:, 1])
    d = np.where(np.abs(d) < 1e-12, 1e-12, d)
    out = np.full((MARKS, 3), np.nan)
    for k, m in enumerate(at[:MARKS] / size):
        w0 = ((b[:, 1] - c[:, 1]) * (m[0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (m[1] - c[:, 1])) / d
        w1 = ((c[:, 1] - a[:, 1]) * (m[0] - c[:, 0]) + (a[:, 0] - c[:, 0]) * (m[1] - c[:, 1])) / d
        w2 = 1.0 - w0 - w1
        inside = np.where((w0 >= 0) & (w1 >= 0) & (w2 >= 0))[0]
        if len(inside):
            z = w0[inside] * corners[inside, 0, 2] + w1[inside] * corners[inside, 1, 2] + w2[inside] * corners[inside, 2, 2]
            out[k] = [(m[0] - 0.5) * across + told["middle"][0] - told["head"][0], (0.5 - m[1]) * across + told["middle"][1] - told["head"][1],
                      z.max() - told["head"][2]]
        else:
            # Just off the head's edge as seen (the jaw's line): the edge nearest it.
            mids = corners[:, :, :2].mean(1)
            near = np.argmin(((mids - m) ** 2).sum(1))
            out[k] = [(mids[near][0] - 0.5) * across + told["middle"][0] - told["head"][0],
                      (0.5 - mids[near][1]) * across + told["middle"][1] - told["head"][1], corners[near, :, 2].mean() - told["head"][2]]
    return out


def fit_head(head_dir, who):
    """Once for each body, when the head changes: where the marks a head is fitted by are on it."""
    at = head_marks(head_dir)
    if np.isnan(at[CONTROL]).any():
        sys.exit("a mark the fit goes by is on nothing: %s" % [k for k in CONTROL if np.isnan(at[k]).any()])
    told = json.load(open(FIT)) if os.path.exists(FIT) else {}
    # And under each mark of the jaw, one on the neck, which goes out as the jaw over it does: a full face has a
    # full neck, and a jaw let out over the same neck is a head on a stalk.
    # (Which marks those are is settled by the man's head, made first, and the same for the woman's.)
    if who == "man":
        told["under"] = [CONTROL.index(k) for k in OVAL if at[k][1] < at[13][1]]
    told[who] = [[round(float(v), 5) for v in at[k]] for k in CONTROL] + [[round(float(v), 5) for v in at[CONTROL[k]] + NECK] for k in told["under"]]
    told["reach"], told["unit"] = REACH, UNIT
    if who == "man":
        told["all"] = [[round(float(v), 5) for v in p] for p in np.nan_to_num(at, nan=9.0)]
    json.dump(told, open(FIT, "w"))
    print("fit:", who, len(CONTROL), "marks")


def fit(photo):
    """How the head is to be pushed to be shaped as the face in a photograph is: for each of `CONTROL`, a push
    (x, y, z in `UNIT`s) that `TerrainWorld.warp` spreads round it. None if there is nothing to go by."""
    if not os.path.exists(FIT):
        return None
    told = json.load(open(FIT))
    head = np.array(told["all"])
    theirs = marks(photo, deep=True)
    if theirs is None:
        return None
    theirs = theirs[:MARKS] * np.array([1.0, -1.0, -1.0])
    ok = head[:, 0] < 8.0
    # Theirs turned, moved and sized to lie on the head's as nearly as it will (so which way they faced and
    # how far off they were do not come into it): what is left is how they differ.
    laid = laid_on(theirs[ok], head[ok])
    back = np.full_like(theirs, 9.0)
    back[ok] = laid
    laid = back
    # Then sized again so the eyes are as far apart as the head's, and put eye on eye: the head keeps its
    # skull and its eyes, and a face that is broad or narrow about them shows as one (laid on as a whole, a
    # full face came out as small features in a usual face).
    eyes = [33, 133, 362, 263]
    size = float(np.linalg.norm(head[33] - head[263]) / np.linalg.norm(laid[33] - laid[263]))
    size = min(max(size, 0.82), 1.22)
    laid = (laid - laid[eyes].mean(0)) * size + head[eyes].mean(0)
    at = np.array(told["man"])
    push = (laid - head)[CONTROL] * np.array([1.0, 1.0, 0.5])  # how deep is the least sure of the three
    push = np.vstack([push, push[told["under"]] * np.array([0.7, 0.0, 0.4])])
    # A face is nearly the same either side, and what is not is mostly which way they were turned: each mark's
    # push is evened with that of the one across from it.
    across = np.array([np.argmin(np.linalg.norm(at - p * np.array([-1.0, 1.0, 1.0]), axis=1)) for p in at])
    mirrored = push[across] * np.array([-1.0, 1.0, 1.0])
    push = push * 0.5 + mirrored * 0.5
    # A little more than was measured: a likeness is in how a face differs from most, and the marks are
    # found shyer of the usual than the face is.
    push *= MORE
    long = np.linalg.norm(push, axis=1, keepdims=True)
    push *= np.minimum(1.0, 0.035 / np.maximum(long, 1e-9))
    # What to put at each mark so that, spread and summed, the push at every mark is the one wanted.
    k = np.exp(-((at[:, None] - at[None]) ** 2).sum(2) / (2.0 * REACH * REACH))
    weights = np.linalg.solve(k + 0.1 * np.eye(len(at)), push)
    return [int(v) for v in np.clip(np.round(weights / UNIT), -32767, 32767).reshape(-1)]


def laid_on(a, b):
    """Marks `a` turned, moved and sized to lie on `b` as nearly as they will."""
    ma, mb = a.mean(0), b.mean(0)
    u, s, vt = np.linalg.svd((b - mb).T @ (a - ma))
    flip = np.diag([1.0] * (a.shape[1] - 1) + [np.sign(np.linalg.det(u @ vt))])
    return (a - ma) @ (u @ flip @ vt).T * ((s * np.diag(flip)).sum() / ((a - ma) ** 2).sum()) + mb


def check(photo_path, head_path):
    """How far a head's marks (a picture of it from the front) are from a photograph's, laid on each other:
    over all of them and over those round the face, as hundredths of the distance between the eyes."""
    theirs = marks(cv2.imread(photo_path), deep=True)
    head = marks(cv2.imread(head_path), deep=True)
    if theirs is None or head is None:
        sys.exit("no face found")
    theirs, head = theirs[:MARKS], head[:MARKS]
    laid = laid_on(theirs, head)
    four = [33, 133, 362, 263]
    laid = (laid - laid[four].mean(0)) * float(np.linalg.norm(head[33] - head[263]) / np.linalg.norm(laid[33] - laid[263])) + head[four].mean(0)
    eyes = float(np.linalg.norm(head[33] - head[263]))
    off = np.linalg.norm((laid - head)[:, :2], axis=1) / eyes * 100.0
    print("off: all %.2f  round the face %.2f  eyes brows nose mouth %.2f  worst %.1f" % (
        off.mean(), off[OVAL].mean(), off[[k for k in CONTROL if k not in OVAL]].mean(), off.max()))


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
    # Below the eyes little is given up at the edge (a beard, the jaw and the cheeks are there); above them
    # more, where the edge is the hair's line and whatever hangs over it.
    far = cv2.distanceTransform(shows, cv2.DIST_L2, 5)
    low, top = size / 40.0, size / 16.0
    rows = np.arange(size, dtype=np.float32)[:, None]
    down = np.clip((rows - head_marks[168][1]) / max(float(head_marks[2][1] - head_marks[168][1]), 1.0), 0.0, 1.0)
    rise = np.clip((far - top * 0.35) / top, 0.0, 1.0) * (1.0 - down) + np.clip((far - low * 0.2) / low, 0.0, 1.0) * down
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
    broad = PATCH / float(os.environ.get("FACE_BROAD", "4.0"))  # broad enough that a beard, a flush or the hollows of a face are still "differences"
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
    fitted = fit(photo)
    if fitted is not None:
        said["fit"] = fitted
    json.dump(said, open(os.path.splitext(out_path)[0] + ".json", "w"))
    print("face written:", out_path)


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--check":
        check(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 4 and sys.argv[1] == "--fit":
        fit_head(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "--shapes":
        shapes(sys.argv[2])
    elif len(sys.argv) == 3 and sys.argv[1] == "--layout":
        layout(sys.argv[2])
    elif len(sys.argv) == 3:
        patch(sys.argv[1], sys.argv[2])
    else:
        sys.exit(__doc__)
