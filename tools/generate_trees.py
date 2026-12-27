"""
Generate 4 low-poly European circuit tree variants + matching crossed billboard
impostor LOD meshes in Blender 4.0.2 (bpy) and export them as glTF 2.0 (.glb).

Outputs under --output-dir (default: assets/models/trees):
    tree_pine_tall.glb       (~16.0 m, tiered conifer, ~220-320 tris)
    tree_pine_tall_lod.glb   (crossed silhouette impostor, 8-12 tris)
    tree_spruce_mid.glb      (~12.2 m, fuller conical spruce, ~180-280 tris)
    tree_spruce_mid_lod.glb  (crossed silhouette impostor, 8-12 tris)
    tree_broadleaf.glb       (~13.8 m, multi-cluster deciduous, ~240-360 tris)
    tree_broadleaf_lod.glb   (crossed silhouette impostor, 8-12 tris)
    tree_understory.glb      (~5.4 m, bushy sapling/shrub, ~120-180 tris)
    tree_understory_lod.glb  (crossed silhouette impostor, 8-12 tris)

Material slots: TreeBark, TreeFoliage.
Origin at ground center (min_z = 0.0 in Blender -> min_y = 0.0 in Godot).
"""

import argparse
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    parser = argparse.ArgumentParser()
    parser.add_argument("--output-dir", default="assets/models/trees")
    parser.add_argument("--preview-dir", default="")
    return parser.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_mat(name, rgba, roughness=0.84):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = rgba
        bsdf.inputs["Metallic"].default_value = 0.0
        bsdf.inputs["Roughness"].default_value = roughness
        if "Specular IOR Level" in bsdf.inputs:
            bsdf.inputs["Specular IOR Level"].default_value = 0.18
    mat.diffuse_color = rgba
    return mat


def create_materials():
    return {
        "TreeBark": make_mat("TreeBark", (0.16, 0.12, 0.09, 1.0), roughness=0.92),
        "TreeFoliage": make_mat("TreeFoliage", (0.14, 0.27, 0.12, 1.0), roughness=0.82),
    }


def add_cylinder_segment(bm, p0, p1, r0, r1, segs=6, mat_index=0, cap_bottom=True, cap_top=True):
    d = p1 - p0
    length = d.length
    if length < 1e-4:
        return
    z_axis = d.normalized()
    up_ref = Vector((1.0, 0.0, 0.0)) if abs(z_axis.z) > 0.92 else Vector((0.0, 0.0, 1.0))
    x_axis = up_ref.cross(z_axis).normalized()
    y_axis = z_axis.cross(x_axis).normalized()

    ring0, ring1 = [], []
    for k in range(segs):
        ang = (float(k) / float(segs)) * math.tau
        ca, sa = math.cos(ang), math.sin(ang)
        dir_r = x_axis * ca + y_axis * sa
        ring0.append(bm.verts.new(p0 + dir_r * r0))
        ring1.append(bm.verts.new(p1 + dir_r * r1))

    for k in range(segs):
        kn = (k + 1) % segs
        f = bm.faces.new((ring0[k], ring0[kn], ring1[kn], ring1[k]))
        f.material_index = mat_index
    if cap_bottom:
        fb = bm.faces.new(list(reversed(ring0)))
        fb.material_index = mat_index
    if cap_top:
        ft = bm.faces.new(ring1)
        ft.material_index = mat_index


