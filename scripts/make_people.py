# Makes one of `godot/models/people`'s bodies with everything it can wear (`godot/models/people/README.md`):
#   PEOPLE_SRC=DIR blender -b --python scripts/make_people.py -- OUT.glb male|female 1024 $(cat scripts/people_set.txt)
# Needs Blender with the MPFB extension (MakeHuman), and in DIR: `pack/x`, MakeHuman's system assets unpacked,
# and `lib/<number>/`, each community asset named by number in the set (its .mhclo, .obj, .mhmat and pictures).
# An item is slot:name, the name a system asset's or a community asset's number. The order of the set is the
# order of the bits in `terrain_figure.gd` (tops, legs, feet, hands: one bit each, from 0): add at the end of a slot's
# run only with the lists there changed to match.
import bpy, sys, os, glob, json
argv = sys.argv[sys.argv.index("--") + 1:]
out, sex, size = argv[0], argv[1], int(argv[2])
HERE = os.environ.get("PEOPLE_SRC", os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(HERE, "pack", "x"); L = os.path.join(HERE, "lib")
bpy.ops.preferences.addon_enable(module="bl_ext.blender_org.mpfb")
from bl_ext.blender_org.mpfb.services.humanservice import HumanService
from bl_ext.blender_org.mpfb.services.targetservice import TargetService
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)
male = sex == "male"
macro = TargetService.get_default_macro_info_dict()
macro.update({"gender": 1.0 if male else 0.0, "age": 0.5, "muscle": 0.6 if male else 0.5, "weight": 0.5, "proportions": 0.6, "height": 0.5})
macro["race"] = {"asian": 0.0, "caucasian": 1.0, "african": 0.0}
base = HumanService.create_human(scale=0.1, macro_detail_dict=macro)
rig = HumanService.add_builtin_rig(base, "game_engine", import_weights=True)
skin = "young_caucasian_male" if male else "young_caucasian_female"
HumanService.set_character_skin(os.path.join(P, "skins", skin, skin + ".mhmat"), base, skin_type="GAMEENGINE")
base.name = "body"
def deleted(f):
    got = set(); on = False
    for line in open(f, errors="replace"):
        t = line.split()
        if not t: continue
        if t[0] == "delete_verts": on = True; continue
        if on:
            if not (t[0].isdigit()): on = False; continue
            k = 0
            while k < len(t):
                if k + 2 < len(t) and t[k + 1] == "-":
                    got.update(range(int(t[k]), int(t[k + 2]) + 1)); k += 3
                else:
                    got.add(int(t[k])); k += 1
    return got
bits = [0] * len(base.data.vertices)
about = {"pieces": []}
bit = 0
unlisted = []
def add(slot, what, asset_type, hides):
    global bit
    if what.isdigit():
        found = sorted(glob.glob(os.path.join(L, what, "*.mhclo")))
        if not found: print("NONE", what); return
        f = found[0]
    else:
        f = os.path.join(P, {"Hair": "hair", "Eyes": "eyes", "Eyebrows": "eyebrows", "Eyelashes": "eyelashes"}.get(asset_type, "clothes"), what, what + ".mhclo")
    before = set(bpy.data.objects)
    try:
        HumanService.add_mhclo_asset(f, base, asset_type=asset_type, subdiv_levels=0, material_type="GAMEENGINE")
    except Exception as e:
        print("FAILED", slot, what, repr(e)); return
    new = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
    if not new: print("NOTHING", what); return
    name = "%s__%s" % (slot, what)
    new[0].name = name
    row = {"name": name, "slot": slot, "bit": -1}
    if hides:
        gone = deleted(f)
        for v in gone:
            if v < len(bits): bits[v] |= 1 << bit
        row["bit"] = bit; row["listed"] = len(gone); bit += 1
        if len(gone) < 40: unlisted.append((new[0], row["bit"]))
    about["pieces"].append(row)
    print("ADDED", name, len(new[0].data.vertices), row["bit"])
add("eyes", "high-poly", "Eyes", False)
add("brows", "eyebrow001" if male else "eyebrow006", "Eyebrows", False)
add("lashes", "eyelashes01", "Eyelashes", False)
for item in argv[3:]:
    slot, what = item.split(":")
    add(slot, what, "Hair" if slot in ("hair", "beard") else "Clothes", slot in ("top", "legs", "feet", "hands"))
