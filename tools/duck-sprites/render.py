import bpy, sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import glass
args = sys.argv[sys.argv.index("--") + 1:]
duck, out, first, last, step, size, cx, cy, half = args[0], args[1], int(args[2]), int(args[3]), float(args[4]), int(args[5]), float(args[6]), float(args[7]), float(args[8])
yaw = float(args[9]) if len(args) > 9 else 0
pitch = float(args[10]) if len(args) > 10 else 0
s = bpy.context.scene
import math
collection = bpy.data.collections["ducks"].children[duck]
members = list(collection.all_objects)
roots = [o for o in members if o.parent is None or o.parent not in members]
if yaw or pitch:
    pivot = bpy.data.objects.new("duck.pivot", None)
    s.collection.objects.link(pivot)
    pivot.location = roots[0].matrix_world.translation.copy()
    pivot.rotation_mode = 'XYZ'
    bpy.context.view_layer.update()
    for root in roots:
        root.parent = pivot
        root.matrix_parent_inverse = pivot.matrix_world.inverted()
    pivot.rotation_euler = (math.radians(pitch), 0, math.radians(yaw))
    bpy.context.view_layer.update()
for o in s.objects:
    if o.name.startswith("bg"):
        o.hide_render = True
for c in bpy.data.collections["ducks"].children:
    c.hide_render = c.name != duck
s.render.film_transparent = True
s.render.image_settings.media_type = 'IMAGE'
s.render.image_settings.file_format = 'PNG'
s.render.image_settings.color_mode = 'RGBA'
s.render.use_border = True
s.render.use_crop_to_border = True
s.render.border_min_x, s.render.border_max_x = cx - half, cx + half
s.render.border_min_y, s.render.border_max_y = cy - half, cy + half
s.render.resolution_x = s.render.resolution_y = int(round(size / (2 * half)))
s.render.resolution_percentage = 100
os.makedirs(out, exist_ok=True)
masks = out + "-glass"
glassy = glass.setup(s, duck, masks)
count = int(round((last - first) / step)) + 1
for index in range(count):
    time = first + index * step
    frame = int(time)
    s.frame_set(frame, subframe=time - frame)
    s.render.filepath = os.path.join(out, "%04d.png" % index)
    bpy.ops.render.render(write_still=True)
    if glassy:
        glass.collect(masks, "%04d.png" % index)
print("DONE", duck, s.render.resolution_x)
