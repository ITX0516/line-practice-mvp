# Current status

Updated: 2026-12-30. Product scope: Android, original Porsche 911 GT3 R 2016 + Spa. Desktop is a validation host. The repository uses rustyAC Vanilla physics; the Godot renderer and animation integration have their own verification requirements.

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

Resumed on 2026-12-30 to package Android 0.8.3 (version code 15). The current Windows DLL was rebuilt and deployed with matching digest. Scene teardown now stops looping audio before removing the scene; accelerated tests allow the real audio mixer to retire playback. Targeted scene and bundled mobile-scenario checks pass. Full verification and the new remote APK build are being run; do not confuse their results with older artifacts.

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