TargetService.bake_targets(base)
# A garment that came without a list of the body it covers: every corner of the body from which a line straight
# out meets it close by, less the outermost ring of those (so no skin is lost at a cuff or a hem).
from mathutils.bvhtree import BVHTree
import bmesh
dg = bpy.context.evaluated_depsgraph_get()
bm = bmesh.new(); bm.from_mesh(base.data); bm.verts.ensure_lookup_table(); bm.normal_update()
for ob, b in unlisted:
    gm = bmesh.new(); gm.from_mesh(ob.data); gm.transform(ob.matrix_world)
    tree = BVHTree.FromBMesh(gm)
    cov = set()
    for v in bm.verts:
        co = base.matrix_world @ v.co
        nn = (base.matrix_world.to_3x3() @ v.normal).normalized()
        hit = tree.ray_cast(co - nn * 0.002, nn, 0.05)
        if hit[0] is not None: cov.add(v.index)
    keep = set(i for i in cov if all(e.other_vert(bm.verts[i]).index in cov for e in bm.verts[i].link_edges))
    for i in keep: bits[i] |= 1 << b
    print("COVERED", ob.name, len(cov), len(keep))
    gm.free()
bm.free()
made = [v.co.copy() for v in base.data.vertices]
was = base.data.attributes.new("was", "INT", "POINT")
for i in range(len(base.data.vertices)): was.data[i].value = i
# Other faces and ages of the same person: each made as a person of its own, and what differs from this one
# above the neck kept, to be laid over the body and whatever is worn on the head as a shape of its own.
import mathutils
FACES = [("mid", {"age": 0.7}, None, []), ("old", {"age": 0.9}, None, []),
    ("f1", {}, {"asian": 0.0, "caucasian": 0.0, "african": 1.0}, []), ("f2", {}, {"asian": 1.0, "caucasian": 0.0, "african": 0.0}, []),
    ("f3", {}, None, [("head-round", 0.8), ("l-cheek-volume-incr", 0.7), ("r-cheek-volume-incr", 0.7), ("nose-scale-horiz-incr", 0.5), ("chin-width-incr", 0.5), ("neck-double-incr", 0.3)]),
    ("f4", {}, None, [("head-rectangular", 0.7), ("head-scale-horiz-decr", 0.5), ("nose-scale-vert-incr", 0.6), ("chin-height-incr", 0.6), ("l-cheek-bones-incr", 0.6), ("r-cheek-bones-incr", 0.6), ("l-cheek-volume-decr", 0.5), ("r-cheek-volume-decr", 0.5)]),
    ("f5", {}, None, [("head-square", 0.8), ("chin-prominent-incr", 0.7), ("chin-bones-incr", 0.7), ("nose-hump-incr", 0.8), ("nose-volume-incr", 0.5), ("forehead-scale-vert-decr", 0.4)]),
    ("f6", {}, None, [("head-invertedtriangular", 0.7), ("chin-triangle", 0.7), ("nose-scale-horiz-decr", 0.5), ("nose-point-up", 0.6), ("l-eye-scale-incr", 0.5), ("r-eye-scale-incr", 0.5), ("mouth-scale-horiz-decr", 0.4)]),
    ("f7", {}, None, [("head-diamond", 0.7), ("nose-flaring-incr", 0.7), ("nose-width1-incr", 0.6), ("mouth-scale-horiz-incr", 0.6), ("mouth-lowerlip-volume-incr", 0.6), ("l-ear-wing-incr", 0.6), ("r-ear-wing-incr", 0.6)])]
