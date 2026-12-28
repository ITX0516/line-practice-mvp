# Line Practice MVP

极低模赛道 + 赛车的走线练习。Godot 4.8 项目，车辆物理是 **rustyAC Vanilla**（Assetto Corsa 1:1 移植，333.33 Hz）。

## 物理

- 车由 rustyAC 的 `rustyac-physics` 全权计算，Godot 只负责画面、触控、镜头。没有用 Godot `VehicleBody3D`，也不是自写街机模型。
- Rust 物理通过 GDExtension 节点 `RustyACCar`（`addons/rustyac_physics/`，源码在 `native/rustyac_bridge/`）接进 Godot：
  - `scripts/car_controller.gd` 每个 60 Hz 物理帧调用 `advance(delta)`，扩展内部按 3 ms 步长（`DT = 0.003`，333.33 Hz）用累加器补跑 5~6 步；
  - 渲染时 `sample_transform()` 在最近两步之间插值；
  - 自动离合 + 自动变速箱（手机没有离合/档杆），出生流程照搬游戏：落地静置 400 步 → 升档脉冲 10 步进 1 档 → 稳定 60 步；
  - 坐标：AC 左手系（+Z 车头）↔ Godot 右手系（-Z 车头），转换在扩展里做。
- 地面（两种）：
  - **真实 AC 赛道（默认）**：自动找 AC 安装里的 `content/tracks/spa`（Spa-Francorchamps，6946 m），用 rustyAC 自己的 `Track` 载入——物理网格、`surfaces.ini` 表面（沥青/路肩/草地/砂石/墙）、护栏碰撞、计时线全部是游戏原版数据；`load_car` 用 `TrackGround` 当轮胎射线地面并 `set_track` 让碰撞通道去撞赛道网格，发车点取赛道 `START` 车位。画面直接把**同一份物理网格**按表面类型上色后建成 Godot `ArrayMesh`（`build_track_visual`，Spa 共 588,295 三角形 / 21 个表面，约 0.15 s 建完），所见即所开；没有贴图，是纯色低模风格。可用 `RUSTYAC_TRACK` 指向别的 AC 赛道文件夹（或 `car_controller.gd` 的 `track_folder`），`--no-track` 强制用椭圆地面。
  - **椭圆地面（找不到赛道时的后备）**：桥里自己实现的 `OvalGround`（AC 的 `RayTrackCollisionProvider`），平面 y=0，椭圆沥青环（半径 55/35 m、半宽 5 m，与 `scripts/track_builder.gd` 一致）；环外是 AC 原版 `[GRASS]` 表面（抓地 0.6、脏污、颠簸）。
- 车辆数据从你自己电脑上的 Assetto Corsa 安装读取（`content/cars/<model>/data`，`data.acd` 由 rustyAC 原地解密），**本仓库不包含任何 Kunos / Assetto Corsa 资源**。查找顺序：环境变量 `RUSTYAC_CAR_DATA` → `res://car_data/<model>/data`（已 gitignore，可放自己的副本）→ `AC_ROOT` → Steam 库里的 `steamapps/common/assettocorsa`。
- 默认车 `ks_toyota_gt86`，可用 `--car=<model>`（引擎参数或 `--` 后的用户参数）或环境变量 `RUSTYAC_CAR` 换车。实测可加载：`ks_toyota_gt86`、`ks_mazda_mx5_nd`、`bmw_z4`、`bmw_m3_e92`、`abarth500`、`ks_porsche_718_cayman_s`、`ferrari_458`。rustyAC 不支持的（四驱、KERS/ERS、后轮转向、strut/axle 悬挂等）会在加载时返回原因。

## 操作（默认对应神力科莎，可自定义）

默认键位照搬 AC 的 `cfg/controls.ini` 与它的 X360 手柄设备，键盘是数字输入，**手柄摇杆/扳机是线性的**（线性油门、线性刹车、线性转向）：

| 动作 | 键盘（AC 默认） | Xbox 360 | PS4 |
|---|---|---|---|
| 转向 | ← → | 左摇杆 X（可绑十字键） | 左摇杆 X |
| 油门 | ↑ | RT（线性） | R2（线性） |
| 刹车 | ↓ | LT（线性） | L2（线性） |
| 升档 / 降档 | Space / Ctrl | A / X | ✕ / □ |
| 手刹 | —（可绑） | B | ○ |
| 重置车辆 | R | Back | Share |

- 自动离合；变速箱默认自动（与触屏一致），在『键位设置』里关掉后可用升档/降档键手动换档。
- 手柄识别：Godot/SDL 标准布局，Xbox 360 与 PS4 用同一套轴/键号；按 GUID 里的 USB 厂商号（Microsoft 0x045e / Sony 0x054c）或名字识别型号，HUD 顶部显示手柄名和当前按键提示；扳机静止值（-1 或 0）连接后自动校准。热插拔会重新识别。
- **键位设置**（右上角按钮）：8 个动作逐行显示「键盘 | 手柄」，点一行后按新的键盘键或手柄按键；转向/油门/刹车行也可以拨摇杆或按扳机来绑定手柄轴（线性）；Esc 取消；可切自动/手动变速箱、恢复 AC 默认。保存在 `user://controls.cfg`。
- 触屏按钮仍然可用：左下 ◀ ▶、右下油门、右中刹车（转向在扩展里做速率平滑，松手回正更快）。

HUD：左上速度、物理状态（每帧步数 / 累计步数 / 赛道 / 档位 / 转速），顶部操作提示，右上键位设置。

