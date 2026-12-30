# Project rules

Read `docs/STATUS.md` for scope, current evidence, and pending work. User instructions override these defaults.

- Product: Android, original Porsche 911 and Spa, rustyAC physics with a Godot presentation layer. Desktop and the oval support testing.
- Preserve input/UI, spawn/reset, and physics unless the task includes them. Keep changes focused; avoid wholesale rollback or broad formatting of unrelated code.
- Native source changes: build with `pwsh -File native/build_windows.ps1` on this Windows machine. It uses an explicit GNU target, deploys the matching DLL, and checks its digest. Do not copy `target/release/` by hand.
- Verification: run `pwsh -File tools/verify.ps1`. It imports resources, prepares inventories, compiles scripts, and runs the regression and bundled mobile-scenario checks. `GODOT_BIN` or `-Godot` selects a different existing executable.
- For native math changes, also run `cargo +1.97.0-x86_64-pc-windows-gnu test --locked --release --target x86_64-pc-windows-gnu --lib` in `native/rustyac_bridge/`. GNU gcc must be on PATH.
- Bundle changes: use `tools/export_spa_visual.gd`; it writes material modes and an inventory. For other bundle edits, regenerate inventories with `tools/prepare_content.gd`. Never use a boolean ready marker as an asset version.
- Rendering claims need a game-viewport capture plus runtime checks. `tests/test_mobile_scene.gd -- --touch-ui --capture=<absolute.png>` captures the actual viewport when run with a graphical renderer. Headless success alone does not prove visual quality.
- Put logs, temporary fixtures, and captures under `.local/`, which is ignored. Do not add temporary output to application menus.
- Update `docs/STATUS.md` when behavior or verification changes. Keep missing features and untested hardware explicit. Never mark an entire feature complete from compilation or file presence alone.
- CI must fail on script/runtime errors and run the bundled scenario before APK export. Keep APK structure/signature checks as a separate packaging check.
