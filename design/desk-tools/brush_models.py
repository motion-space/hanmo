"""Fit editable shafts to the four Blender scenes and export indexed meshes for Metal/WebGL.
Run with Blender, from the repository root. No changes to the Cycles originals.
"""
from math import atan2, tau
from pathlib import Path
import struct
import runpy
import sys

import bpy

HERE = Path(__file__).resolve().parent
MODELS = HERE / "BrushModels"
MATERIALS = {
    "Polished horn": 2, "Ebonite shadow": 2,
    "Polished brass": 3, "Spun gilt": 3, "Gold powder": 3, "Vermilion silk": 4,
}


def wrap(shaft, start, radius):
    """U goes round once, seam down the back. V and U use the same world-space scale."""
    mesh = shaft.data
    layer = mesh.uv_layers.new(name="Lacquer")
    for face in mesh.polygons:
        angles = [atan2(mesh.vertices[i].co.y, mesh.vertices[i].co.z) / tau + 0.5 for i in face.vertices]
        seam = max(angles) - min(angles) > 0.5
        for loop, u in zip(face.loop_indices, angles):
            x = mesh.vertices[mesh.loops[loop].vertex_index].co.x
            layer.data[loop].uv = (u + int(seam and u < 0.5), 1 - (x - start) / (tau * radius))
    mesh.uv_layers.active = layer


def export(scene):
    def part(prefix):
        return next(o for o in scene.objects if o.name.startswith(prefix))

    shaft = part("Lacquered shaft")
    lip = min(v.co.x for v in part("Binding | Lip").data.vertices)
    start = max(v.co.x for v in part("Binding | Foot").data.vertices)
    end = min(v.co.x for v in part("Horn | End cap").data.vertices)
    length = max(v.co.x for v in part("Horn | End cap").data.vertices)
    radius = max(v.co.y for v in shaft.data.vertices)
    wrap(shaft, start, radius)
    # The original lettering reads from the cap toward the tip. The editor holds the
    # brush upright, so turn the powder inlay through half a turn in the tangent plane.
    inlay = part("Inlay").data
    span = min(v.co.x for v in inlay.vertices) + max(v.co.x for v in inlay.vertices)
    for v in inlay.vertices:
        v.co.x, v.co.y = span - v.co.x, -v.co.y
    inlay.update()

    # Keep the artist's original profile and length in each scene. The camera
    # frames the actual tip and ferrule; it never changes the tuft.
    collar = max(v.co.y for v in part("Binding | Lip").data.vertices)
    tip = min(v.co.x for v in part("Tuft | Belly").data.vertices)

    verts, indices, seen = bytearray(), [], {}

    def vertex(v, mat, u=0, t=0):
        # 16-byte stride. Keep sub-pixel resolution across the narrow metal bindings.
        x, y, z = v.co
        packed = struct.pack("<4h4b2e", round(80*x), round(1600*y), round(1600*z), mat,
                             *(round(127*n) for n in v.normal), 0, u, t)
        if packed not in seen:
            seen[packed] = len(seen)
            verts.extend(packed)
        return seen[packed]

    for obj in sorted(scene.objects, key=lambda o: o.name):
        if obj.type != "MESH":
            continue
        mesh = obj.data
        if obj.name.startswith("Inlay"):
            # Only the exposed face of the gold powder / lacquer is visible.
            mat = 5 if obj.active_material.name == "Evergreen lacquer" else 6
            for tri in mesh.loop_triangles:
                if tri.normal.z > 0.7:
                    indices.extend(vertex(mesh.vertices[i], mat) for i in tri.vertices)
            continue
        # Isolated Cycles guard fibres are thinner than a pixel on the rest.
        # Take their detail from the baked fibre field. Keep every point in the
        # original continuous 220-sided tuft instead of subsampling stray hairs.
        if obj.name.startswith("Tuft | Tapered"):
            continue
        sides = mesh.polygons[0].vertices[3]
        rows = len(mesh.vertices) // sides
        assert sides in (96, 220) and len(mesh.vertices) == sides * rows
        mat = 0 if obj.name.startswith("Tuft") else 1 if obj == shaft else MATERIALS[obj.active_material.name]
        prev = []
        for j in range(rows):
            ring = []
            for k in range(sides + 1):
                v = mesh.vertices[j * sides + k % sides]
                t = j / (rows - 1)
                if obj == shaft:
                    x0 = mesh.vertices[0].co.x
                    t = (v.co.x - x0) / (mesh.vertices[-1].co.x - x0)
                ring.append(vertex(v, mat, k / sides, t))
            for a, b, c, d in zip(prev, prev[1:], ring, ring[1:]):
                indices.extend((a, b, d, a, d, c))
            prev = ring
    assert 0 < len(seen) < 65536 and max(indices) < len(seen)
    header = struct.pack("<4sII7f8x", b"HMB2", len(seen), len(indices), length, lip, start, radius, end, tip, collar)
    data = header + verts + struct.pack(f"<{len(indices)}H", *indices)
    (MODELS / f"{scene.name}.brush").write_bytes(data)
    print(scene.name, len(seen), "vertices,", len(indices)//3, "triangles,", len(data), "bytes")


args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
source = Path(args[0]).resolve() if args else HERE / "brushes.blend"
bpy.ops.wm.open_mainfile(filepath=str(source))
MODELS.mkdir(exist_ok=True)
for name in ("xiaokai", "zhongkai", "dakai", "dou"):
    export(bpy.data.scenes[name])
if len(args) > 1:
    target = Path(args[1]).resolve()
    assert target != source
    # An editable studio file, not part of the app. Build the original two
    # bodies once, instance each carving, and cut the actual seven print masks.
    masks = HERE.parents[1] / "apps/ios/Hanmo/Seals"
    art = runpy.run_path(str(HERE.parent / "seal" / "render_art.py"), init_globals={"MASKS": str(masks)})
    bodies = {}
    for name, w, d in art["SEALS"]:
        if name.startswith("blank"):
            continue
        scene = bpy.data.scenes.new("seal-" + name)
        bpy.context.window.scene = scene
        scene.render.engine = "CYCLES"
        if w not in bodies:
            stone = art["seal"](w, d, art["jade"]("Jade"))
            bodies[w] = (stone, stone.children[0])
        else:
            base, lion = bodies[w]
            stone = art["link"](base.copy())
            art["link"](lion.copy()).parent = stone
        art["cut_face"](stone, w, d, name + ".png", True)
        art["lamp"]((-2.6, -2.2, 5.5), 300, 3.0)
        art["camera"]((0, 0), 3.8, 3.8, 1024)
        eye = scene.camera
        eye.location = (4, -7, 4)
        from mathutils import Vector
        eye.rotation_euler = (Vector((0, 0, 1.3)) - eye.location).to_track_quat("-Z", "Y").to_euler()
    bpy.context.window.scene = bpy.data.scenes["zhongkai"]
    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=str(target), compress=True)
