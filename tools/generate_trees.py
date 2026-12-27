"""
Generate 4 realistic low-poly European circuit tree variants + matching crossed
impostor LOD meshes in Blender 4.0.2 (bpy) using layered alpha-scissor foliage
card clusters (eliminating blobby spheres and chunky smooth cones).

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
from mathutils import Euler, Matrix, Vector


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
    mat.diffuse_color = rgba
    return mat


def create_materials():
    return {
        "TreeBark": make_mat("TreeBark", (0.16, 0.12, 0.09, 1.0), roughness=0.92),
        "TreeFoliage": make_mat("TreeFoliage", (0.14, 0.28, 0.11, 1.0), roughness=0.82),
    }


def ensure_uv_layer(bm):
    uv_layer = bm.loops.layers.uv.verify()
    return uv_layer


def add_cylinder_segment(bm, uv_layer, p0, p1, r0, r1, segs=6, mat_index=0, cap_bottom=True, cap_top=True):
    d = p1 - p0
    if d.length < 1e-4:
        return
    z_axis = d.normalized()
    up_ref = Vector((1.0, 0.0, 0.0)) if abs(z_axis.z) > 0.92 else Vector((0.0, 0.0, 1.0))
    x_axis = up_ref.cross(z_axis).normalized()
    y_axis = z_axis.cross(x_axis).normalized()

    ring0, ring1 = [], []
    for k in range(segs):
        ang = (float(k) / float(segs)) * math.tau
        dir_r = x_axis * math.cos(ang) + y_axis * math.sin(ang)
        ring0.append(bm.verts.new(p0 + dir_r * r0))
        ring1.append(bm.verts.new(p1 + dir_r * r1))

    for k in range(segs):
        kn = (k + 1) % segs
        f = bm.faces.new((ring0[k], ring0[kn], ring1[kn], ring1[k]))
        f.material_index = mat_index
        u0 = float(k) / float(segs)
        u1 = float(k + 1) / float(segs)
        f.loops[0][uv_layer].uv = (u0, 0.0)
        f.loops[1][uv_layer].uv = (u1, 0.0)
        f.loops[2][uv_layer].uv = (u1, d.length * 0.35)
        f.loops[3][uv_layer].uv = (u0, d.length * 0.35)
    if cap_bottom:
        fb = bm.faces.new(list(reversed(ring0)))
        fb.material_index = mat_index
    if cap_top:
        ft = bm.faces.new(ring1)
        ft.material_index = mat_index


def add_foliage_card(bm, uv_layer, center, width, height, rot_matrix, fold_amt=0.14, mat_index=1):
    """
    Add a gently folded 2-quad foliage sprig card (4 tris) mapped cleanly across UV [0..1]^2
    so the alpha-cutout leaf/needle sprig texture renders with full silhouette breakup.
    """
    hw = width * 0.5
    hh = height * 0.5
    local_pts = [
        Vector((-hw, -fold_amt, -hh)),
        Vector((0.0,  fold_amt * 0.45, -hh)),
        Vector((hw,  -fold_amt, -hh)),
        Vector((-hw, -fold_amt * 0.55, hh)),
        Vector((0.0,  fold_amt * 0.65, hh)),
        Vector((hw,  -fold_amt * 0.55, hh)),
    ]
    verts = [bm.verts.new(center + (rot_matrix @ p)) for p in local_pts]
    f_l = bm.faces.new((verts[0], verts[1], verts[4], verts[3]))
    f_r = bm.faces.new((verts[1], verts[2], verts[5], verts[4]))
    for f, uvs in (
        (f_l, ((0.0, 0.0), (0.5, 0.0), (0.5, 1.0), (0.0, 1.0))),
        (f_r, ((0.5, 0.0), (1.0, 0.0), (1.0, 1.0), (0.5, 1.0))),
    ):
        f.material_index = mat_index
        for loop, uv in zip(f.loops, uvs):
            loop[uv_layer].uv = uv


def add_card_rosette(bm, uv_layer, center, scale_w, scale_h, rng, count=3, pitch_range=(0.25, 0.72), mat_index=1):
    """Create a 3D multi-angle cluster of intersecting folded foliage cards."""
    base_yaw = rng.uniform(0.0, math.tau)
    for i in range(count):
        yaw = base_yaw + (float(i) / float(count)) * math.pi + rng.uniform(-0.32, 0.32)
        pitch = rng.uniform(pitch_range[0], pitch_range[1]) * (1.0 if (i % 2 == 0) else -1.0)
        roll = rng.uniform(-0.45, 0.45)
        rot_m = Euler((pitch, roll, yaw), "XYZ").to_matrix().to_4x4()
        w = scale_w * rng.uniform(0.88, 1.15)
        h = scale_h * rng.uniform(0.88, 1.15)
        add_foliage_card(bm, uv_layer, center, w, h, rot_m, fold_amt=w * 0.10, mat_index=mat_index)


def finalize_tree_object(name, bm, mats, foliage_center, foliage_z_bias=0.38):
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

    min_z = min(v.co.z for v in mesh.vertices)
    for v in mesh.vertices:
        v.co.z -= min_z
    mesh.update()

    for p in mesh.polygons:
        p.use_smooth = True

    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = True
        mesh.auto_smooth_angle = math.pi
    mesh.calc_normals_split()

    # Smooth outward-biased crown normals so card clusters shade seamlessly like real canopies.
    fc = Vector((foliage_center[0], foliage_center[1], foliage_center[2] - min_z))
    custom_normals = []
    for poly in mesh.polygons:
        if poly.material_index == 1:
            for loop_idx in poly.loop_indices:
                v = mesh.vertices[mesh.loops[loop_idx].vertex_index].co
                d = v - fc
                d = d.normalized() if d.length > 1e-4 else Vector((0.0, 0.0, 1.0))
                d = (d + Vector((0.0, 0.0, foliage_z_bias))).normalized()
                custom_normals.append(d)
        else:
            for loop_idx in poly.loop_indices:
                custom_normals.append(mesh.loops[loop_idx].normal.copy())
    mesh.normals_split_custom_set(custom_normals)
    return obj


def build_pine_tall(mats):
    # ~15.4 m tall tiered conifer built from angled drooping alpha-scissor bough cards.
    rng = random.Random(1011)
    bm = bmesh.new()
    uv = ensure_uv_layer(bm)

    pts = [
        Vector((0.0, 0.0, 0.0)),
        Vector((0.08, -0.04, 4.2)),
        Vector((-0.05, 0.05, 9.0)),
        Vector((0.02, -0.02, 13.8)),
    ]
    rads = [0.30, 0.23, 0.16, 0.07]
    for i in range(len(pts) - 1):
        add_cylinder_segment(bm, uv, pts[i], pts[i + 1], rads[i], rads[i + 1], segs=6, mat_index=0, cap_bottom=(i == 0), cap_top=(i == len(pts) - 2))

    # 7 radial bough whorls (each whorl fans outward & slightly downward like real Scots/spruce pine)
    whorls = [
        (4.3,  2.55, 6, 2.3, 1.9),
        (5.9,  2.35, 6, 2.2, 1.8),
        (7.5,  2.05, 5, 2.0, 1.7),
        (9.1,  1.72, 5, 1.8, 1.6),
        (10.7, 1.38, 4, 1.6, 1.5),
        (12.2, 0.98, 4, 1.4, 1.4),
        (13.6, 0.55, 3, 1.2, 1.3),
    ]
    for wz, radius, count, cw, ch in whorls:
        base_yaw = rng.uniform(0.0, math.tau)
        for i in range(count):
            yaw = base_yaw + (float(i) / float(count)) * math.tau + rng.uniform(-0.22, 0.22)
            r_off = radius * rng.uniform(0.42, 0.60)
            cx = math.cos(yaw) * r_off
            cy = math.sin(yaw) * r_off
            cz = wz + rng.uniform(-0.28, 0.22)
            # Tilt card outward/downward like drooping pine boughs
            tilt = math.radians(rng.uniform(42.0, 62.0))
            rot_m = Euler((tilt, rng.uniform(-0.25, 0.25), yaw - math.pi * 0.5), "XYZ").to_matrix().to_4x4()
            add_foliage_card(bm, uv, Vector((cx, cy, cz)), cw, ch, rot_m, fold_amt=cw * 0.14, mat_index=1)

    # Crown leader tuft
    add_card_rosette(bm, uv, Vector((0.0, 0.0, 14.3)), 1.55, 2.2, rng, count=2, pitch_range=(0.05, 0.22), mat_index=1)
    return finalize_tree_object("tree_pine_tall", bm, mats, foliage_center=(0.0, 0.0, 8.8), foliage_z_bias=0.35)


def build_spruce_mid(mats):
    # ~11.8 m fuller conical spruce built from tiered bough cards starting low on the trunk.
    rng = random.Random(2022)
    bm = bmesh.new()
    uv = ensure_uv_layer(bm)

    add_cylinder_segment(bm, uv, Vector((0, 0, 0)), Vector((0, 0, 5.0)), 0.26, 0.18, segs=6, mat_index=0, cap_bottom=True, cap_top=False)
    add_cylinder_segment(bm, uv, Vector((0, 0, 5.0)), Vector((0, 0, 10.2)), 0.18, 0.06, segs=6, mat_index=0, cap_bottom=False, cap_top=True)

    whorls = [
        (2.4, 2.55, 6, 2.4, 2.0),
        (3.9, 2.35, 6, 2.2, 1.9),
        (5.4, 2.05, 5, 2.0, 1.8),
        (6.9, 1.68, 5, 1.8, 1.7),
        (8.4, 1.25, 4, 1.6, 1.5),
        (9.8, 0.72, 3, 1.3, 1.4),
    ]
    for wz, radius, count, cw, ch in whorls:
        base_yaw = rng.uniform(0.0, math.tau)
        for i in range(count):
            yaw = base_yaw + (float(i) / float(count)) * math.tau + rng.uniform(-0.20, 0.20)
            r_off = radius * rng.uniform(0.42, 0.58)
            cx = math.cos(yaw) * r_off
            cy = math.sin(yaw) * r_off
            cz = wz + rng.uniform(-0.24, 0.20)
            tilt = math.radians(rng.uniform(38.0, 58.0))
            rot_m = Euler((tilt, rng.uniform(-0.22, 0.22), yaw - math.pi * 0.5), "XYZ").to_matrix().to_4x4()
            add_foliage_card(bm, uv, Vector((cx, cy, cz)), cw, ch, rot_m, fold_amt=cw * 0.14, mat_index=1)

    add_card_rosette(bm, uv, Vector((0.0, 0.0, 10.7)), 1.45, 2.1, rng, count=2, pitch_range=(0.05, 0.20), mat_index=1)
    return finalize_tree_object("tree_spruce_mid", bm, mats, foliage_center=(0.0, 0.0, 6.2), foliage_z_bias=0.35)


def build_broadleaf(mats):
    # ~12.8 m deciduous tree with branching limbs + 16 multi-angle alpha-scissor leaf card rosettes.
    rng = random.Random(3033)
    bm = bmesh.new()
    uv = ensure_uv_layer(bm)

    add_cylinder_segment(bm, uv, Vector((0, 0, 0)), Vector((0.05, 0.04, 3.6)), 0.34, 0.24, segs=6, mat_index=0, cap_bottom=True, cap_top=False)
    add_cylinder_segment(bm, uv, Vector((0.05, 0.04, 3.6)), Vector((0.0, 0.0, 6.6)), 0.24, 0.13, segs=6, mat_index=0, cap_bottom=False, cap_top=True)
    branches = [
        (Vector((0.03, 0.02, 4.1)), Vector((1.75, 0.80, 7.3)), 0.14, 0.07),
        (Vector((0.03, 0.02, 4.5)), Vector((-1.65, 0.90, 7.8)), 0.13, 0.07),
        (Vector((0.03, 0.02, 4.3)), Vector((-0.20, -1.75, 7.5)), 0.13, 0.07),
        (Vector((0.02, 0.01, 5.2)), Vector((0.95, -1.20, 9.2)), 0.10, 0.05),
    ]
    for p0, p1, r0, r1 in branches:
        add_cylinder_segment(bm, uv, p0, p1, r0, r1, segs=5, mat_index=0, cap_bottom=False, cap_top=True)

    clusters = [
        (Vector((0.0, 0.0, 8.8)),    3.2, 3.0, 3),
        (Vector((1.85, 0.85, 7.6)),  2.6, 2.4, 2),
        (Vector((-1.75, 0.95, 8.0)), 2.7, 2.5, 2),
        (Vector((-0.25, -1.85, 7.7)),2.6, 2.4, 2),
        (Vector((1.05, -1.25, 9.4)), 2.5, 2.3, 2),
        (Vector((-0.90, -0.60, 10.3)),2.5, 2.3, 2),
        (Vector((0.75, 1.35, 9.9)),  2.4, 2.2, 2),
        (Vector((0.15, 0.10, 11.2)), 2.4, 2.2, 2),
    ]
    for ctr, sw, sh, cnt in clusters:
        add_card_rosette(bm, uv, ctr, sw, sh, rng, count=cnt, pitch_range=(0.20, 0.78), mat_index=1)

    return finalize_tree_object("tree_broadleaf", bm, mats, foliage_center=(0.0, 0.0, 8.6), foliage_z_bias=0.40)


def build_understory(mats):
    # ~4.2 m bushy trackside shrub/sapling built from crossed woody stems + layered leaf cards.
    rng = random.Random(4044)
    bm = bmesh.new()
    uv = ensure_uv_layer(bm)

    add_cylinder_segment(bm, uv, Vector((0, 0, 0)), Vector((0.04, 0.02, 1.6)), 0.12, 0.06, segs=5, mat_index=0, cap_bottom=True, cap_top=True)
    clusters = [
        (Vector((0.0, 0.0, 1.95)),   2.4, 2.1, 3),
        (Vector((1.10, 0.50, 1.45)), 1.9, 1.7, 2),
        (Vector((-1.05, 0.65, 1.60)),1.9, 1.7, 2),
        (Vector((0.10, -0.95, 1.75)),1.9, 1.7, 2),
        (Vector((0.0, 0.10, 2.85)),  1.9, 1.8, 2),
    ]
    for ctr, sw, sh, cnt in clusters:
        add_card_rosette(bm, uv, ctr, sw, sh, rng, count=cnt, pitch_range=(0.15, 0.70), mat_index=1)

    return finalize_tree_object("tree_understory", bm, mats, foliage_center=(0.0, 0.0, 1.9), foliage_z_bias=0.42)


def build_crossed_impostor(name, height, base_width, mid_width, crown_base_z, mats):
    """Lightweight 2-plane crossed silhouette impostor (10 tris) mapped to alpha-cutout foliage."""
    bm = bmesh.new()
    uv = ensure_uv_layer(bm)
    trunk_w = max(0.18, base_width * 0.07)
    mid_z = crown_base_z + (height - crown_base_z) * 0.52

    for angle in (0.0, math.pi * 0.5):
        rot = Matrix.Rotation(angle, 4, "Z")

        def pt(x, z):
            return rot @ Vector((x, 0.0, z))

        tb0 = bm.verts.new(pt(-trunk_w, 0.0))
        tb1 = bm.verts.new(pt(trunk_w, 0.0))
        tt1 = bm.verts.new(pt(trunk_w * 0.75, crown_base_z + 0.6))
        tt0 = bm.verts.new(pt(-trunk_w * 0.75, crown_base_z + 0.6))
        ft = bm.faces.new((tb0, tb1, tt1, tt0))
        ft.material_index = 0
        for loop, uvc in zip(ft.loops, ((0, 0), (1, 0), (1, 1), (0, 1))):
            loop[uv].uv = uvc

        cb0 = bm.verts.new(pt(-base_width * 0.52, crown_base_z))
        cb1 = bm.verts.new(pt(base_width * 0.52, crown_base_z))
        cm1 = bm.verts.new(pt(mid_width * 0.54, mid_z))
        cm0 = bm.verts.new(pt(-mid_width * 0.54, mid_z))
        ct = bm.verts.new(pt(0.0, height))

        f_lo = bm.faces.new((cb0, cb1, cm1, cm0))
        f_lo.material_index = 1
        for loop, uvc in zip(f_lo.loops, ((0.0, 0.05), (1.0, 0.05), (0.95, 0.55), (0.05, 0.55))):
            loop[uv].uv = uvc
        f_hi = bm.faces.new((cm0, cm1, ct))
        f_hi.material_index = 1
        for loop, uvc in zip(f_hi.loops, ((0.10, 0.52), (0.90, 0.52), (0.50, 0.98))):
            loop[uv].uv = uvc

    return finalize_tree_object(name, bm, mats, foliage_center=(0.0, 0.0, (crown_base_z + height) * 0.45), foliage_z_bias=0.55)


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

    pine_lod = build_crossed_impostor("tree_pine_tall_lod", 15.4, 5.2, 3.2, 3.4, mats)
    spruce_lod = build_crossed_impostor("tree_spruce_mid_lod", 11.8, 5.4, 3.4, 1.8, mats)
    broad_lod = build_crossed_impostor("tree_broadleaf_lod", 12.8, 6.4, 5.8, 5.4, mats)
    under_lod = build_crossed_impostor("tree_understory_lod", 4.2, 4.0, 3.2, 0.5, mats)

    for obj in (pine, spruce, broad, under, pine_lod, spruce_lod, broad_lod, under_lod):
        export_single_obj(obj, os.path.join(out_dir, obj.name + ".glb"))


if __name__ == "__main__":
    main()
