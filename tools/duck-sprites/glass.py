import bpy, os, glob

TINTS = {
    "blue": (0.36, 0.78, 0.86),
    "clear": (0.74, 0.80, 0.90),
}
EDGES = {
    "blue": (0.10, 0.40, 0.48),
    "clear": (0.42, 0.30, 0.16),
}
CENTER = 0.38
TINT_AMOUNT = 0.8
GLASS_PARTS = ("head", "hair")


def style(duck):
    return ("blue", "clear", "yellow")[(int(duck.split(".")[1]) - 1) // 3]


def enabled(duck):
    return style(duck) in TINTS


def node(nt, kind, **values):
    n = nt.nodes.new(kind)
    for key, value in values.items():
        setattr(n, key, value)
    return n


def patch(material, tint, edge):
    nt = material.node_tree
    output = nt.nodes.new("ShaderNodeOutputAOV")
    output.aov_name = "glass"
    output.inputs["Value"].default_value = 1.0
    names = ("frost", "white", "Mix Shader", "Mix (Legacy)", "Mix (Legacy).001")
    if not all(nt.nodes.get(name) for name in names):
        return
    attribute = node(nt, "ShaderNodeAttribute", attribute_type="OBJECT", attribute_name="duck_glass")
    factor = nt.nodes["Mix (Legacy).001"].outputs["Color"]
    opacity = node(nt, "ShaderNodeMath", operation="MULTIPLY_ADD")
    nt.links.new(factor, opacity.inputs[0])
    opacity.inputs[1].default_value = 1.0 - CENTER
    opacity.inputs[2].default_value = CENTER
    choose = node(nt, "ShaderNodeMix", data_type="FLOAT")
    nt.links.new(attribute.outputs["Fac"], choose.inputs["Factor"])
    choose.inputs["A"].default_value = 1.0
    nt.links.new(opacity.outputs["Value"], choose.inputs["B"])
    nt.links.new(choose.outputs["Result"], output.inputs["Value"])

    mix = nt.nodes["Mix Shader"]
    frost = nt.nodes["frost"]
    emission = node(nt, "ShaderNodeEmission")
    emission.inputs["Color"].default_value = (*tint, 1.0)
    emission.inputs["Strength"].default_value = 1.0
    amount = node(nt, "ShaderNodeMath", operation="MULTIPLY")
    nt.links.new(attribute.outputs["Fac"], amount.inputs[0])
    amount.inputs[1].default_value = TINT_AMOUNT
    center = node(nt, "ShaderNodeMixShader")
    nt.links.new(amount.outputs["Value"], center.inputs["Fac"])
    nt.links.new(frost.outputs["BSDF"], center.inputs[1])
    nt.links.new(emission.outputs["Emission"], center.inputs[2])
    nt.links.new(center.outputs["Shader"], mix.inputs[1])

    white = nt.nodes["white"]
    source = white.inputs["Color"].links[0].from_socket
    darken = node(nt, "ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY")
    nt.links.new(attribute.outputs["Fac"], darken.inputs["Factor"])
    nt.links.new(source, darken.inputs["A"])
    darken.inputs["B"].default_value = (*edge, 1.0)
    nt.links.new(darken.outputs["Result"], white.inputs["Color"])


def setup(scene, duck, masks):
    if not enabled(duck):
        return False
    collection = bpy.data.collections["ducks"].children[duck]
    meshes = [o for o in collection.all_objects if o.type == "MESH"]
    for o in meshes:
        o["duck_glass"] = 1.0 if o.name.split(".")[0] in GLASS_PARTS else 0.0
    layer = scene.view_layers[0]
    if "glass" not in layer.aovs:
        aov = layer.aovs.add()
        aov.name = "glass"
        aov.type = "VALUE"
    materials = {slot.material for o in meshes for slot in o.material_slots if slot.material and slot.material.use_nodes}
    for material in materials:
        patch(material, TINTS[style(duck)], EDGES[style(duck)])
    tree = bpy.data.node_groups.new("duckglass", "CompositorNodeTree")
    tree.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    layers = tree.nodes.new("CompositorNodeRLayers")
    layers.scene = scene
    layers.layer = layer.name
    result = tree.nodes.new("NodeGroupOutput")
    tree.links.new(layers.outputs["Image"], result.inputs[0])
    files = tree.nodes.new("CompositorNodeOutputFile")
    files.directory = masks
    files.file_name = "mask"
    files.format.media_type = "IMAGE"
    files.format.file_format = "PNG"
    files.format.color_mode = "BW"
    files.format.color_depth = "16"
    files.format.color_management = "OVERRIDE"
    files.format.view_settings.view_transform = "Raw"
    files.file_output_items.new("FLOAT", "glass")
    tree.links.new(layers.outputs["glass"], files.inputs["glass"])
    scene.compositing_node_group = tree
    scene.render.use_compositing = True
    os.makedirs(masks, exist_ok=True)
    return True


def collect(masks, name):
    written = sorted(glob.glob(os.path.join(masks, "mask*.png")), key=os.path.getmtime)
    if written:
        os.replace(written[-1], os.path.join(masks, name))