## 在电脑上运行

1. 装好 Godot 4.8（Steam 版即可）和正版 Assetto Corsa（本机为 `D:/steam/steamapps/common/assettocorsa`，含 `ks_toyota_gt86` 与 `content/tracks/spa`）。
2. 用 Godot 打开本目录（`project.godot`），按 F5；或命令行：
   ```
   godot --path . -- --car=ks_toyota_gt86          # 默认载入 Spa
   godot --path . -- --no-track                     # 不载赛道，用椭圆地面
   godot --path . -- --track=D:/.../content/tracks/monza
   ```
3. 找不到车/赛道时设置 `AC_ROOT` 指向 AC 安装目录，或 `RUSTYAC_CAR_DATA` 指向某个 `data` 文件夹、`RUSTYAC_TRACK` 指向某个赛道文件夹。
4. 首次载入 Spa 约 6 秒（rustyAC 读 441 MB 的 `spa.kn5` 物理网格），之后每步物理约 29 µs（椭圆平面约 13 µs，赛道射线更多），60 fps 下每帧仍 < 0.2 ms。

## 资源来源（车和赛道从哪来）

- rustyAC 仓库**不带任何车或赛道**（Kunos 的内容不进它的仓库；它的浏览器版预览包也是用 `tools/web_pack` 从你自己的 AC 安装里拷出来的）。所以这里的车和赛道全部直接读你自己的 Assetto Corsa 安装：车 `content/cars/<model>/data(.acd)`，赛道 `content/tracks/<name>`（默认 `spa`，另有 monza、ks_nordschleife、ks_brands_hatch 等已安装赛道可换）。
- 本仓库不包含任何 Kunos / Assetto Corsa 资源，APK 里也不含；手机端首次运行用『选择 data.acd』导入车辆数据（见安卓一节）。手机端目前没有赛道文件，会回退到椭圆地面。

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
# → 手柄线性转向 → 同条件草地起步（54 km/h，验证 [GRASS] 表面真的被轮胎读到）→ 每步耗时
godot --headless --path . -s tests/test_rustyac.gd -- --car=ks_toyota_gt86

# 端到端（椭圆地面）：加载真实主场景，纯追踪转向沿椭圆跑 10 秒（全程不出界）
godot --headless --fixed-fps 60 --path . -s tests/test_scene.gd -- --no-track

# Spa：载入真实赛道物理（约 6 s）→ 停在 START 车位 → 0.7 油门 6 秒（55.7 km/h）
# → 用物理网格建出 588,295 三角形 / 21 个表面 → 打印每步耗时
godot --headless --path . -s tests/test_spa.gd

# 手柄/键位单元测试（无需手柄）：扳机校准、厂商识别、AC 默认键位、假手柄 poll
godot --headless --path . -s tests/test_gamepad.gd
```

## 安卓（GitHub Actions 打包）

本机不需要装 Android SDK/NDK，打包全在 GitHub Actions 里做（`.github/workflows/android.yml`）：

- 触发：push 到 `main`、推送 `v*` tag、或在 Actions 页手动 `workflow_dispatch`。
- 流程：Rust 1.97.0 + `aarch64-linux-android` + NDK r27c 编出 `rustyac_bridge.android.arm64.so` → 下载 Godot 4.8 Linux 编辑器和导出模板 → JDK 17 + debug keystore → `godot --headless --export-debug "Android" build/line-practice-mvp.apk` → 上传 artifact `line-practice-mvp-apk`；推 `v*` tag 时自动挂到 Release。
- 产物：debug 签名的 `line-practice-mvp.apk`（仅 arm64-v8a，包名 `com.linepractice.mvp`）。手机上装之前允许未知来源。

首次在手机上运行（APK 里不含 Kunos 数据）：

1. 把 PC 上 `assettocorsa/content/cars/ks_toyota_gt86/data.acd` 传到手机（数据线 / 微信文件 / 网盘都行）。
2. 打开游戏，HUD 会提示找不到数据，屏幕中间出现『选择 data.acd』按钮。
3. 点按钮 → 系统文件选择器里选那个 `data.acd` → 应用把它复制到 `user://car_data/ks_toyota_gt86/data.acd`（rustyAC 原地解密），立即加载开车。
4. 之后启动直接读这份数据，不用再选。

说明与未验证项：

- 桌面端可以用同一个按钮走一遍这个流程（文件选择器选 `data.acd`），但安卓真机**还没跑过**，CI 只能证明 APK 能编出来。
- 手机 333 Hz 下每帧 5~6 步，桌面单步约 12~16 µs，手机耗时、发热、续航待真机实测。
- 换车：改 `scripts/car_controller.gd` 的 `car_model`（或 `--car=`），并选对应车的 `data.acd`；选的文件统一存成该车型目录下的 `data.acd`。

## 安装（旧版 APK）

从 Releases 下载 `line-practice-mvp.apk`（旧版，自写街机物理，不是 rustyAC）。仅 arm64-v8a，最低 Android 7（API 24）。包名：`com.linepractice.mvp`

## 许可证

- rustyAC 是 GPL-3.0-or-later，且从 AC 反编译移植；本仓库内嵌的 `third_party/rustyAC` 与 `native/rustyac_bridge`（链接了它）同样按 GPL-3.0-or-later 提供。对外分发需要整项目按 GPL 提供源码，Kunos 的态度未知；自用/研究没问题。详见 `LICENSE-NOTES.md`。
