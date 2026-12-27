"""
Generate a low-to-mid-poly GT/Formula hybrid race car in Blender (bpy)
and export it as glTF 2.0 (.glb) ready for Godot 4 (+Y Up -> nose faces -Z).

Run:
    blender --background --python tools/generate_race_car.py -- \
        --output assets/models/race_car.glb

Blender orientation convention:
    +X = Right
    +Y = Forward (nose)
    +Z = Up
    Origin = (0, 0, 0) at ground level centered between the four wheels.
"""

import argparse
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector


# -----------------------------------------------------------------------------
# Dimensions (meters)
# -----------------------------------------------------------------------------
WHEELBASE = 2.86
FRONT_AXLE_Y = WHEELBASE * 0.5   # +1.43 (nose toward +Y)
REAR_AXLE_Y = -WHEELBASE * 0.5   # -1.43

FRONT_TIRE_RADIUS = 0.34
FRONT_TIRE_WIDTH = 0.32
FRONT_TRACK_X = 0.84             # outer face at +-1.00

REAR_TIRE_RADIUS = 0.36
REAR_TIRE_WIDTH = 0.36
REAR_TRACK_X = 0.82              # outer face at +-1.00


# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1:]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Generate GT/Formula race car GLB")
    parser.add_argument(
        "--output",
        default="assets/models/race_car.glb",
        help="Output .glb path",
    )
    parser.add_argument(
        "--save-blend",
        default="",
        help="Optional path to save .blend source file",
    )
    parser.add_argument(
        "--preview-dir",
        default="",
        help="Optional directory for Workbench preview PNGs",
    )
    return parser.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name, rgba, metallic=0.0, roughness=0.95):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = rgba
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if "Specular IOR Level" in bsdf.inputs:
            bsdf.inputs["Specular IOR Level"].default_value = 0.0
        elif "Specular" in bsdf.inputs:
            bsdf.inputs["Specular"].default_value = 0.0
    mat.diffuse_color = rgba
    return mat


def create_materials():
    # Exact slot names required for clean per-part PBR shading in Godot.
    return {
        "CarPaint": make_material("CarPaint", (0.84, 0.16, 0.16, 1.0), metallic=0.88, roughness=0.28),
        "CarbonFiber": make_material("CarbonFiber", (0.12, 0.13, 0.15, 1.0), metallic=0.05, roughness=0.28),
        "AlloyRim": make_material("AlloyRim", (0.46, 0.48, 0.52, 1.0), metallic=1.0, roughness=0.30),
        "Rubber": make_material("Rubber", (0.04, 0.04, 0.045, 1.0), metallic=0.0, roughness=0.78),
        "BrakeDisc": make_material("BrakeDisc", (0.68, 0.70, 0.74, 1.0), metallic=1.0, roughness=0.34),
        "BrakeCaliper": make_material("BrakeCaliper", (0.86, 0.12, 0.10, 1.0), metallic=0.20, roughness=0.30),
        "Glass": make_material("Glass", (0.06, 0.09, 0.14, 1.0), metallic=0.10, roughness=0.06),
        "Headlight": make_material("Headlight", (0.93, 0.96, 1.0, 1.0), metallic=0.0, roughness=0.08),
        "Taillight": make_material("Taillight", (0.84, 0.08, 0.06, 1.0), metallic=0.0, roughness=0.08),
    }


def link_object(obj, collection=None):
    if collection is None:
        collection = bpy.context.scene.collection
    if obj.name not in collection.objects:
        collection.objects.link(obj)


