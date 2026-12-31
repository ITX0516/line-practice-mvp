# Current handoff — 2026-12-31

## Delivered Android repair

APK: workspace `exports/line-practice-mvp-v0.8.4.apk` (156,005,021 bytes), package `com.linepractice.mvp`, version code 16.

- Source: `a1022015fb831690411f738e1380e203ecf8f77f` on `fix/android-bundled-content-0.8.4`.
- Successful Actions run: `52958377229`.
- APK SHA-256: `f3b4e7e398b3c63af739b6133e9c4eee0d6797662c8fca8617113b6fd26f15f4`.
- Signer unchanged and verified by CI: `356dfbf078bcb6cab95a57349571eb1ac8762969cff61f89999a13f15e3e990a`.
- Evidence: `.local/delivery/android-0.8.4-52958377229/`, including `delivery.json`, CI logs, verification artifacts and actual final-APK viewport captures.

The user rejected 0.8.3 because the phone showed only fixture content. That APK remains historical evidence; do not recommend it. The first 0.8.4 candidate (`e229423`, Actions `52887015963`) is also historical evidence: graphical review found the marker-cube blocker before delivery. Use the `a102201` APK above.

## Root causes and fixes

1. Godot imported AC CSV simulation data as translation tables, dropping the originals during APK export. The Spa inventory also included editor sidecars whose exported bytes changed. Installing Spa from the old APK deterministically failed. Protect CSVs before import, inventory raw content only, and check all inventoried bytes in the final exported APK.
2. Legacy car copies trusted file existence. Built-in 911 data/model files now use a separate verified transactional cache. The specific 911 failure on the user's physical phone has not been independently diagnosed.
3. Spa KN5 locator nodes (`AC_PIT_*`, `AC_START_*`, `AC_HOTLAP_START_*`, `AC_TIME_*`) carried visible unit-cube meshes using asphalt. Batching placed a cube 0.612 m in front of the driver. The native visual importer excludes those exact locator subtrees; physics and spawn/reset transforms are unchanged. Regenerated lite/perf packs each remove 672 locator triangles. Lite: 79 meshes / 663,622 triangles; perf: 86 meshes / 1,466,558 triangles. Only manifest, inventory and one binary mesh changed per pack.
4. Requested product loads now retain an explicit error screen on data/model failure. The fixture scene is not presented as a successful 911 + Spa load. Menu quality controls no longer become orphaned due to incorrect indentation.

## Evidence and limits

- `native/build_windows.ps1`: built/deployed renderer DLL; digest checked. Native tests: 3/3 passed.
- `tools/verify.ps1`: Windows 11/11 passed on the final source; CI Linux 11/11 passed. The real menu/start path requires built-in caches, actual car/track visuals and clear cockpit space.
- `tools/verify_apk.py`: 315 raw files in the downloaded final APK match inventories. Binary manifest: version 0.8.4, code 16, correct package. Local copied APK matches CI digest/source.
- `tools/verify_apk_runtime.py ... --graphics`: final exported scripts/assets with a Windows host extension, lite and perf, cold-start and damaged-cache recovery all passed. Chase/cockpit captures were viewed.
- `.local/repro/test_apk_touch_drive.gd` was added only to the isolated extracted fixture. A real touch event on the displayed GAS pedal drove the 911 on Spa: throttle 0.65, 22.59 m in 4 simulated seconds, 42.57 km/h, on-track true. Logs/capture in `windows-lite/touch-drive.*`.
- Android ARM64 build, APK export/contents and signature checks passed in CI. Actual Android native startup, GPU display, hardware controls, audio, memory/performance and a full Spa lap remain unverified. Desktop host tests do not substitute for these.
- Materials remain a simplified Godot rendering. Driver/shift animation, adjustable camera positions/FOV and real AGA support remain pending.

## Resume

Prioritize the user's feedback from installing 0.8.4. Do not claim Android acceptance or an entire completed port. Keep original Porsche 911 GT3 R 2016 + Spa as the product; other vehicles/oval are fixtures. Preserve all current work and the existing untracked `shot_lite.png.import`.

Normal GitHub DNS briefly failed; `git -c http.version=HTTP/1.1 -c http.curloptResolve=github.com:443:140.82.112.3 push` worked with TLS verification intact. No global network settings were changed. Delivery downloads used `.local/repro/download-apk-ranges.py` to work around slow single-connection transfers.

Original governance backup: workspace `.workbuddy-ai/checkpoints/governance-20261230-174933/`.
