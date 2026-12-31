# Current status

Updated: 2026-12-31. Product scope: Android, original Porsche 911 GT3 R 2016 + Spa. Desktop is a validation host. The repository uses rustyAC Vanilla physics; the Godot renderer and animation integration have their own verification requirements.

The earlier workspace review is `../PROJECT_REVIEW_2026-12-30.md` relative to the repository root. It is a historical snapshot before this repair, not a live task list. Earlier chat completion labels have not been carried forward.

## Current maintenance work

| Area | Change | Evidence required |
| --- | --- | --- |
| Scene startup | Repair invalid indentation; explicitly compile every owned script and entry scene | `test_project`, `test_scene` |
| Bundled resources | Content inventories, complete-file checks, staging and rollback replace `.ready = ok` | `test_bundle_cache`: legacy migration, same-size update, damaged install, failed update, ZIP update |
| Car import | Shared materials; original parent pivots; one consistent coordinate conversion | `test_visual_import`, native transform tests |
| Steering | Original pivot axis and physics steering angle replace guessed hand/shifter offsets | bundled 911 import and mobile scenario |
| Transparency | Preserve source blend/cutout mode and threshold through export and load | `test_pack_materials`, bundled scenario, viewport capture |
| Local build | Explicit target, matching DLL deployment and digest check | `native/build_windows.ps1` |
| CI | Linux host extension and verification before Android export; no ignored import errors | workflow updated; remote execution must be recorded separately |

## Android 0.8.3 rejection and 0.8.4 repair

The user reports that the delivered 0.8.3 APK shows a fixture car/track rather than the original 911 + Spa. Treat that release as rejected; a successful Actions run did not establish playable Android behavior.

The delivered APK has SHA-256 `1770e8f7f4662581f091dd070545507b27128a5fb579f3460fafa7faf6d200cb` and source `9f9d0fa`. Inspection of its exported inventories reproducibly reports 65 errors: the car inventory is absent, AC CSV data was imported as translation tables, and the Spa inventory includes editor sidecars whose bytes change during export. Installing Spa from the extracted APK assets returns an empty path. Desktop checks previously hid this problem by falling back to a local AC installation. The precise cause of the reported 911 fallback on the user's phone has not been independently observed.

The 0.8.4 candidate (version code 16) preserves raw AC CSV files before editor import, excludes generated sidecars from inventories, and verifies built-in car data/model files into a separate cache. Legacy one-time car copies cannot override the bundled 911. Requested content failures stay behind an explicit error screen with a route back to menu/logs. The fixture oval/car are no longer presented as a successfully loaded 911 + Spa. A menu indentation error that left quality controls unattached and leaked their resources is fixed.

`tools/verify.ps1` now checks the real menu/start path and requires bundled paths for the 911 and Spa, plus the actual track visual pack. Local Windows result: all 11 checks pass. The native renderer additionally excludes track authoring marker subtrees; physics and spawn/reset transforms are unchanged. `tools/verify_apk.py` checks every inventoried byte after export; `tools/verify_apk_runtime.py` runs the exported compiled scripts and assets with a host extension in a fresh profile, then damages legacy/bundled caches and verifies recovery. These checks are added before artifact upload. The first 0.8.4 candidate (`e229423`, Actions `52887015963`) passed 315 asset checks and exported cold/upgrade runs, but graphical review found an additional blocker, so it is not the final delivery.

### Visible marker-cube blocker

The Spa source gives `AC_PIT_*`, `AC_START_*`, `AC_HOTLAP_START_*` and `AC_TIME_*` locator nodes visible one-metre cubes with the asphalt material. Batching them into track visuals placed an opaque cube around the spawn/cockpit. A real-scene regression found a triangle 0.612 m in front of the driver. The native visual importer now omits these specific locator subtrees while keeping crew/props, physical track data and all locator transforms intact. Both bundled visual packs were regenerated: only their manifest, inventory and one mesh changed. Lite: 79 meshes / 663,622 triangles; perf: 86 meshes / 1,466,558 triangles (672 locator triangles removed from each).