def finalize_mesh(
    obj,
    sharp_angle_deg=40.0,
    bevel_width=0.0,
    bevel_segments=1,
    apply_location=False,
    smart_uv_angle=62.0,
    uv_margin=0.015,
):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

    # Apply rotation & scale (location only on world-origin body parts; preserve wheel/caliper axle pivots!).
    bpy.ops.object.transform_apply(location=apply_location, rotation=True, scale=True)

    if bevel_width > 0.0:
        bev = obj.modifiers.new(name="Bevel", type="BEVEL")
        bev.width = bevel_width
        bev.segments = bevel_segments
        bev.limit_method = "ANGLE"
        bev.angle_limit = math.radians(32.0)
        bev.use_clamp_overlap = True
        bpy.ops.object.modifier_apply(modifier=bev.name)

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    # Smooth shading + sharp creases + weighted normals.
    mesh = obj.data
    sharp_cos = math.cos(math.radians(sharp_angle_deg))
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2:
            n0 = e.link_faces[0].normal
            n1 = e.link_faces[1].normal
            e.smooth = (n0.dot(n1) >= sharp_cos) if (n0.length > 0 and n1.length > 0) else True
        else:
            e.smooth = False
    bm.to_mesh(mesh)
    bm.free()

    if hasattr(mesh, "use_auto_smooth"):
        mesh.use_auto_smooth = True
        mesh.auto_smooth_angle = math.radians(sharp_angle_deg)

    wn = obj.modifiers.new(name="WeightedNormal", type="WEIGHTED_NORMAL")
    wn.keep_sharp = True
    wn.weight = 50
    bpy.ops.object.modifier_apply(modifier=wn.name)

    # Non-overlapping UV0 unwrap.
    if not mesh.uv_layers:
        mesh.uv_layers.new(name="UVMap")
    mesh.uv_layers[0].name = "UVMap"
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(
        angle_limit=math.radians(smart_uv_angle),
        island_margin=uv_margin,
        area_weight=0.0,
        correct_aspect=True,
        scale_to_bounds=True,
    )
    bpy.ops.object.mode_set(mode="OBJECT")


def add_lofted_prism(bm, stations, mat_index=0, cap_start=True, cap_end=True, mat_fn=None):
    rings = []
    for ring_pts in stations:
        verts = [bm.verts.new(p) for p in ring_pts]
        rings.append(verts)
    bm.verts.ensure_lookup_table()
    ring_len = len(rings[0])

    for s_idx in range(len(rings) - 1):
        r0 = rings[s_idx]
        r1 = rings[s_idx + 1]
        for k in range(ring_len):
            kn = (k + 1) % ring_len
            f = bm.faces.new((r0[k], r0[kn], r1[kn], r1[k]))
            f.material_index = mat_fn(s_idx, k) if mat_fn else mat_index

    if cap_start:
        f = bm.faces.new(list(reversed(rings[0])))
        f.material_index = mat_index
    if cap_end:
        f = bm.faces.new(rings[-1])
        f.material_index = mat_index


def add_box(bm, center, size, rot_euler=(0.0, 0.0, 0.0), mat_index=0):
    rx, ry, rz = rot_euler
    rot_m = (
        Matrix.Rotation(rz, 4, "Z")
        @ Matrix.Rotation(ry, 4, "Y")
        @ Matrix.Rotation(rx, 4, "X")
    )
    scale_m = Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    trans_m = Matrix.Translation(Vector(center))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=trans_m @ rot_m @ scale_m)
    verts = res["verts"]
    vert_set = set(verts)
    for f in bm.faces:
        if all(v in vert_set for v in f.verts):
            f.material_index = mat_index
    return verts


def make_sym_ring(y, pts_right_bottom_to_top):
    ring = [(p[0], y, p[1]) for p in pts_right_bottom_to_top]
    for p in reversed(pts_right_bottom_to_top[1:-1]):
        ring.append((-p[0], y, p[1]))
    return ring


def create_mesh_obj(name, bm, materials_list):
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    for m in materials_list:
        obj.data.materials.append(m)
    link_object(obj)
    return obj