def add_tiered_bough(bm, center_z, r_bottom, r_top, height, segs=7, droop=0.35, wobble=0.14, rng=None, mat_index=1):
    """Build one organic conifer tier skirt (flared, slightly scalloped) as closed low-poly volume."""
    bot_ring, mid_ring = [], []
    top_v = bm.verts.new((0.0, 0.0, center_z + height))
    bot_c = bm.verts.new((0.0, 0.0, center_z + droop * 0.25))

    for k in range(segs):
        ang = (float(k) / float(segs)) * math.tau
        w = 1.0 + ((rng.uniform(-wobble, wobble)) if rng else 0.0)
        ca, sa = math.cos(ang), math.sin(ang)
        # Alternate subtle scallop drop so bough silhouettes look leafy rather than flat cones.
        z_drop = -droop * (0.65 + 0.55 * (k % 2))
        bot_ring.append(bm.verts.new((ca * r_bottom * w, sa * r_bottom * w, center_z + z_drop)))
        wm = 1.0 + ((rng.uniform(-wobble * 0.6, wobble * 0.6)) if rng else 0.0)
        mid_ring.append(bm.verts.new((ca * r_top * wm, sa * r_top * wm, center_z + height * 0.52)))

    for k in range(segs):
        kn = (k + 1) % segs
        f1 = bm.faces.new((bot_ring[k], bot_ring[kn], mid_ring[kn], mid_ring[k]))
        f1.material_index = mat_index
        f2 = bm.faces.new((mid_ring[k], mid_ring[kn], top_v))
        f2.material_index = mat_index
        f3 = bm.faces.new((bot_ring[kn], bot_ring[k], bot_c))
        f3.material_index = mat_index


def add_foliage_cluster(bm, center, rx, ry, rz, subdiv=1, wobble=0.16, rng=None, mat_index=1):
    """Low-poly sculpted icosphere crown cluster for deciduous/understory foliage."""
    res = bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=1.0)
    verts = res["verts"]
    for v in verts:
        n = v.co.normalized()
        w = 1.0 + (rng.uniform(-wobble, wobble) if rng else 0.0)
        v.co = Vector((
            center.x + n.x * rx * w,
            center.y + n.y * ry * w,
            center.z + n.z * rz * w,
        ))
    vert_set = set(verts)
    for f in bm.faces:
        if all(vv in vert_set for vv in f.verts):
            f.material_index = mat_index


def finalize_tree_object(name, bm, mats, foliage_center, foliage_z_bias=0.35, use_custom_foliage_normals=True):
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mats["TreeBark"])
    obj.data.materials.append(mats["TreeFoliage"])
    bpy.context.scene.collection.objects.link(obj)

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

    # Snap exact min_z to 0.0 so bases rest flush on terrain.
    min_z = min(v.co.z for v in mesh.vertices)
    for v in mesh.vertices:
        v.co.z -= min_z
    mesh.update()

    # Smart non-overlapping UV0 unwrap.
    if not mesh.uv_layers:
        mesh.uv_layers.new(name="UVMap")
    mesh.uv_layers[0].name = "UVMap"
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02, correct_aspect=True, scale_to_bounds=True)
    bpy.ops.object.mode_set(mode="OBJECT")

    # Smooth shading across foliage & bark + custom radial/spherical normals on TreeFoliage loops!
    for p in mesh.polygons:
        p.use_smooth = True

    if use_custom_foliage_normals:
        if hasattr(mesh, "use_auto_smooth"):
            mesh.use_auto_smooth = True
            mesh.auto_smooth_angle = math.pi
        mesh.calc_normals_split()
        fc = Vector((foliage_center[0], foliage_center[1], foliage_center[2] - min_z))
        custom_normals = []
        for poly in mesh.polygons:
            if poly.material_index == 1:
                for loop_idx in poly.loop_indices:
                    v = mesh.vertices[mesh.loops[loop_idx].vertex_index].co
                    d = v - fc
                    if d.length < 1e-4:
                        d = Vector((0.0, 0.0, 1.0))
                    else:
                        d = d.normalized()
                    # Bias slightly upward so upper crown catches sky/sun softly.
                    d = (d + Vector((0.0, 0.0, foliage_z_bias))).normalized()
                    custom_normals.append(d)
            else:
                for loop_idx in poly.loop_indices:
                    custom_normals.append(mesh.loops[loop_idx].normal.copy())
        mesh.normals_split_custom_set(custom_normals)

    return obj


