# The skins of `godot/models/people/skins`, three ages of three peoples for a man and a woman, out of MakeHuman's
# own (CC0): blender -b --python scripts/make_people_skins.py -- PACK OUTDIR   (PACK: its system assets unpacked)
import bpy, sys, os, glob
argv = sys.argv[sys.argv.index("--") + 1:]
sc = bpy.context.scene
sc.render.image_settings.file_format = "WEBP"; sc.render.image_settings.quality = 86; sc.render.image_settings.color_mode = "RGB"
sc.view_settings.view_transform = "Standard"
for age in ["young", "middleage", "old"]:
    for race in ["caucasian", "asian", "african"]:
        for sex in ["male", "female"]:
            d = os.path.join(argv[0], "skins", "%s_%s_%s" % (age, race, sex))
            f = glob.glob(os.path.join(d, "*diffuse*.png"))[0]
            img = bpy.data.images.load(f)
            if img.size[0] > 2048: img.scale(2048, 2048)
            out = os.path.join(argv[1], "%s_%s_%s.webp" % (age, race, sex))
            img.save_render(out, scene=sc)
            print("SKIN", out, tuple(img.size))