# -----------------------------------------------------------------------------
# Part Builders
# -----------------------------------------------------------------------------
def build_chassis(mats):
    bm = bmesh.new()

    def station(y, w_bot, z_bot, w_mid, z_mid, w_arch, z_arch, w_top, z_top, z_center_top):
        return make_sym_ring(y, [
            (0.0, z_bot),
            (w_bot * 0.65, z_bot),
            (w_bot, z_bot + 0.03),
            (w_mid, z_mid),
            (w_arch, z_arch),
            (w_top, z_top),
            (0.0, z_center_top),
        ])

    # Smooth multi-station lofted GT/Formula hybrid monocoque with curved wheel arches
    # (extra stations around both axles eliminate pointed arch peaks!).
    stations = [
        # Rear transom / tail deck
        station(-2.28, 0.72, 0.34, 0.88, 0.50, 0.86, 0.63, 0.68, 0.72, 0.75),
        station(-2.06, 0.75, 0.24, 0.94, 0.49, 0.92, 0.68, 0.70, 0.76, 0.80),
        # Smooth rear haunch arch over R=0.36 @ (-1.43, 0.36) -> top z=0.72, clear to >=0.77
        station(-1.82, 0.76, 0.16, 0.98, 0.50, 0.96, 0.71, 0.72, 0.81, 0.84),
        station(-1.66, 0.63, 0.38, 0.98, 0.66, 0.97, 0.77, 0.70, 0.84, 0.87),
        station(-1.43, 0.62, 0.44, 0.99, 0.75, 0.96, 0.81, 0.68, 0.87, 0.90),
        station(-1.20, 0.63, 0.38, 0.98, 0.66, 0.96, 0.78, 0.66, 0.85, 0.89),
        station(-1.02, 0.70, 0.18, 0.96, 0.48, 0.93, 0.68, 0.62, 0.80, 0.87),
        # Sculpted waist / sidepods
        station(-0.74, 0.83, 0.12, 0.91, 0.37, 0.87, 0.56, 0.56, 0.72, 0.82),
        station(-0.24, 0.84, 0.11, 0.92, 0.36, 0.88, 0.54, 0.54, 0.67, 0.76),
        station(0.28,  0.84, 0.11, 0.93, 0.36, 0.88, 0.54, 0.55, 0.65, 0.72),
        station(0.74,  0.82, 0.12, 0.92, 0.39, 0.88, 0.55, 0.57, 0.64, 0.67),
        # Smooth front fender arch over R=0.34 @ (+1.43, 0.34) -> top z=0.68, clear to >=0.73
        station(1.06,  0.70, 0.18, 0.94, 0.46, 0.91, 0.63, 0.60, 0.67, 0.62),
        station(1.22,  0.63, 0.34, 0.96, 0.62, 0.93, 0.71, 0.60, 0.71, 0.59),
        station(1.43,  0.62, 0.40, 0.97, 0.69, 0.94, 0.74, 0.60, 0.74, 0.55),
        station(1.64,  0.63, 0.34, 0.95, 0.60, 0.92, 0.68, 0.59, 0.68, 0.51),
        station(1.80,  0.68, 0.19, 0.92, 0.44, 0.88, 0.54, 0.58, 0.57, 0.46),
        # Drooping sculpted nose cone
        station(2.04,  0.66, 0.15, 0.80, 0.31, 0.75, 0.39, 0.50, 0.42, 0.37),
        station(2.22,  0.52, 0.14, 0.60, 0.24, 0.55, 0.27, 0.36, 0.29, 0.26),
    ]

    add_lofted_prism(bm, stations, mat_index=0, cap_start=True, cap_end=True)

    # Seamless dorsal engine cover & central shark fin (max z = 1.13).
    fin_stations = [
        make_sym_ring(-2.12, [(0.0, 0.76), (0.042, 0.76), (0.028, 0.96), (0.0, 0.98)]),
        make_sym_ring(-1.35, [(0.0, 0.82), (0.055, 0.82), (0.036, 1.07), (0.0, 1.09)]),
        make_sym_ring(-0.62, [(0.0, 0.74), (0.145, 0.74), (0.120, 1.08), (0.0, 1.13)]),
        make_sym_ring(-0.18, [(0.0, 0.70), (0.200, 0.70), (0.150, 1.06), (0.0, 1.11)]),
    ]
    add_lofted_prism(bm, fin_stations, mat_index=0, cap_start=True, cap_end=True)

    for side in (-1.0, 1.0):
        # Sidepod undercut lower carbon blade running cleanly between wheel arches
        add_box(bm, (side * 0.90, 0.05, 0.20), (0.045, 1.48, 0.065), mat_index=1)
        # Flush horizontal sidepod cooling vent recess
        add_box(bm, (side * 0.925, 0.36, 0.34), (0.05, 0.34, 0.11), rot_euler=(0.0, 0.0, side * 0.02), mat_index=1)
        # Wing mirrors (stalk + aerodynamic cap)
        add_box(bm, (side * 0.67, 0.68, 0.73), (0.17, 0.05, 0.035), rot_euler=(0.0, 0.0, side * 0.16), mat_index=1)
        add_box(bm, (side * 0.78, 0.67, 0.76), (0.14, 0.13, 0.07), rot_euler=(0.0, 0.0, side * 0.12), mat_index=0)

    # Rear cooling fascia backing plate (recessed slightly for taillight blades)
    add_box(bm, (0.0, -2.262, 0.56), (1.38, 0.055, 0.20), mat_index=1)

    # Roof airbox intake opening
    add_box(bm, (0.0, -0.175, 1.01), (0.20, 0.05, 0.13), mat_index=1)

    # Inner dark wheel-well backing liners kept strictly below hood/deck surface.
    for side in (-1.0, 1.0):
        add_box(bm, (side * 0.58, FRONT_AXLE_Y, 0.30), (0.06, 0.58, 0.36), mat_index=1)
        add_box(bm, (side * 0.55, REAR_AXLE_Y, 0.36), (0.06, 0.64, 0.44), mat_index=1)

    obj = create_mesh_obj("Chassis", bm, [mats["CarPaint"], mats["CarbonFiber"]])
    finalize_mesh(obj, sharp_angle_deg=44.0, bevel_width=0.010, bevel_segments=1, apply_location=True)
    return obj