Native renderer build/deployment succeeded; native tests: 3/3 passed. Shared Windows checks: 11/11 passed, including the new cockpit clearance regression. Graphical Godot Forward Mobile captures of lite/perf chase and cockpit views show the 911 and Spa road without the locator cube. Evidence: `.local/repro/before-track-markers/cockpit-clearance-red.log`, `.local/repro/export-*-without-markers.log`, `.local/delivery/android-0.8.4-marker-repair/source-viewport/`. Materials remain a simplified Godot rendering of the original content; no complete visual-fidelity claim is made. The revised remote build is **successful**: Actions `52958377229`, source `a1022015fb831690411f738e1380e203ecf8f77f`. CI passed all 11 shared checks, verified 315 raw assets in the final APK, ran its exported scripts/assets through cold-start and damaged-cache recovery with cockpit clearance, and verified the existing signer. Final delivery: workspace `exports/line-practice-mvp-v0.8.4.apk`, 156,005,021 bytes, Android version code 16 / package `com.linepractice.mvp`. SHA-256: `f3b4e7e398b3c63af739b6133e9c4eee0d6797662c8fca8617113b6fd26f15f4`. The downloaded APK matches CI's SHA256SUMS and source-commit file. Its binary Android manifest was inspected; version/package match.

Windows verification used the final APK's exported compiled scripts and assets with the host extension (not the Android native library): lite and perf each passed graphical cold-start and damaged-cache recovery. Actual chase/cockpit captures were inspected and show the 911 and Spa road without the marker cube. A separate smoke harness injected an `InputEventScreenTouch` into the displayed GAS pedal: throttle 0.65, 22.59 m travelled in 4 simulated seconds, final speed 42.57 km/h, on-track true. This is a short acceleration check, not a lap or physical touchscreen test. Evidence: `.local/delivery/android-0.8.4-52958377229/delivery.json`, `windows-lite/`, `windows-perf/`, `ci-logs/`. The APK signer verified in CI is unchanged: `356dfbf078bcb6cab95a57349571eb1ac8762969cff61f89999a13f15e3e990a`.

Android device validation remains outstanding: native startup/display on the user's GPU, physical multitouch/controller, audible playback, memory/performance and a full Spa lap. Materials/rendering remain simplified; this delivery fixes missing bundled content and the spawn-marker obstruction, not complete AC visual fidelity.

## Existing behavior and pending features

- rustyAC physics, touch controls, keyboard/controller bindings, menus, timing, six camera presets, and sampled engine audio exist. A passing simulated controller test does not prove physical controller behavior.
- Driver skeleton/hand animations and original shift animations are pending. Steering motion alone does not complete the driver/interior feature.
- Camera presets exist; position and FOV settings are pending.
- The previously reported AGA implementation was rolled back. Current code has simplified steering assistance; native import/support for Advanced.Gamepad.Assist v1.5.5 is pending.
- Additional menu vehicles and the oval remain as existing validation fixtures. This maintenance pass does not redesign the menu.
- Continue the user's requested feature order: interior/driver work, then adjustable cameras; track AGA independently. Mobile display failures remain release blockers.

## Verification levels

1. Native build: Rust compiles and the deployed host DLL matches the result.
2. Automated desktop checks: scripts, caches, materials, bundled 911 + Spa, cameras, HUD/audio resources.
3. Visual review: a capture of the actual game viewport using the mobile renderer.
4. Android packaging: cross-build, export, contents, native dependencies and signature.
5. Android hardware: cold start and upgrade, display, multitouch, real controller, audible playback, memory/performance, and a complete Spa lap.

Only checks actually run count as verified. Levels 4 and 5 are not implied by desktop checks. The current source changes must not be confused with older APKs under the workspace's `exports/` directory.

## Working agreements

- One writer per checkout; use separate worktrees for concurrent modifications.
- Keep product logic, original-engine references, generated content, and historical artifacts distinct.
- Record the command, result and remaining gap for each milestone.
- Use `tools/verify.ps1` for the shared local/CI checks. Evidence is written to `.local/verification/`.
