# WetTrackProto — Minimal 3D Racing Prototype (Godot 4.8 Forward+)

Intentionally flat, bare-bones baseline 3D racing prototype designed so shaders, wet asphalt, clouds, lighting, shadows, particles, and post-processing can be layered on cleanly one step at a time without touching the deterministic race simulation.

## Project Structure

- `project.godot` — Godot 4.8 project configured for `Forward+` (`1280x720`, 60 Hz physics).
- `scenes/main_race.tscn` — Main scene (`MainRace` root `Node3D`).
- `scenes/car_base.tscn` — Reusable flat-shaded car (`CarRoot`, BoxMesh chassis, 4 wheel axle/spin nodes facing `-Z`, and empty `Marker3D` anchors for future layers).
- `scripts/track_builder.gd` — Procedural `ArrayMesh` generator along `TrackPath` (`Path3D`/`Curve3D`) with road, alternating red/white curbs, runoff shoulders, barriers, embankment skirts, `StaticBody3D` trimesh collisions, and cached spline speed profile.
- `scripts/car_controller.gd` — Flat livery assignment, forward-speed wheel roll, front-wheel curvature steering, and anchor getters.
- `scripts/race_manager.gd` — 8-car deterministic spline-following AI loop with fixed RNG seed (`42069`), per-car racing lines/speed/braking curves, replay reset, and optional Car 0 player control.
- `scripts/race_camera_rig.gd` — Low chase/broadcast `Camera3D` rig behind the pack with replay snap and camera toggle.
- `scripts/race_environment_controller.gd` — Exported `lighting_preset`, `weather_rain`, and visual layer flags (`layer_wet_asphalt`, `layer_reflections`, `layer_shadows`, `layer_clouds_and_sky`, `layer_particles_spray`, `layer_car_lights`, `layer_post_processing`).
- `scripts/race_hud.gd` — Minimal toggleable corner status overlay.
- `scripts/screenshot_helper.gd` — CLI fixed-camera screenshot hook for identical-position progress captures.
- `materials/` — Flat matte `StandardMaterial3D` `.tres` placeholders (`asphalt_flat`, `curb_red_flat`, `curb_white_flat`, `shoulder_flat`, `barrier_flat`, `terrain_flat`, `wheel_flat`).
- `assets/models/`, `assets/textures/`, `shaders/` — Empty directories ready for future visual layers.
- `screenshots/` — Fixed-camera milestone screenshots captured at identical pose (`Vector3(2.2, 3.8, 49.0)` looking at `Vector3(0.5, 0.9, 6.0)`, FOV `58°`).

## Track Summary

- **Perimeter**: `2054.70 m` closed loop (`12.0 m` road width, `1.2 m` red/white curbs, `1.0 m` shoulders, `0.6 m × 1.15 m` outer barriers).
- **Elevation**: `0.18 m` (main start/finish straight) to `9.62 m` (back ridge S-curves), max grade ~`2.15%`.
- **Terrain**: `2200 m × 2200 m` flat matte green ground plane with `WorldBoundaryShape3D` collision.

## Controls

- `R` — Reset and deterministically replay the race from the start.
- `P` — Toggle player control on Car 0 (`WASD` or `Arrow Keys`).
- `C` — Toggle between `CHASE` (pack broadcast rig) and `GRID` (static reference camera).
- `H` — Show/hide the corner HUD.

## Car Anchor Nodes (`car_base.tscn`)

Each spawned car exposes empty `Marker3D` anchors directly under `CarRoot`:
- `WheelSpray_FL`, `WheelSpray_FR`, `WheelSpray_RL`, `WheelSpray_RR`
- `Headlight_L`, `Headlight_R`
- `Taillight_L`, `Taillight_R`
- `RearWingMist`

## Progress Screenshots (Same Fixed Camera Position)

1. `screenshots/01_track_and_environment.png` — Track, curbs, shoulders, barriers, ground plane, baseline lighting & flat blue sky.
2. `screenshots/02_cars_grid_added.png` — 8 flat-livery cars spawned on the staggered starting grid.
3. `screenshots/03_final_prototype.png` — Completed prototype with camera rig, environment controller, and HUD (`t = 0.00s`).
4. `screenshots/04_launch_motion_t2s.png` — Deterministic launch motion (`t = 2.00s`) captured from the exact same camera position.

To recapture from the same reference pose:

```bash
godot4 --path . --rendering-method forward_plus -- \
  --screenshot=/abs/path/out.png --frames=5 --race-time=0.0 --use-ref-cam=1
```