def build_cockpit_windshield(mats):
    bm = bmesh.new()

    # Smooth teardrop canopy sloping cleanly into the engine-cover dorsal spine.
    stations = [
        make_sym_ring(-0.62, [(0.0, 0.79), (0.24, 0.76), (0.19, 1.00), (0.0, 1.06)]),
        make_sym_ring(-0.28, [(0.0, 0.70), (0.48, 0.67), (0.39, 0.99), (0.0, 1.09)]),
        make_sym_ring(0.22,  [(0.0, 0.66), (0.52, 0.65), (0.43, 0.95), (0.0, 1.05)]),
        make_sym_ring(0.66,  [(0.0, 0.63), (0.50, 0.62), (0.40, 0.80), (0.0, 0.85)]),
        make_sym_ring(1.02,  [(0.0, 0.57), (0.40, 0.57), (0.31, 0.64), (0.0, 0.66)]),
    ]
    add_lofted_prism(bm, stations, mat_index=0, cap_start=True, cap_end=True)

    obj = create_mesh_obj("CockpitWindshield", bm, [mats["Glass"]])
    finalize_mesh(obj, sharp_angle_deg=55.0, bevel_width=0.012, bevel_segments=2, apply_location=True)
    return obj


def build_front_wing(mats):
    bm = bmesh.new()

    # Wide front splitter plane (y = +1.95 to +2.37, width 1.96 m).
    add_box(bm, (0.0, 2.16, 0.085), (1.96, 0.42, 0.042), mat_index=0)
    for side in (-1.0, 1.0):
        # Swept upper aero flap
        add_box(
            bm,
            (side * 0.56, 2.20, 0.165),
            (0.84, 0.22, 0.028),
            rot_euler=(math.radians(14.0), 0.0, side * math.radians(-8.0)),
            mat_index=0,
        )
        # Wing endplates (CarbonFiber for dark aero contrast against CarPaint)
        add_box(bm, (side * 0.975, 2.15, 0.21), (0.036, 0.42, 0.28), mat_index=0)
        # Side diveplane / canard tucked low onto bumper edge
        add_box(
            bm,
            (side * 0.88, 1.99, 0.28),
            (0.16, 0.24, 0.022),
            rot_euler=(math.radians(16.0), side * math.radians(-10.0), side * math.radians(-14.0)),
            mat_index=0,
        )
        # Short mounting pylons kept strictly UNDER the sloping nose (zero hood poke-through!)
        add_box(bm, (side * 0.22, 2.18, 0.145), (0.035, 0.16, 0.12), mat_index=0)

    obj = create_mesh_obj("FrontWing", bm, [mats["CarbonFiber"]])
    finalize_mesh(obj, sharp_angle_deg=38.0, bevel_width=0.007, bevel_segments=1, apply_location=True)
    return obj