def build_pine_tall(mats):
    # ~16.2 m tall tiered European Scots/circuit pine (~240-300 tris).
    rng = random.Random(1001)
    bm = bmesh.new()

    # Tapered trunk with slight organic bend (4 segments)
    pts = [
        Vector((0.0, 0.0, 0.0)),
        Vector((0.08, -0.05, 4.0)),
        Vector((-0.04, 0.06, 8.5)),
        Vector((0.02, -0.02, 13.5)),
    ]
    rads = [0.36, 0.28, 0.20, 0.10]
    for i in range(len(pts) - 1):
        add_cylinder_segment(bm, pts[i], pts[i + 1], rads[i], rads[i + 1], segs=6, mat_index=0, cap_bottom=(i == 0), cap_top=(i == len(pts) - 2))

    # 6 tiered conifer boughs starting above eye level (~3.8 m) up to 16.2 m
    tiers = [
        (4.0, 2.75, 1.45, 2.8, 0.45),
        (5.9, 2.55, 1.32, 2.7, 0.40),
        (7.8, 2.25, 1.15, 2.6, 0.35),
        (9.6, 1.85, 0.92, 2.5, 0.28),
        (11.4, 1.42, 0.68, 2.5, 0.22),
        (13.2, 0.95, 0.38, 3.0, 0.16),
    ]
    for cz, rb, rt, h, dr in tiers:
        add_tiered_bough(bm, cz, rb, rt, h, segs=8, droop=dr, wobble=0.14, rng=rng, mat_index=1)

    return finalize_tree_object("tree_pine_tall", bm, mats, foliage_center=(0.0, 0.0, 8.6), foliage_z_bias=0.32)


def build_spruce_mid(mats):
    # ~12.4 m fuller conical European spruce (~210-260 tris).
    rng = random.Random(2002)
    bm = bmesh.new()

    add_cylinder_segment(bm, Vector((0, 0, 0)), Vector((0, 0, 4.5)), 0.30, 0.20, segs=6, mat_index=0, cap_bottom=True, cap_top=False)
    add_cylinder_segment(bm, Vector((0, 0, 4.5)), Vector((0, 0, 10.6)), 0.20, 0.08, segs=6, mat_index=0, cap_bottom=False, cap_top=True)

    tiers = [
        (2.1, 2.85, 1.65, 2.8, 0.50),
        (4.1, 2.55, 1.45, 2.7, 0.42),
        (6.0, 2.15, 1.18, 2.6, 0.35),
        (7.8, 1.65, 0.85, 2.5, 0.28),
        (9.5, 1.10, 0.44, 2.9, 0.20),
    ]
    for cz, rb, rt, h, dr in tiers:
        add_tiered_bough(bm, cz, rb, rt, h, segs=8, droop=dr, wobble=0.13, rng=rng, mat_index=1)

    return finalize_tree_object("tree_spruce_mid", bm, mats, foliage_center=(0.0, 0.0, 6.2), foliage_z_bias=0.30)


