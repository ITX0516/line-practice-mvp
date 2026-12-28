# License / physics notes

## What drives the car
This MVP uses a **custom arcade vehicle model** in `scripts/car_controller.gd`
(CharacterBody3D + throttle/brake/steer). It is **not** rustyAC physics and
**not** Godot VehicleBody3D.

## Why not rustyAC for this APK
rustyAC's `VanillaCar` / `RollingChassis` require an Assetto Corsa-format
car data folder (`car.ini`, `suspensions.ini`, tyre curves, etc.). This project
does **not** bundle Kunos/AC content. No synthetic full car dataset was
produced for this MVP.

The previous evaluation linked `rustyac-physics` into a Godot GDExtension probe
successfully (step clock only), under GPL-3.0-or-later.

## Assets
Track and car meshes are generated at runtime from primitive boxes. No AC
models, textures, or ini files are included.
