# Line Practice — Android

Android 走线练习项目：固定原版 Porsche 911 GT3 R 2016 + Spa。车辆物理由 rustyAC Vanilla 计算；Godot 负责画面、输入、界面和音频播放。电脑用于开发与验证。

当前功能、实际验证和缺口统一记录在 [docs/STATUS.md](docs/STATUS.md)。历史聊天中的“完成”状态不作为验收依据。

## 本机开发

已有环境：Steam Godot 4.8、Rust 1.97.0 GNU、MSYS2 UCRT64。无需为本项目再安装一份 Godot。

在项目根目录运行（PowerShell 7）：

```powershell
pwsh -File native/build_windows.ps1
pwsh -File tools/verify.ps1
```

构建脚本使用明确的 `x86_64-pc-windows-gnu` target，从对应产物目录部署 DLL 并核对摘要。MSYS2 安装在其他位置时传 `-MinGW <ucrt64/bin>`。

验证脚本会查找已有的 Godot。其他位置可显式指定：

```powershell
pwsh -File tools/verify.ps1 -Godot 'D:/steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe'
```

验证包括资源导入、内容清单、脚本编译、缓存升级/失败恢复、透明材质、手柄逻辑、车辆物理、911 模型、主场景和内置 911 + Spa 场景。日志、JSON 结果存于 `.local/verification/`。

原生坐标数学的回归检查在 `native/rustyac_bridge/` 运行，GNU gcc 需要在 PATH：

```powershell
cargo +1.97.0-x86_64-pc-windows-gnu test --locked --release --target x86_64-pc-windows-gnu --lib
```

## 运行与画面检查

Steam Godot 打开 `project.godot`，按 F5。产品使用内置资源，不要求手机导入整个 AC 安装。

桌面也可以预览手机触控界面：

```powershell
& 'D:/steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe' --path . -- --touch-ui
```

需要保存实际游戏画面时，用图形模式运行场景检查。该检查从游戏 viewport 保存图片；不要加 `--headless`：

```powershell
& 'D:/steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe' --path . --script tests/test_mobile_scene.gd -- --touch-ui --capture=C:/Temp/line-practice.png
```

## 资源与缓存

- 原车物理数据和 911 模型位于 `car_data/`。
- Spa 物理包位于 `track_data/spa_pack.zip`。CI 解压为独立文件后再导出 APK。
- 手机视觉包是 `track_data/spa_visual/`（lite）与 `spa_visual_perf/`（完整几何、较低分辨率贴图）。可选 full 包不入库。
- 视觉包的 `manifest.cfg` 保存模型、贴图、透明模式和裁切阈值；`bundle.cfg` 保存文件长度与内容摘要。
- 运行时验证版本与文件长度，在临时目录复制并校验，通过后替换缓存。复制失败时保留旧的完整安装。
- 修改资源后必须更新内容清单。正常验证命令会执行这一步；视觉导出器也会自动生成。

从本机 AC 资源重新导出视觉包：

```powershell
& $env:GODOT_BIN --headless --path . --script tools/export_spa_visual.gd -- --mode=lite --track=D:/steam/steamapps/common/assettocorsa/content/tracks/spa
& $env:GODOT_BIN --headless --path . --script tools/export_spa_visual.gd -- --mode=perf --track=D:/steam/steamapps/common/assettocorsa/content/tracks/spa
```

这里的 `GODOT_BIN` 应设为已有 Godot 可执行文件的完整路径。手工调整其他包后，可单独运行 `tools/prepare_content.gd`。

## 代码位置

| 位置 | 职责 |
| --- | --- |
| `native/rustyac_bridge/` | 333.33 Hz 物理桥、遥测、Godot 网格构建 |
| `native/rustyac_bridge/src/kn5_import.rs` | KN5 材质、静态几何和原始可动节点 |
| `scripts/car_controller.gd` | 车辆加载、输入下发、物理推进 |
| `scripts/bundled_cache.gd` | 有版本、可恢复的资源缓存 |
| `scripts/main.gd` | 场景加载、镜头、HUD 和方向盘显示 |
| `scripts/ios_controls.gd` | 手机触控层 |
| `scripts/engine_audio.gd` | 911 引擎采样分层播放 |
| `third_party/rustyAC/` | 产品实际链接的引擎代码 |
| `tools/`、`tests/` | 资源处理与共享验证入口 |

## Android 构建与验收

.github/workflows/android.yml 构建 Android 扩展、Linux 验证扩展，执行共享验证，再导出 APK。共享验证在编辑器导入前保护 AC 原始 CSV，避免被转换成翻译表。导出后还必须校验 APK 内所有清单文件的长度与摘要，并直接运行 APK 中导出的脚本和资源，覆盖首次启动及损坏缓存恢复；签名检查单独保留。

```powershell
py -3 tools/verify_apk.py ../exports/line-practice-mvp-v0.8.4.apk
py -3 tools/verify_apk_runtime.py ../exports/line-practice-mvp-v0.8.4.apk --godot "$env:GODOT_BIN" --graphics
```

第二条命令使用桌面扩展验证导出内容，会保存实际游戏视口；它不替代 Android 原生库和 GPU 的真机验证。远程工作流是否通过需要查看对应运行，不能由本地测试推断。

Android 真机的显示、触屏、实体手柄、有声播放、性能及完整一圈仍需实测。车手/换挡动画、相机位置与 FOV 调节、AGA mod 支持的状态见 `docs/STATUS.md`。

许可证及第三方内容说明见 [LICENSE-NOTES.md](LICENSE-NOTES.md)。