def build_broadleaf(mats):
    # ~13.8 m sculpted multi-cluster deciduous tree + branching trunk (~260-350 tris).
    rng = random.Random(3003)
    bm = bmesh.new()

    # Main trunk + 3 spreading upper limbs
    add_cylinder_segment(bm, Vector((0, 0, 0)), Vector((0.05, 0.04, 3.8)), 0.40, 0.28, segs=7, mat_index=0, cap_bottom=True, cap_top=False)
    add_cylinder_segment(bm, Vector((0.05, 0.04, 3.8)), Vector((0.0, 0.0, 6.8)), 0.28, 0.16, segs=6, mat_index=0, cap_bottom=False, cap_top=True)
    branches = [
        (Vector((0.03, 0.02, 4.4)), Vector((1.65, 0.75, 7.6)), 0.16, 0.09),
        (Vector((0.03, 0.02, 4.8)), Vector((-1.55, 0.85, 8.1)), 0.15, 0.09),
        (Vector((0.03, 0.02, 4.6)), Vector((-0.25, -1.65, 7.8)), 0.15, 0.09),
    ]
    for p0, p1, r0, r1 in branches:
        add_cylinder_segment(bm, p0, p1, r0, r1, segs=5, mat_index=0, cap_bottom=False, cap_top=True)

    # 3 fuller overlapping low-poly clusters (icosphere subdiv 2 = 80 tris each? subdiv 1 = 20 tris, 2 = 80 tris -> 4 clusters subdiv 2? 320 tris!)
    # Use 3 subdiv=2 clusters (240 tris) + 2 subdiv=1 accent puffs (40 tris) + trunk/branches (~56 tris) => ~336 tris!
    clusters = [
        (Vector((0.0, 0.0, 9.8)),   3.25, 3.15, 2.95, 2),
        (Vector((1.95, 0.85, 8.4)), 2.25, 2.15, 2.05, 2),
        (Vector((-1.80, 0.90, 8.7)),2.30, 2.20, 2.10, 2),
        (Vector((-0.20, -1.95, 8.3)),2.20, 2.10, 1.95, 1),
        (Vector((0.35, -0.35, 12.1)),1.95, 1.90, 1.75, 1),
    ]
    for ctr, rx, ry, rz, sd in clusters:
        add_foliage_cluster(bm, ctr, rx, ry, rz, subdiv=sd, wobble=0.14, rng=rng, mat_index=1)

    return finalize_tree_object("tree_broadleaf", bm, mats, foliage_center=(0.0, 0.0, 8.8), foliage_z_bias=0.38)


def build_understory(mats):
    # ~5.4 m bushy trackside sapling/shrub (~120-180 tris) sealing low barrier-line gaps.
    rng = random.Random(4004)
    bm = bmesh.new()

    add_cylinder_segment(bm, Vector((0, 0, 0)), Vector((0.04, 0.02, 1.8)), 0.16, 0.09, segs=5, mat_index=0, cap_bottom=True, cap_top=True)

    # 1 main subdiv=2 cluster (80 tris) + 3 subdiv=1 satellite puffs (60 tris) + trunk (~18 tris) => ~158 tris!
    clusters = [
        (Vector((0.0, 0.0, 2.55)),   2.15, 2.10, 2.05, 2),
        (Vector((1.25, 0.55, 1.85)), 1.45, 1.40, 1.30, 1),
        (Vector((-1.15, 0.70, 2.05)),1.40, 1.45, 1.35, 1),
        (Vector((0.05, -1.05, 2.95)),1.50, 1.45, 1.65, 1),
    ]
    for ctr, rx, ry, rz, sd in clusters:
        add_foliage_cluster(bm, ctr, rx, ry, rz, subdiv=sd, wobble=0.16, rng=rng, mat_index=1)

    return finalize_tree_object("tree_understory", bm, mats, foliage_center=(0.0, 0.0, 2.3), foliage_z_bias=0.40)


