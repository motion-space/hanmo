"""Bake the Cycles materials from brushes.blend, without the lamps or any view-dependent shine."""
from pathlib import Path
import sys

import bpy

HERE = Path(__file__).resolve().parent
MODELS = HERE / "BrushModels"


def bake(scene):
    bpy.context.window.scene = scene
    bpy.context.window.view_layer = scene.view_layers["Dry"]
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.cycles.device = "CPU"
    bpy.ops.object.select_all(action="DESELECT")
    target = bpy.data.images.new(scene.name + " materials", width=1024, height=2048, alpha=False)
    # One representative of each turned material. Keep the original fibre coordinates
    # as the shader input while baking to a separate layout. Margins protect the mips.
    regions = [("Tuft | Belly", 0, 896), ("Lacquered shaft", 896, 1792),
               ("Horn | Flared socket" if scene.name == "dou" else "Horn | Socket", 1792, 1952),
               ("Binding | Lip", 1952, 2008), ("Thread | Ground", 2008, 2048)]
    for name, top, bottom in regions:
        obj = next(o for o in scene.objects if o.name.startswith(name))
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        mesh = obj.data
        sides = mesh.polygons[0].vertices[3]
        rows = len(mesh.vertices) // sides
        layer = mesh.uv_layers.new(name="Atlas")
        mesh.uv_layers.active = layer
        for face in mesh.polygons:
            col = face.index % sides
            for i in face.loop_indices:
                j = mesh.loops[i].vertex_index
                u = (col + int(j % sides != col)) / sides
                v = (j // sides) / (rows - 1)
                if name == "Lacquered shaft":
                    # Ignore both end faces under the socket and the horn cap.
                    a = mesh.vertices[0].co.x
                    b = mesh.vertices[-1].co.x
                    v = (mesh.vertices[j].co.x - a) / (b - a)
                layer.data[i].uv = ((4 + u * 1016) / 1024, 1 - (top + 4 + v * (bottom - top - 8)) / 2048)
        material = obj.active_material.copy()
        obj.active_material = material
        tree = material.node_tree
        nodes = tree.nodes
        if name == "Tuft | Belly":
            source = nodes.new("ShaderNodeUVMap")
            source.uv_map = "Fibre direction"
            for link in list(tree.links):
                if link.from_node.type == "TEX_COORD" and link.from_socket.name == "UV":
                    tree.links.new(source.outputs[0], link.to_socket)
            # The directional falloff used by the fixed Cycles camera is lit live instead.
            form = next(n for n in nodes if n.label == "Form")
            form.inputs[0].default_value = 0
        base = nodes.get("Principled BSDF").inputs["Base Color"].links[0].from_socket
        emit = nodes.new("ShaderNodeEmission")
        tree.links.new(base, emit.inputs["Color"])
        tree.links.new(emit.outputs[0], nodes.get("Material Output").inputs["Surface"])
        node = nodes.new("ShaderNodeTexImage")
        node.image = target
        nodes.active = node

    bpy.ops.object.bake(type="EMIT", margin=3, uv_layer="Atlas", use_clear=True)
    scene.render.image_settings.file_format = "JPEG"
    scene.render.image_settings.quality = 94
    scene.render.image_settings.color_mode = "RGB"
    target.save_render(str(MODELS / f"{scene.name}.jpg"), scene=scene)


args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
source = Path(args[0]).resolve() if args else HERE / "brushes.blend"
bpy.ops.wm.open_mainfile(filepath=str(source))
MODELS.mkdir(exist_ok=True)
for name in args[1:] or ("xiaokai", "zhongkai", "dakai", "dou"):
    bake(bpy.data.scenes[name])
