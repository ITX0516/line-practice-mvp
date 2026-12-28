# Line Practice MVP

极低模赛道 + 赛车的走线练习。Godot 4.8 项目，车辆物理是 **rustyAC Vanilla**（Assetto Corsa 1:1 移植，333.33 Hz）。

## 物理

- 车由 rustyAC 的 `rustyac-physics` 全权计算，Godot 只负责画面、触控、镜头。没有用 Godot `VehicleBody3D`，也不是自写街机模型。
- Rust 物理通过 GDExtension 节点 `RustyACCar`（`addons/rustyac_physics/`，源码在 `native/rustyac_bridge/`）接进 Godot：
  - `scripts/car_controller.gd` 每个 60 Hz 物理帧调用 `advance(delta)`，扩展内部按 3 ms 步长（`DT = 0.003`，333.33 Hz）用累加器补跑 5~6 步；
  - 渲染时 `sample_transform()` 在最近两步之间插值；
  - 自动离合 + 自动变速箱（手机没有离合/档杆），出生流程照搬游戏：落地静置 400 步 → 升档脉冲 10 步进 1 档 → 稳定 60 步；
  - 坐标：AC 左手系（+Z 车头）↔ Godot 右手系（-Z 车头），转换在扩展里做。
- 地面：桥里自己实现了 AC 的 `RayTrackCollisionProvider`（`OvalGround`），平面 y=0，椭圆沥青环（半径 55/35 m、半宽 5 m，与 `scripts/track_builder.gd` 一致）；环外是 AC 原版 `surfaces.ini` 的 `[GRASS]` 表面（抓地 0.6、脏污、颠簸），轮胎每步都通过这个接口取地面，冲出赛道会明显掉抓地、打滑。护栏仍然只是画面：还没有墙体碰撞（那要 kn5 物理网格 `Track` + `TrackGround`），车能穿过护栏开出去。
- 车辆数据从你自己电脑上的 Assetto Corsa 安装读取（`content/cars/<model>/data`，`data.acd` 由 rustyAC 原地解密），**本仓库不包含任何 Kunos / Assetto Corsa 资源**。查找顺序：环境变量 `RUSTYAC_CAR_DATA` → `res://car_data/<model>/data`（已 gitignore，可放自己的副本）→ `AC_ROOT` → Steam 库里的 `steamapps/common/assettocorsa`。
- 默认车 `ks_toyota_gt86`，可用 `--car=<model>`（引擎参数或 `--` 后的用户参数）或环境变量 `RUSTYAC_CAR` 换车。实测可加载：`ks_toyota_gt86`、`ks_mazda_mx5_nd`、`bmw_z4`、`bmw_m3_e92`、`abarth500`、`ks_porsche_718_cayman_s`、`ferrari_458`。rustyAC 不支持的（四驱、KERS/ERS、后轮转向、strut/axle 悬挂等）会在加载时返回原因。

## 操作

- 左下 ◀ ▶：转向（扩展内做转向速率平滑，松手回正更快）
- 右下：油门
- 右中：刹车
- 桌面调试：方向键 ↑ ↓ ← →

HUD 左上显示速度、物理状态（每帧步数 / 累计步数 / 档位 / 转速）。

## 在电脑上运行

1. 装好 Godot 4.8（Steam 版即可）和正版 Assetto Corsa（含 `content/cars/ks_toyota_gt86`）。
2. 用 Godot 打开本目录（`project.godot`），或命令行：
   ```
   godot --path . -- --car=ks_toyota_gt86
   ```
3. 找不到车时设置 `AC_ROOT` 指向 AC 安装目录，或 `RUSTYAC_CAR_DATA` 指向某个 `data` 文件夹。

## 构建 Rust 扩展（Windows）

`addons/rustyac_physics/bin/rustyac_bridge.dll` 已随仓库提交，只想跑游戏不用重建。改了 `native/rustyac_bridge/src/lib.rs` 后：

```bash
export PATH="$HOME/.cargo/bin:/d/MSY32/ucrt64/bin:$PATH"   # cargo + MinGW gcc
cd native/rustyac_bridge
cargo +1.97.0-x86_64-pc-windows-gnu build --release
cp target/release/rustyac_bridge.dll ../../addons/rustyac_physics/bin/rustyac_bridge.dll
```

- 工具链：Rust 1.97.0（`rustup toolchain install 1.97.0-x86_64-pc-windows-gnu`），本机没有 MSVC，所以用 GNU 工具链 + MSYS2 ucrt64 gcc 16.2。
- 依赖：`godot` 0.5.6（gdext，`api-4-7` 预编译绑定，Godot 4.8 运行时正常加载）+ 内嵌的 rustyAC 四个 crate（`third_party/rustyAC/crates/`：`rustyac-physics`、`rustyac-math`、`rustyac-ode`、`rustyac-content`，来自 rustyAC `ac7ec2f`）。
- 实测（Windows 桌面，RTX 4070 笔记本，release）：每 3 ms 步约 **10~16 µs**（GT86 ≈ 12~14 µs，718 Cayman S ≈ 16 µs），60 fps 下每帧 5~6 步 ≈ 0.08 ms，占比可忽略。

## 测试

```bash
# 扩展冒烟测试：加载车 → 1 秒正好 333 步 → 全油门 6 秒（沥青 78 km/h）→ 刹停
# → 同条件草地起步（54 km/h，验证 [GRASS] 表面真的被轮胎读到）→ 打印每步耗时
godot --headless --path . -s tests/test_rustyac.gd -- --car=ks_toyota_gt86

# 端到端：加载真实主场景，用简易纯追踪转向沿椭圆跑 10 秒（全程不出界），
# 检查 Car 节点位移、速度、HUD
godot --headless --fixed-fps 60 --path . -s tests/test_scene.gd
```

## 安卓

- 桌面版已验证。安卓真机**还没跑过**：本机没有 Android SDK/NDK，没编出 `rustyac_bridge.android.arm64.so`（`.gdextension` 里的 android 两行先注释着）。
- 出安卓包时：装 NDK → `rustup target add aarch64-linux-android` → 用 cargo-ndk 或配置 NDK 链接器编译 `rustyac_bridge` 为 `addons/rustyac_physics/bin/rustyac_bridge.android.arm64.so` → 取消 `.gdextension` 里 android 两行注释 → Godot 导出。车辆数据不能打进 APK，需要让用户在手机上任选一个位置放自己的 AC `data`（或首启从 PC 拷入），这步也还没做。
- 333 Hz 下手机每帧要跑 5~6 步，单步桌面约 12 µs，手机预计慢几倍，发热/续航待真机测。

## 安装（旧版 APK）

从 Releases 下载 `line-practice-mvp.apk`（旧版，自写街机物理，不是 rustyAC）。仅 arm64-v8a，最低 Android 7（API 24）。包名：`com.linepractice.mvp`

## 许可证

- rustyAC 是 GPL-3.0-or-later，且从 AC 反编译移植；本仓库内嵌的 `third_party/rustyAC` 与 `native/rustyac_bridge`（链接了它）同样按 GPL-3.0-or-later 提供。对外分发需要整项目按 GPL 提供源码，Kunos 的态度未知；自用/研究没问题。详见 `LICENSE-NOTES.md`。