def build_rear_wing(mats):
    bm = bmesh.new()

    # Main upper airfoil plane (width 1.88 m, y = -2.14, z = 1.02)
    add_box(bm, (0.0, -2.14, 1.02), (1.88, 0.34, 0.040), rot_euler=(math.radians(-8.0), 0.0, 0.0), mat_index=0)
    # Upper Gurney / DRS flap
    add_box(bm, (0.0, -2.26, 1.068), (1.86, 0.14, 0.026), rot_euler=(math.radians(-18.0), 0.0, 0.0), mat_index=0)
    # Lower beam wing element above diffuser
    add_box(bm, (0.0, -2.22, 0.54), (1.16, 0.16, 0.028), rot_euler=(math.radians(-10.0), 0.0, 0.0), mat_index=0)

    for side in (-1.0, 1.0):
        # Sleek narrow swan-neck pylons seated on rear deck
        add_box(bm, (side * 0.24, -2.02, 0.87), (0.032, 0.20, 0.32), rot_euler=(math.radians(16.0), 0.0, 0.0), mat_index=0)
        # Sleeker angled endplates (CarbonFiber)
        add_box(bm, (side * 0.945, -2.15, 0.92), (0.036, 0.44, 0.34), mat_index=0)

    obj = create_mesh_obj("RearWing", bm, [mats["CarbonFiber"]])
    finalize_mesh(obj, sharp_angle_deg=38.0, bevel_width=0.007, bevel_segments=1, apply_location=True)
    return obj


def build_floor_diffuser(mats):
    bm = bmesh.new()

    # Ground-effect underfloor plank
    add_box(bm, (0.0, -0.05, 0.09), (1.76, 3.30, 0.06), mat_index=0)
    for side in (-1.0, 1.0):
        add_box(bm, (side * 0.91, -0.05, 0.10), (0.12, 2.24, 0.068), mat_index=0)
        add_box(bm, (side * 0.96, -0.05, 0.14), (0.032, 2.16, 0.095), mat_index=0)

    # Rear diffuser ramp tucked cleanly under rear transom
    add_box(bm, (0.0, -1.96, 0.22), (1.36, 0.72, 0.048), rot_euler=(math.radians(-18.0), 0.0, 0.0), mat_index=0)
    for x_pos in (-0.64, -0.32, 0.0, 0.32, 0.64):
        add_box(bm, (x_pos, -2.02, 0.19), (0.028, 0.56, 0.21), rot_euler=(math.radians(-8.0), 0.0, 0.0), mat_index=0)

    # Centered rear FIA rain-light block mounted at trailing edge of the center diffuser strake.
    add_box(bm, (0.0, -2.292, 0.27), (0.145, 0.042, 0.16), mat_index=0) # carbon housing bezel
    add_box(bm, (0.0, -2.312, 0.27), (0.115, 0.026, 0.13), mat_index=1) # Taillight lens element

    obj = create_mesh_obj("FloorDiffuser", bm, [mats["CarbonFiber"], mats["Taillight"]])
    finalize_mesh(obj, sharp_angle_deg=38.0, bevel_width=0.005, bevel_segments=1, apply_location=True)
    return obj


def build_headlight_lenses(mats):
    objs = []
    for label, side in (("HeadlightLens_L", -1.0), ("HeadlightLens_R", 1.0)):
        bm = bmesh.new()
        # Flush sleek LED headlight blades nestled smoothly along the sloping front fenders.
        add_box(
            bm,
            (side * 0.62, 1.97, 0.435),
            (0.26, 0.28, 0.045),
            rot_euler=(math.radians(-30.0), side * math.radians(10.0), side * math.radians(-14.0)),
            mat_index=0,
        )
        obj = create_mesh_obj(label, bm, [mats["Headlight"]])
        finalize_mesh(obj, sharp_angle_deg=45.0, bevel_width=0.010, bevel_segments=2, apply_location=True)
        objs.append(obj)
    return objs


