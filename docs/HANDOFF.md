# Current handoff — 2026-12-31

Priority: repair the user's rejected APK before further feature work. Android product remains Porsche 911 GT3 R 2016 + Spa; the fixture oval and other vehicles are not the acceptance target.

## Rejected delivery

- APK: workspace `exports/line-practice-mvp-v0.8.3.apk`, source `9f9d0fa`.
- SHA-256: `1770e8f7f4662581f091dd070545507b27128a5fb579f3460fafa7faf6d200cb`.
- Actions run `52762022778` succeeded, but the user reports only the fixture car/track. Do not treat CI success as Android acceptance.
- `py -3 tools/verify_apk.py ../exports/line-practice-mvp-v0.8.3.apk` reproduces 65 inventory/export errors. AC CSVs became translation tables, their original files disappeared, and generated sidecars changed. Spa installation from the exported assets fails. The user's 911 fallback has not been diagnosed on the physical device.
- Evidence: `.local/repro/apk-content-before.log`, `.local/repro/apk-bundle.log`, `.local/delivery/android-0.8.3-52762022778/`.

## Active repair

Branch: `fix/android-bundled-content-0.8.4`, Android version 0.8.4 / code 16.

- Protect raw AC CSVs with the keep importer before the first editor import; omit editor sidecars from inventories.
- Use a verified, separate built-in car cache rather than trusting legacy one-time data/model copies.
- Require successful 911/Spa data and visual loads; show a recoverable error screen instead of the fixture scene on failure.
- Exercise the real menu/start path and assert that content comes from the bundled caches, never a desktop AC fallback.
- Fix the menu quality-control indentation that orphaned controls and leaked resources on menu exit.
- Validate the final exported APK's complete inventories and run its compiled scripts/assets using the host extension. Cover fresh launch and damaged-cache recovery.

Local Windows command `pwsh -File tools/verify.ps1`: all 11 checks pass.

The first 0.8.4 candidate (`e229423`, Actions `52887015963`) succeeded, with 315 exported assets verified and both cold/upgrade scenarios passing. Its APK is retained under `.local/delivery/android-0.8.4-52887015963/apk/`, not delivered as the final package. Graphical inspection found that visible Spa locator cubes had been batched into asphalt; one blocked the cockpit 0.612 m ahead. Native visual import now excludes those locator subtrees only. The physical track and spawn/reset transforms are unchanged. `native/build_windows.ps1` succeeded; native tests: 3/3 passed. Regenerated lite/perf packs differ in only manifest, inventory and one binary mesh per pack. New triangle counts: lite 663,622; perf 1,466,558. The real menu/mobile test now checks cockpit clearance and passes. Both qualities' actual source viewport captures show the road and 911; `.local/delivery/android-0.8.4-marker-repair/source-viewport/`.

The revised cloud build, final APK graphical checks, and delivery still need to be recorded.

## Next actions

1. Commit/push the marker-cube renderer/pack repair and dispatch `android.yml` again for this branch. Do not deliver the first `e229423` candidate.
2. Inspect any CI failure without bypassing the new content/runtime checks.
3. Download the new APK and verification artifacts, verify its source commit/digest/version/signer, and run the final APK runtime check with viewport captures on Windows.
4. Deliver the new local APK path and update STATUS/HANDOFF with actual results. Physical Android start, display, controls, performance and a full Spa lap still need a device test.

Original governance backup: workspace `.workbuddy-ai/checkpoints/governance-20261230-174933/`. Preserve unrelated work, including the existing untracked `shot_lite.png.import`.

Driver/shift animation, adjustable camera positions/FOV, and actual AGA mod support remain pending. Do not label the complete port finished.