arm = rig.data
neck_z = (rig.matrix_world @ arm.bones["neck_01"].head_local).z
head_z = (rig.matrix_world @ arm.bones["head"].head_local).z
print("NECK", neck_z, head_z)
def smooth(a, b, x):
    t = min(1.0, max(0.0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
shapes = {}
for name, change, race, details in FACES:
    m = dict(macro); m.update(change)
    m["race"] = race if race else dict(macro["race"])
    other = HumanService.create_human(scale=0.1, macro_detail_dict=m)
    for target, weight in details:
        try:
            TargetService.load_target(other, TargetService.target_full_path(target), weight=weight, name=target)
        except Exception as e:
            print("NO TARGET", target, repr(e))
    TargetService.bake_targets(other)
    moved = [other.data.vertices[i].co - made[i] for i in range(len(made))]
    bpy.data.objects.remove(other)
    # (Another person stands taller or shorter: the head is taken as it sits on its own neck.)
    ring = [moved[i] for i in range(13380) if abs(made[i].z - neck_z) < 0.015]
    off = sum(ring, mathutils.Vector()) / max(1, len(ring))
    shapes[name] = [(moved[i] - off) * smooth(neck_z - 0.01, head_z, made[i].z) for i in range(len(made))]
    print("FACE", name, max(d.length for d in shapes[name][:13380]))
near = mathutils.kdtree.KDTree(13380)
for i in range(13380): near.insert(made[i], i)
near.balance()
lo = base.data.attributes.new("hide_lo", "FLOAT", "POINT"); hi = base.data.attributes.new("hide_hi", "FLOAT", "POINT")
for i, b in enumerate(bits):
    lo.data[i].value = float(b & 0xFFFFF); hi.data[i].value = float(b >> 20)
for o in bpy.data.objects:
    if o.type != "MESH": continue
    bpy.context.view_layer.objects.active = o
    if o.data.shape_keys:
        with bpy.context.temp_override(object=o, active_object=o):
            bpy.ops.object.shape_key_remove(all=True, apply_mix=True)
    for m in list(o.modifiers):
        if m.type == "SUBSURF": o.modifiers.remove(m)
    for m in list(o.modifiers):
        if m.type == "MASK":
            if o is base and "elper" not in m.name and "elper" not in (m.vertex_group or ""):
                print("MASK DROPPED", m.name, m.vertex_group); o.modifiers.remove(m); continue
            print("MASK APPLIED", o.name, m.name, m.vertex_group)
            with bpy.context.temp_override(object=o, active_object=o):
                bpy.ops.object.modifier_apply(modifier=m.name)
    tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
    if o is not base and tris > 9000:
        d = o.modifiers.new("less", "DECIMATE"); d.ratio = 9000.0 / tris
        arm = [m for m in o.modifiers if m.type == "ARMATURE"]
        with bpy.context.temp_override(object=o, active_object=o):
            while o.modifiers[0].name != "less": bpy.ops.object.modifier_move_up(modifier="less")
            bpy.ops.object.modifier_apply(modifier="less")
        print("LESS", o.name, tris, "->", sum(len(p.vertices) - 2 for p in o.data.polygons))
# the bits ride in a second set of UVs
me = base.data
uv = me.uv_layers.new(name="hide")
lo = me.attributes["hide_lo"]; hi = me.attributes["hide_hi"]
for loop in me.loops:
    uv.data[loop.index].uv = (lo.data[loop.vertex_index].value, hi.data[loop.vertex_index].value)
me.attributes.remove(me.attributes["hide_lo"]); me.attributes.remove(me.attributes["hide_hi"])
print("BODY", len(me.vertices), "bits", bit)
for o in bpy.data.objects:
    if o.type != "MESH": continue
    me2 = o.data
    if o is base:
        idx = [me2.attributes["was"].data[i].value for i in range(len(me2.vertices))]
        moves = {name: [shapes[name][i] for i in idx] for name in shapes}
    else:
        if max(v.co.z for v in me2.vertices) < neck_z: continue
        found = [near.find_n(v.co, 5) for v in me2.vertices]
        moves = {}
        for name in shapes:
            sh = shapes[name]; out_m = []
            for hits in found:
                tot = 0.0; d = mathutils.Vector()
                for co, i, dist in hits:
                    w = 1.0 / (dist * dist + 1e-6); tot += w; d += sh[i] * w
                out_m.append(d / tot)
            moves[name] = out_m
        if max(max(d.length for d in moves[name]) for name in moves) < 0.0008: continue
    o.shape_key_add(name="Basis")
    for name in shapes:
        k = o.shape_key_add(name=name)
        for i, d in enumerate(moves[name]): k.data[i].co = me2.vertices[i].co + d
    print("SHAPED", o.name)
base.data.attributes.remove(base.data.attributes["was"])
for img in bpy.data.images:
    most = size * 2 if "skin" in img.name.lower() or "diffuse" in img.name.lower() and "caucasian" in (img.filepath or "").lower() else size
    print("IMG", img.name, img.filepath, tuple(img.size), most)
    if img.size[0] > most or img.size[1] > most:
        w, h = img.size; k = most / max(w, h)
        img.scale(max(1, int(w * k)), max(1, int(h * k)))
bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", export_apply=False, export_yup=True, export_animations=False, export_skins=True, export_image_format="WEBP", export_image_quality=88, export_attributes=False, export_morph=True, export_morph_normal=False, export_morph_tangent=False, export_try_sparse_sk=True)
json.dump(about, open(out[:-4] + ".json", "w"))
print("WROTE", out)