def build_taillight_lenses(mats):
    objs = []
    for label, side in (("TaillightLens_L", -1.0), ("TaillightLens_R", 1.0)):
        bm = bmesh.new()
        # Enlarged, sharper horizontal LED taillight blades inset cleanly across the rear fascia.
        add_box(
            bm,
            (side * 0.44, -2.290, 0.615),
            (0.49, 0.048, 0.074),
            mat_index=0,
        )
        obj = create_mesh_obj(label, bm, [mats["Taillight"]])
        finalize_mesh(obj, sharp_angle_deg=40.0, bevel_width=0.004, bevel_segments=1, apply_location=True)
        objs.append(obj)
    return objs


def build_wheel_assembly(name, axle_pos, radius, width, side_sign, mats):
    """
    Create a wheel+tire+rim+brake_disc assembly centered strictly at local (0, 0, 0)
    with object origin at `axle_pos`. Axle runs along local X; radial plane is Y-Z.
    Material slots: [Rubber, CarbonFiber (inner barrel), BrakeDisc (rotor), AlloyRim (spokes, lip, center-lock)].
    """
    bm = bmesh.new()
    segs = 28
    half_w = width * 0.5
    rim_r = radius * 0.65
    shoulder_r = radius * 0.96
    inner_barrel_r = rim_r * 0.87

    # Rounded slick tire revolved around X-axis.
    tire_profile = [
        (-half_w * 0.86, rim_r),
        (-half_w, rim_r + (radius - rim_r) * 0.45),
        (-half_w * 0.96, shoulder_r),
        (-half_w * 0.72, radius),
        (half_w * 0.72, radius),
        (half_w * 0.96, shoulder_r),
        (half_w, rim_r + (radius - rim_r) * 0.45),
        (half_w * 0.86, rim_r),
    ]
    rings = []
    for k in range(segs):
        ang = (float(k) / float(segs)) * math.tau
        ca = math.cos(ang)
        sa = math.sin(ang)
        rings.append([bm.verts.new((px, ca * pr, sa * pr)) for (px, pr) in tire_profile])

    plen = len(rings[0])
    for k in range(segs):
        r0 = rings[k]
        r1 = rings[(k + 1) % segs]
        for j in range(plen):
            jn = (j + 1) % plen
            f = bm.faces.new((r0[j], r1[j], r1[jn], r0[jn]))
            f.material_index = 0 # Rubber

    rot_y90 = Matrix.Rotation(math.pi * 0.5, 4, "Y")

    # Recessed dark inner wheel drum backing (CarbonFiber, index 1).
    res_drum = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=24,
        radius1=inner_barrel_r,
        radius2=inner_barrel_r,
        depth=width * 0.36,
        matrix=Matrix.Translation((-side_sign * (width * 0.16), 0.0, 0.0)) @ rot_y90,
    )
    drum_set = set(res_drum["verts"])
    for f in bm.faces:
        if all(v in drum_set for v in f.verts):
            f.material_index = 1 # CarbonFiber

    # Outer hollow rim lip flange (AlloyRim, index 3).
    outer_x = side_sign * (half_w * 0.72)
    lip_segs = 24
    outer_ring_a, outer_ring_b, outer_ring_c, outer_ring_d = [], [], [], []
    for k in range(lip_segs):
        ang = (float(k) / float(lip_segs)) * math.tau
        ca = math.cos(ang)
        sa = math.sin(ang)
        outer_ring_a.append(bm.verts.new((outer_x, ca * rim_r, sa * rim_r)))
        outer_ring_b.append(bm.verts.new((outer_x, ca * inner_barrel_r, sa * inner_barrel_r)))
        outer_ring_c.append(bm.verts.new((outer_x + side_sign * 0.028, ca * rim_r, sa * rim_r)))
        outer_ring_d.append(bm.verts.new((outer_x + side_sign * 0.028, ca * inner_barrel_r, sa * inner_barrel_r)))
    for k in range(lip_segs):
        kn = (k + 1) % lip_segs
        for quad in (
            (outer_ring_a[k], outer_ring_a[kn], outer_ring_b[kn], outer_ring_b[k]),
            (outer_ring_c[k], outer_ring_d[k], outer_ring_d[kn], outer_ring_c[kn]),
            (outer_ring_a[k], outer_ring_c[k], outer_ring_c[kn], outer_ring_a[kn]),
            (outer_ring_b[k], outer_ring_b[kn], outer_ring_d[kn], outer_ring_d[k]),
        ):
            f = bm.faces.new(quad)
            f.material_index = 3 # AlloyRim

    # Vented metallic brake disc rotor sitting visibly behind the spokes (BrakeDisc, index 2).
    disc_r = radius * 0.50
    disc_x = side_sign * (half_w * 0.34)
    res_disc = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=24,
        radius1=disc_r,
        radius2=disc_r,
        depth=0.032,
        matrix=Matrix.Translation((disc_x, 0.0, 0.0)) @ rot_y90,
    )
    disc_set = set(res_disc["verts"])
    for f in bm.faces:
        if all(v in disc_set for v in f.verts):
            f.material_index = 2 # BrakeDisc

    # Bold proud 5 twin Y-spokes on the outer wheel face (AlloyRim, index 3).
    spoke_x = side_sign * (half_w * 0.78)
    for i in range(5):
        base_ang = (float(i) / 5.0) * math.tau
        for spread in (-0.13, 0.13):
            ang = base_ang + spread
            mid_r = rim_r * 0.51
            cy = math.cos(ang) * mid_r
            cz = math.sin(ang) * mid_r
            add_box(
                bm,
                (spoke_x, cy, cz),
                (0.036, rim_r * 0.78, 0.032),
                rot_euler=(ang, 0.0, 0.0),
                mat_index=3, # AlloyRim
            )

    # Center-lock nut (AlloyRim, index 3).
    res_hub = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=12,
        radius1=0.056,
        radius2=0.040,
        depth=0.068,
        matrix=Matrix.Translation((side_sign * (half_w * 0.80), 0.0, 0.0)) @ rot_y90,
    )
    hub_set = set(res_hub["verts"])
    for f in bm.faces:
        if all(v in hub_set for v in f.verts):
            f.material_index = 3 # AlloyRim

    obj = create_mesh_obj(name, bm, [mats["Rubber"], mats["CarbonFiber"], mats["BrakeDisc"], mats["AlloyRim"]])
    obj.location = Vector(axle_pos)
    finalize_mesh(obj, sharp_angle_deg=44.0, bevel_width=0.0, apply_location=False)
    return obj


