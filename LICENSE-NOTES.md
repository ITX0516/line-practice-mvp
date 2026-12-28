# License / physics notes

## What drives the car
`scripts/car_controller.gd` drives a `RustyACCar` node: the Rust GDExtension in
`addons/rustyac_physics/` (source: `native/rustyac_bridge/`), which links
`rustyac-physics` from `third_party/rustyAC/`. That is **rustyAC's Vanilla
physics**, a 1:1 port of Assetto Corsa's own car physics, stepped at AC's 3 ms
(333.33 Hz) rate from a 60 Hz Godot `_physics_process` accumulator.

It is **not** a custom arcade model and **not** Godot's `VehicleBody3D`.

## Licensing
- rustyAC is **GPL-3.0-or-later** and is ported from Assetto Corsa's code
  (Kunos Simulazioni). The vendored crates in `third_party/rustyAC/` keep their
  GPL license (`third_party/rustyAC/LICENSE-GPL`, `LICENSING.md`,
  `THIRD_PARTY_NOTICES.txt`).
- `native/rustyac_bridge/` links `rustyac-physics`, so the bridge and the built
  `addons/rustyac_physics/bin/rustyac_bridge.dll` are distributed under
  GPL-3.0-or-later as well. Publishing the game means publishing the whole
  project's source under the GPL; Kunos' position on ports like this is not
  settled. Personal use / research is fine.
- `third_party/rustyAC` is a trimmed copy of https://github.com/thesupersupersigma/rustyAC
  at commit `ac7ec2f` (only the four crates `rustyac-physics` needs).

## Assetto Corsa content
rustyAC's `VanillaCar` / `RollingChassis` need an Assetto Corsa-format car data
folder (`car.ini`, `tyres.ini`, `drivetrain.ini`, tyre curves, ...). This project
does **not** bundle Kunos/AC content: the car data is read at runtime from the
user's own AC install (`content/cars/<model>/data`, with `data.acd` decrypted in
place by rustyAC), or from `RUSTYAC_CAR_DATA` / `res://car_data/` (git-ignored).

## Assets
Track and car meshes are generated at runtime from primitive boxes. No AC
models, textures, or ini files are included.

## Known limits
- Desktop: with an AC install present the car drives on the real `spa` track
  (rustyAC `Track` physics meshes, surfaces and walls; visuals are the same
  physics meshes coloured by surface, no textures). Without a track (e.g. on
  Android, where no track files exist yet) it falls back to the flat oval ground
  (asphalt ring + AC's `[GRASS]` surface, no barrier collision).
- Desktop (Windows, Godot 4.8) is tested; the Android build of the extension has
  been produced by GitHub Actions but not yet run on a device.
- Gamepads (Xbox 360 / PS4, SDL standard layout) are mapped and unit-tested with
  a fake pad; they have not been tried with real hardware yet.