def build_crossed_impostor(name, height, base_width, mid_width, crown_base_z, mats):
    """
    Create a lightweight 2-plane crossed silhouette impostor (8 foliage tris + 4 trunk tris = 12 tris total)
    matching hero tree bounds for distant forest LODs.
    """
    bm = bmesh.new()
    trunk_w = max(0.18, base_width * 0.08)
    mid_z = crown_base_z + (height - crown_base_z) * 0.52

    for angle in (0.0, math.pi * 0.5):
        rot = Matrix.Rotation(angle, 4, "Z")

        def pt(x, z):
            return rot @ Vector((x, 0.0, z))

        # Trunk card (2 tris, TreeBark index 0)
        tb0 = bm.verts.new(pt(-trunk_w, 0.0))
        tb1 = bm.verts.new(pt(trunk_w, 0.0))
        tt1 = bm.verts.new(pt(trunk_w * 0.75, crown_base_z + 0.6))
        tt0 = bm.verts.new(pt(-trunk_w * 0.75, crown_base_z + 0.6))
        ft = bm.faces.new((tb0, tb1, tt1, tt0))
        ft.material_index = 0

        # Tapered 2-tier canopy silhouette card (4 tris per plane => 8 foliage tris total, TreeFoliage index 1)
        cb0 = bm.verts.new(pt(-base_width * 0.5, crown_base_z))
        cb1 = bm.verts.new(pt(base_width * 0.5, crown_base_z))
        cm1 = bm.verts.new(pt(mid_width * 0.5, mid_z))
        cm0 = bm.verts.new(pt(-mid_width * 0.5, mid_z))
        ct = bm.verts.new(pt(0.0, height))

        f_lo = bm.faces.new((cb0, cb1, cm1, cm0))
        f_lo.material_index = 1
        f_hi = bm.faces.new((cm0, cm1, ct))
        f_hi.material_index = 1

    # Smooth outward-biased crown normals so crossed cards shade smoothly from any azimuth.
    return finalize_tree_object(
        name,
        bm,
        mats,
        foliage_center=(0.0, 0.0, (crown_base_z + height) * 0.45),
        foliage_z_bias=0.55,
        use_custom_foliage_normals=True,
    )


def export_single_obj(obj, out_path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    tris = sum(max(0, len(p.vertices) - 2) for p in obj.data.polygons)
    min_z = min(v.co.z for v in obj.data.vertices)
    max_z = max(v.co.z for v in obj.data.vertices)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        use_selection=True,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
    )
    print(f"TREE name={obj.name} tris={tris} height={max_z - min_z:.2f}m min_z={min_z:.4f} -> {os.path.basename(out_path)}")


def render_lineup_preview(objs, preview_path):
    os.makedirs(os.path.dirname(preview_path), exist_ok=True)
    offsets = [-13.5, -5.0, 4.5, 13.0]
    for obj, x in zip(objs, offsets):
        obj.location = Vector((x, 0.0, 0.0))

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_object_outline = True
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 640
    scene.render.image_settings.file_format = "PNG"

    cam_data = bpy.data.cameras.new("LineupCam")
    cam_data.lens = 38.0
    cam_obj = bpy.data.objects.new("LineupCam", cam_data)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj
    loc = Vector((0.0, -34.0, 9.5))
    target = Vector((0.0, 0.0, 7.2))
    cam_obj.location = loc
    cam_obj.rotation_euler = (target - loc).normalized().to_track_quat("-Z", "Y").to_euler()
    scene.render.filepath = preview_path
    bpy.ops.render.render(write_still=True)


def main():
    args = parse_args()
    out_dir = os.path.abspath(args.output_dir)
    os.makedirs(out_dir, exist_ok=True)

    clear_scene()
    mats = create_materials()

    pine = build_pine_tall(mats)
    spruce = build_spruce_mid(mats)
    broad = build_broadleaf(mats)
    under = build_understory(mats)

    pine_lod = build_crossed_impostor("tree_pine_tall_lod", 16.2, 5.4, 3.2, 3.2, mats)
    spruce_lod = build_crossed_impostor("tree_spruce_mid_lod", 12.4, 5.6, 3.4, 1.5, mats)
    broad_lod = build_crossed_impostor("tree_broadleaf_lod", 13.8, 6.8, 6.0, 5.6, mats)
    under_lod = build_crossed_impostor("tree_understory_lod", 5.4, 4.4, 3.4, 0.6, mats)

    for obj in (pine, spruce, broad, under, pine_lod, spruce_lod, broad_lod, under_lod):
        export_single_obj(obj, os.path.join(out_dir, obj.name + ".glb"))

    if args.preview_dir:
        for lod in (pine_lod, spruce_lod, broad_lod, under_lod):
            lod.hide_render = True
        render_lineup_preview((pine, spruce, broad, under), os.path.join(os.path.abspath(args.preview_dir), "trees_lineup.png"))


if __name__ == "__main__":
    main()