def build_brake_caliper(name, axle_pos, disc_radius, width, side_sign, front_bool, mats):
    """
    Create a stationary monoblock brake caliper with its pivot strictly at
    the wheel axle center so front calipers steer cleanly with Wheel_FL/FR.
    """
    bm = bmesh.new()
    cy = -disc_radius * 0.76 if front_bool else disc_radius * 0.76
    cz = disc_radius * 0.28
    # Straddle the visible outer brake disc face cleanly behind the wheel spokes.
    cx = side_sign * (width * 0.36)
    add_box(
        bm,
        (cx, cy, cz),
        (0.075, 0.085, 0.145),
        rot_euler=(math.radians(-20.0 if front_bool else 20.0), 0.0, 0.0),
        mat_index=0,
    )
    obj = create_mesh_obj(name, bm, [mats["BrakeCaliper"]])
    obj.location = Vector(axle_pos)
    finalize_mesh(obj, sharp_angle_deg=40.0, bevel_width=0.008, bevel_segments=1, apply_location=False)
    return obj


def render_workbench_previews(preview_dir):
    os.makedirs(preview_dir, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_object_outline = True
    scene.render.resolution_x = 960
    scene.render.resolution_y = 540
    scene.render.image_settings.file_format = "PNG"

    cam_data = bpy.data.cameras.new("PreviewCam")
    cam_data.lens = 42.0
    cam_obj = bpy.data.objects.new("PreviewCam", cam_data)
    link_object(cam_obj)
    scene.camera = cam_obj

    views = [
        ("blender_front_34.png", Vector((4.8, 4.9, 1.9)), Vector((0.0, 0.0, 0.48))),
        ("blender_rear_34.png", Vector((-4.6, -5.1, 1.8)), Vector((0.0, -0.05, 0.50))),
        ("blender_side.png", Vector((6.8, 0.0, 0.95)), Vector((0.0, 0.0, 0.48))),
    ]
    for filename, loc, target in views:
        cam_obj.location = loc
        direction = (target - loc).normalized()
        cam_obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = os.path.join(preview_dir, filename)
        bpy.ops.render.render(write_still=True)

    bpy.data.objects.remove(cam_obj, do_unlink=True)
    bpy.data.cameras.remove(cam_data, do_unlink=True)


def report_bounds():
    min_v = Vector((1e9, 1e9, 1e9))
    max_v = Vector((-1e9, -1e9, -1e9))
    total_tris = 0
    for obj in bpy.data.objects:
        if obj.type != "MESH":
            continue
        for corner in obj.bound_box:
            wc = obj.matrix_world @ Vector(corner)
            min_v.x = min(min_v.x, wc.x)
            min_v.y = min(min_v.y, wc.y)
            min_v.z = min(min_v.z, wc.z)
            max_v.x = max(max_v.x, wc.x)
            max_v.y = max(max_v.y, wc.y)
            max_v.z = max(max_v.z, wc.z)
        tris = sum(max(0, len(p.vertices) - 2) for p in obj.data.polygons)
        total_tris += tris
        mats = [m.name for m in obj.data.materials]
        print(f"PART name={obj.name} loc=({obj.location.x:.3f},{obj.location.y:.3f},{obj.location.z:.3f}) tris={tris} uvs={len(obj.data.uv_layers)} mats={mats}")
    dims = max_v - min_v
    print(f"CAR_BOUNDS width_x={dims.x:.3f}m length_y={dims.y:.3f}m height_z={dims.z:.3f}m min_z={min_v.z:.4f}m total_tris={total_tris}")


def main():
    args = parse_args()
    clear_scene()
    mats = create_materials()

    build_chassis(mats)
    build_cockpit_windshield(mats)
    build_front_wing(mats)
    build_rear_wing(mats)
    build_floor_diffuser(mats)
    build_headlight_lenses(mats)
    build_taillight_lenses(mats)

    fl_pos = (-FRONT_TRACK_X, FRONT_AXLE_Y, FRONT_TIRE_RADIUS)
    fr_pos = (FRONT_TRACK_X, FRONT_AXLE_Y, FRONT_TIRE_RADIUS)
    rl_pos = (-REAR_TRACK_X, REAR_AXLE_Y, REAR_TIRE_RADIUS)
    rr_pos = (REAR_TRACK_X, REAR_AXLE_Y, REAR_TIRE_RADIUS)

    build_wheel_assembly("Wheel_FL", fl_pos, FRONT_TIRE_RADIUS, FRONT_TIRE_WIDTH, -1.0, mats)
    build_wheel_assembly("Wheel_FR", fr_pos, FRONT_TIRE_RADIUS, FRONT_TIRE_WIDTH, 1.0, mats)
    build_wheel_assembly("Wheel_RL", rl_pos, REAR_TIRE_RADIUS, REAR_TIRE_WIDTH, -1.0, mats)
    build_wheel_assembly("Wheel_RR", rr_pos, REAR_TIRE_RADIUS, REAR_TIRE_WIDTH, 1.0, mats)

    build_brake_caliper("BrakeCaliper_FL", fl_pos, FRONT_TIRE_RADIUS * 0.50, FRONT_TIRE_WIDTH, -1.0, True, mats)
    build_brake_caliper("BrakeCaliper_FR", fr_pos, FRONT_TIRE_RADIUS * 0.50, FRONT_TIRE_WIDTH, 1.0, True, mats)
    build_brake_caliper("BrakeCaliper_RL", rl_pos, REAR_TIRE_RADIUS * 0.50, REAR_TIRE_WIDTH, -1.0, False, mats)
    build_brake_caliper("BrakeCaliper_RR", rr_pos, REAR_TIRE_RADIUS * 0.50, REAR_TIRE_WIDTH, 1.0, False, mats)

    report_bounds()

    if args.save_blend:
        os.makedirs(os.path.dirname(os.path.abspath(args.save_blend)), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(args.save_blend))
        print(f"SAVED_BLEND={os.path.abspath(args.save_blend)}")

    if args.preview_dir:
        render_workbench_previews(os.path.abspath(args.preview_dir))

    out_path = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
    )
    print(f"EXPORTED_GLB={out_path}")


if __name__ == "__main__":
    main()
