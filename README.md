# Line Practice MVP

极低模赛道 + 赛车的走线练习。Godot 4.8 项目，车辆物理是 **rustyAC Vanilla**（Assetto Corsa 1:1 移植，333.33 Hz）。

## 物理

- 车由 rustyAC 的 `rustyac-physics` 全权计算，Godot 只负责画面、触控、镜头。没有用 Godot `VehicleBody3D`，也不是自写街机模型。
- Rust 物理通过 GDExtension 节点 `RustyACCar`（`addons/rustyac_physics/`，源码在 `native/rustyac_bridge/`）接进 Godot：
  - `scripts/car_controller.gd` 每个 60 Hz 物理帧调用 `advance(delta)`，扩展内部按 3 ms 步长（`DT = 0.003`，333.33 Hz）用累加器补跑 5~6 步；
  - 渲染时 `sample_transform()` 在最近两步之间插值；
  - 自动离合 + 自动变速箱（手机没有离合/档杆），出生流程照搬游戏：落地静置 400 步 → 升档脉冲 10 步进 1 档 → 稳定 60 步；
  - 坐标：**AC 的 +X 是车头朝向时的左侧**（用 AC 自己的 kn5 验证：`WHEEL_LF` 在 +X，前轮在 +Z），Godot 是 +X 右、-Z 前，所以 X 和 Z 一起翻（绕 Y 转 180°，纯旋转不镜像）：`(x,y,z) → (-x,y,-z)`；早期只翻 Z 导致整张 Spa 和车左右镜像、贴图文字反了，已修正。AC 的 `steer` +1 = 车右，和本扩展 API 同号，直接透传。
- 地面（两种）：
  - **真实 AC 赛道（默认）**：自动找 AC 安装里的 `content/tracks/spa`（Spa-Francorchamps，6946 m），用 rustyAC 自己的 `Track` 载入——**路面物理就是游戏原版数据**：物理网格（3.kn5 的 455 个网格、588,295 三角形）、`surfaces.ini` 表面（沥青 ASPH-SPA_*、路肩 KERB、草地 GRASS、砂石 SAND、墙 WALL…每个网格带自己的 `SurfaceDef`）、护栏碰撞、计时线；`load_car` 用 `TrackGround` 当轮胎射线地面并 `set_track` 让碰撞通道去撞赛道网格，发车点取赛道 `START` 车位。可用 `RUSTYAC_TRACK` / `--track=` 换别的 AC 赛道，`--no-track` 强制用椭圆地面。
  - **赛道画面（桌面）**：读赛道 `models.ini` 里的 kn5 视觉模型连贴图导入：1,511,075 三角形、93 个材质、68 张贴图（DDS 的 DXT1/DXT3/DXT5 直接以压缩格式交给 GPU，未压缩 BGRA 转 RGBA，PNG/JPG 也支持），约 0.7 s 建完。处理：① `ksGrass` 草叶公告板（约 97 万三角形，贴图只是遮罩）跳过；② 与物理网格同套的 `3.kn5`（barriers，455 节点、1 个图集材质，AC 用专用着色器画）跳过；③ `ksMultilayer` 材质（`top-ext`、`road-ext-tile`、`CURB_B`）在 CPU 上按 txMask 的 R/G/B/A 通道把 txDetailR/G/B/A 混合到底图（自带 DXT1/3/5 解码）；④ CSP 的远景地形盖板 `top-ext`（半径 9 km 的大平面，直接画会是一滩深绿盖住整条路）跳过。不透明表面双面渲染，透明/镂空表面按 kn5 的 alpha 标志处理。手机端没有赛道视觉 kn5（441 MB 太大），用按表面类型上色的物理网格（588,295 三角形 / 21 个表面，无光照材质：灰沥青、红路肩、绿草地、浅灰墙/看台，未匹配表面 37 个用中性灰）。
  - **赛车画面（桌面）**：读车辆文件夹里的主 kn5（如 `porsche_911_gt3_r.kn5`，297,581 三角形、56 材质、20 贴图，约 0.06 s），车漆/玻璃材质更亮（roughness 0.42、specular 0.5、metallic 0.15），不透明材质背面剔除（驾驶舱里能看到内饰）；读不到时退回方块车。场景开启方向光阴影、程序天空和 4x MSAA。
  - **椭圆地面（找不到赛道时的后备）**：桥里自己实现的 `OvalGround`（AC 的 `RayTrackCollisionProvider`），平面 y=0，椭圆沥青环（半径 55/35 m、半宽 5 m，与 `scripts/track_builder.gd` 一致）；环外是 AC 原版 `[GRASS]` 表面（抓地 0.6、脏污、颠簸）。
- 车辆数据从你自己电脑上的 Assetto Corsa 安装读取（`content/cars/<model>/data`，`data.acd` 由 rustyAC 原地解密），**本仓库不包含任何 Kunos / Assetto Corsa 资源**。查找顺序：环境变量 `RUSTYAC_CAR_DATA` → `res://car_data/<model>/data`（已 gitignore，可放自己的副本）→ `AC_ROOT` → Steam 库里的 `steamapps/common/assettocorsa`。
- 默认车 `ks_porsche_911_gt3_r_2016`（Porsche 911 GT3 R 2016，500 hp，后驱，序列式变速箱；自动档下 6 秒 0→134 km/h）。可用 `--car=<model>`（引擎参数或 `--` 后的用户参数）或环境变量 `RUSTYAC_CAR` 换车。实测可加载：`ks_toyota_gt86`、`ks_mazda_mx5_nd`、`bmw_z4`、`bmw_m3_e92`、`abarth500`、`ks_porsche_718_cayman_s`、`ferrari_458`。rustyAC 不支持的（四驱、KERS/ERS、后轮转向、strut/axle 悬挂等）会在加载时返回原因。

## 主界面与难度

- 启动进入主界面（`scenes/menu.tscn`）：难度、车辆（本机 AC 安装里可用的车，默认 Porsche 911 GT3 R 2016）、赛道（Spa 真实赛道 / 椭圆练习场）、开始练习、键位与转向设置、退出；底部显示手柄和 AC 安装状态。游戏里按 Esc 或右上「主菜单」返回。
- 难度预设（对应 AC 的难度档）：
  - **娱乐玩家**（默认）：自动档 + 手柄转向辅助 + ABS/TC 强制开 + 稳定控制 100%；
  - **中级车手**：自动档 + 手柄辅助 + 车辆原厂 ABS/TC + 稳定控制 50%；
  - **职业难度**：手动档（A/X 或 Space/Ctrl 换档）、无辅助、ABS/TC/稳定控制全关。
  辅助通过 rustyAC 的 `AidsBase::apply_driving_assists`（AC `assists.ini` 的同一逻辑）下发。
- **重置车辆（R / Back）现在会修车**：重置时清零车身/悬挂损伤、重置发动机，并复用 `force_position` 对变速箱、刹车、轮胎（含平斑）的重置，撞坏后按重置就是一台完好车。
- **驾驶 HUD**（`scripts/driving_hud.gd`，AC 风格底部条 + 踏板示图）：燃油条与升数、转速条（带红线区）、大号档位、速度、单圈计时（当前 / 上圈 / 最佳，来自赛道计时线 `transponder`）、ABS/TC 灯；右侧小框是油门（蓝）/ 刹车（红）/ 手刹（灰）竖向踏板条和顶部绿色指示灯。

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
| 切换视角（追尾 / 第一人称） | C | Y | △ |

- 自动离合；变速箱默认自动（与触屏一致），在『键位设置』里关掉后可用升档/降档键手动换档。
- **转向和震动反馈设置**（『键位设置』面板下半部分，对应 AC 的手柄设置页，默认即 AC 默认值）：转向灵敏度 31%（决定辅助随速度收转向的系数 k=0.031）、转向速度 25%（转向跟随摇杆的速率）、转向 Gamma 140%、转向过滤 35%（低通平滑）、转向死区 12%、振动效果 80%（轮胎滑移超过峰值抓地或压草时手柄震动）。
- **油门/刹车/转向都是线性的**：手柄 RT/R2、LT/L2 是模拟扳机，原始值校准后 0..1 直接进 AC 的 `gas`/`brake`（不加 AC 键盘的斜坡，也不加刹车 gamma）；左摇杆 X 线性映射到转向（死区 0.05，gamma 1.0，可在 `user://controls.cfg` 的 `pad_axes` 段改 `steer_deadzone`/`steer_gamma`）。键盘按键是数字量 0/1。
- **手柄转向辅助**（仿 Advanced Gamepad Assist，默认开，『键位设置』里可关）：扩展里每 3 ms 步用车辆自身状态算——① 随速度收转向 `1/(1+0.030·v)`（静止满舵 1.0，78 km/h 约 0.60，250 km/h 约 0.28）；② 防推头：前轮滑移角超过约 8° 或 `nd_slip>1`（超出峰值抓地）时把转向指令最多收回 55%；③ 甩尾自动反打：后轮滑移角大于前轮时按横摆角速度加反向转向（最多 0.75），松开摇杆也能救车。只对手柄模拟轴生效，触屏/键盘不受影响。
- 手柄识别：Godot/SDL 标准布局，Xbox 360 与 PS4 用同一套轴/键号；按 GUID 里的 USB 厂商号（Microsoft 0x045e / Sony 0x054c）或名字识别型号，HUD 顶部显示手柄名和当前按键提示；扳机静止值（-1 或 0）连接后自动校准。热插拔会重新识别。
- **键位设置**（右上角按钮）：8 个动作逐行显示「键盘 | 手柄」，点一行后按新的键盘键或手柄按键；转向/油门/刹车行也可以拨摇杆或按扳机来绑定手柄轴（线性）；Esc 取消；可切自动/手动变速箱、恢复 AC 默认。保存在 `user://controls.cfg`。
- 触屏按钮仍然可用：左下 ◀ ▶、右下油门、右中刹车（转向在扩展里做速率平滑，松手回正更快）。

- **视角**：默认追尾（相机在车后上方，位置平滑与帧率无关）；按 C / 手柄 Y / △ 切到第一人称——引擎盖机位（车局部坐标 `(0, 1.00, -0.80)`、FOV 72°，能看到车头/雨刮/方向盘和前方路面）。车与相机在同一帧先用同一个插值位姿再算相机，修掉了之前相机比车晚一帧导致的抖动。

- **引擎声**：AC 的 FMOD 音源不在仓库里，用 `scripts/engine_audio.gd` 程序合成：点火频率 = rpm/60 × 气缸数/2（水平对置 6 缸），基频+谐波+少量噪声，随油门开度和转速变亮变响，rpm/负载做平滑避免拉链噪声。

HUD：左上速度、物理状态（每帧步数 / 累计步数 / 赛道 / 档位 / 转速），顶部操作提示（含手柄型号、档位模式、辅助开关），右上键位设置。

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
- 手机端开箱即玩：`car_data/<model>/data.acd` 打包进了 APK（8 辆车：Porsche 911 GT3 R 2016、GT86、MX-5 ND、BMW Z4、M3 E92、Ferrari 458、718 Cayman S、Abarth 500，共约 1.4 MB，只有车辆数据）；另外打包了 Porsche 911 GT3 R 的真实车模 `porsche_911_gt3_r.kn5`（42 MB，297,581 三角形、56 材质、20 贴图，首次启动复制到 `user://car_data/<model>/`），手机上看到的是真车而不是方块。首次启动时自动把 `res://car_data/<model>/data.acd` 复制到 `user://car_data/<model>/data.acd`（res:// 在 PCK 里，rustyAC 读真实文件），直接开车，不用选文件、不用装 AC。手机端也能跑 Spa：`track_data/spa_pack.zip`（37 MB：物理网格 `3.kn5`、从 `spa.kn5` 抽出的 500 个 `AC_*` 辅助节点（发车格/维修区/计时门，46 KB）、`data/`、`ai/` 两条线）打进 APK，CI 导出前解压成 `track_data/spa/` 的独立文件，首次进游戏复制到 `user://track_data/spa/`（约 77 MB，带进度条），`load_track` 直接读它——真 Spa 物理、真实发车位与计时线；手机端画面用按表面上色的物理网格（588,295 三角形 / 21 个表面，无贴图），桌面有 AC 安装时仍优先用完整 AC Spa（含 441 MB 视觉 kn5 和贴图）。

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

# 端到端（椭圆地面）：加载真实主场景（含加载页/异步加载），纯追踪转向沿椭圆跑 10 秒
godot --headless --fixed-fps 60 --path . -s tests/test_scene.gd -- --no-track

# Spa：载入真实赛道物理（桌面 AC 安装 6 s；预建网格的赛道包 0.16 s）→ 停在 START 车位
# → 0.7 油门 6 秒（55.7 km/h）→ 用物理网格建出 588,295 三角形 / 21 个表面
godot --headless --path . -s tests/test_spa.gd -- --track=<赛道文件夹>

# 手柄/键位单元测试（无需手柄）
godot --headless --path . -s tests/test_gamepad.gd

# 给赛道包重建 AI 线查找网格（桌面工具，输出写回 <track>/ai/fast_lane.ai）
cargo run --release --example prebuild_ai_grid -- <track folder>
```

## 赛道视觉：AC 原版赛道精简包（桌面和手机同一份）

`track_data/spa_visual/` 是从本机 AC 的 Spa 视觉 kn5（6 个文件，原 1,511,075 三角形 / 93 材质 / 68 贴图）离线生成的精简包，桌面和手机默认都用它：

- 网格：**赛道附近全部保留原精度**（路面、路肩、护栏、挡板、围栏、树、灌木、草地、砂石、地面线、沟槽），只对远处大件道具（维修区杂物、看台、建筑、金属件等）用 `meshopt::simplify`（Permissive）简化到 20%，观众/车辆/拖拉机等小物件直接不导出：1,511,075 → **691,028 三角形**（46%）；桌面构建约 0.17 s。
- 贴图：57 张统一缩到 ≤256 px 的 PNG（`tex/*.tex`，加载时解码为 ImageTexture），约 4.7 MB；带 mipmap。
- 包体 **42 MB**（网格 37.5 MB + 贴图 4.7 MB）；首次启动复制到 `user://track_data/spa_visual/`（144 个文件，桌面 0.12 s），之后直接读。
- 画面：路面/路肩贴图、草地、护栏挡板、树木、看台、维修区建筑都在；构建脚本 `tools/export_spa_visual.gd`（需要本机 AC 安装）：
  ```
  godot --headless --path . -s tools/export_spa_visual.gd -- --ratio=0.2 --tex=256
  ```
- 加载顺序（`main.gd _setup_track`）：`--kn5-visual`（仅桌面，AC 安装原版 1.5M 三角形全精度）→ 精简包 `track_data/spa_visual` → 按表面上色的物理网格（兜底）。
- 精简包由桥的 `add_pack_mesh`（读 `LPM1` 网格 + PNG）构建；`simplify_mesh` 只在桌面导出时用（meshopt 是 C++，Windows 构建额外带 `libstdc++-6.dll` / `libgcc_s_seh-1.dll` / `libwinpthread-1.dll` 到 `addons/rustyac_physics/bin/`）。

## 视角：rustyAC 原版相机（AC 数据驱动）

`main.gd` 按 rustyAC `DrivingCamera` / `CameraDrivableManager` 移植，参数全部来自车辆自己的 AC 数据（桥的 `get_camera_info` 读 `car.ini` / `dash_cam.ini`，`chase_cam.ini` 用 AC 默认常数）：

| 顺序 | 视角 | 参数 |
|---|---|---|
| 1 | Chase | 后轴中点后 3.0 m、高 1.4 m，俯仰 +2°；g 值滞后（横向 0.4 / 纵向 -0.2，滤波 3.0），看向后轴前 4 m |
| 2 | Chase2 | 后轴后 3.9 m、高 1.9 m，俯仰 -1° |
| 3 | Bonnet | `BONNET_CAMERA_POS` + 俯仰 2.29°，FOV 60 |
| 4 | Bumper | `BUMPER_CAMERA_POS` + 俯仰 2.29°，FOV 60 |
| 5 | Dash | `dash_cam.ini POS`，FOV 54 |
| 6 | Cockpit | `DRIVEREYES` + `ON_BOARD_PITCH_ANGLE`，FOV 54 |

`CAMERA` 按钮 / `C` 键 / 手柄 `Y` 按 AC 的 F1 顺序循环；触屏新增 `RESET` 按钮（回到最后一次在有效赛道表面的位置），**不自动复位**；赛道物理网格之外由 `SafeTrackGround` 在最后有效高度兜一层草地，冲出去也不会掉出地图；车模按 `car.ini` 的 `GRAPHICS_OFFSET / GRAPHICS_PITCH_ROTATION` 摆放；车窗玻璃（ksWindscreen / glass / window）半透明，座舱和 Dash 视角能透过风挡看路。

## 画质与赛道三档（主界面「画质」）

主界面可选赛道视觉档位，存在 `user://quality.cfg`：

| 档位 | 内容 | 体积 | 三角形 |
|---|---|---|---|
| 精简版（默认，内置） | 赛道附近全精度（路面/路肩/护栏/挡板/围栏/树/灌木/草地/砂石/线/沟槽），远处大件道具 meshopt 简化 20%，观众/车辆等不导出；路面/路肩/草地贴图 1024，其余 512 | 63 MB | 691,028 |
| 性能版（内置） | 完整导入（93 个材质组全部保留，不简化不删除），贴图降到 256（路面等 512） | 87 MB | 1,511,075 |
| 完整版（需自行导入） | 完整导入 + 原版贴图不缩放（约 250 MB）；把 `tools/export_spa_visual.gd --mode=full` 的输出放到 `Android/data/com.linepractice.mvp/files/track_data/spa_visual_full/`（或 `res://track_data/spa_visual_full/`）后主界面可选 | ~250 MB | 1,511,075 |

导出命令：`godot --headless --path . -s tools/export_spa_visual.gd -- --mode=lite|perf|full`（lite 输出 `spa_visual`，perf 输出 `spa_visual_perf`，full 输出 `spa_visual_full`）。

材质修复（v0.8.1）：`ksMultilayer*` 着色器（`ksMultilayer`、`ksMultilayer_fresnel_nm` 等）都走遮罩混合——之前只认 `ksMultilayer`，Spa 的 `asph` 路面（`ksMultilayer_fresnel_nm`）只画了黑色底图所以路面一滩黑；车窗玻璃透明度改为 92%（alpha 0.08）；车模 `collider.kn5` 随车辆数据一起内置（3 KB），桥直接从车目录加载，护栏/挡板碰撞恢复（车会撞停，不再穿墙；碰撞盒本身只和路面碰撞，墙体碰撞靠这个车体网格）。

画面设置（v0.8.0）：`shaders/sky.gdshader` 程序天空（渐变 + 云 + 太阳）、ACES 色调映射、暖色阳光 + PSSM 2 级阴影、距离雾（空气透视）、轻微 glow 与饱和度/对比度调整；赛道与车模材质开启各向异性过滤 + mipmap，路面贴图提升到 1024。

## 手机操作层（移植自 rustyAC 的 iOS 版）

`scripts/ios_controls.gd` 按 [native-Asseto-Corsa-ipa](https://github.com/veipkoderkrutoi/native-Asseto-Corsa-ipa)（rustyAC 物理的 iOS 移植版）的 `ios/GameViewController.m`、`core/ac_pal_bridge.c`、`ios/ACSettings.m` 逐项移植，手机 / 触屏上自动启用（桌面加 `--touch-ui` 可预览）：

- **转向**：左下圆形方向盘（`ACWheelControl`）——相对拖动，`value = 起始值 + dx / span`，`span = max(60, 宽度×0.62/灵敏度)`，死区 0.02，松手自动回正；三辐转子随转向值转动（`value × 2.6 rad`）。
- **油门 / 刹车**：右下两根大竖踏板（`ACPedalControl`）——按在踏板内任意位置即按高度比例给油/刹车（0..1 模拟量），从下往上填充，绿色 GAS、红色 BRAKE，可同时按住（多点触控）。
- **按钮**：踏板上方 `GEAR -` / `GEAR +`（手动档升降档）、方向盘右侧 `HANDBRAKE`（按住手刹）和 `AUTO`/`MANUAL`（自动/手动变速箱切换）、右上 `CAMERA`（追尾/第一人称）、`MENU`（回主菜单）。
- **HUD**：顶部居中面板（大号速度、`xxxx rpm`、红色档位）＋下方计时面板（当前圈、BEST、LAST、LAPS），和 iOS 版一样的字号比例与配色。
- **输入曲线**：照搬 `ac_map_touch`——转向死区 0.02、expo 0.25；油门/刹车死区 0.02、expo 0.10；触屏转向直通物理层（不经过键盘斜坡和手柄辅助），桥里新增 `set_controls_direct`。
- **布局**：按 iOS 的 390 pt 参考高度等比缩放并避开屏幕安全区（刘海/挖孔）；触屏时旧的 ◀▶/油门/刹车按钮和 AC 底部 HUD 隐藏，桌面仍保留。
- 设置默认值同 iOS `ACSettings`（灵敏度 1.0、死区 0.02、按钮缩放 1.0、HUD 开），存在 `user://touch_ui.cfg`。
- HUD 放在左上角（顶部居中会挡路），计时面板紧贴其下；「设置」按钮挪到顶部中间。`CAMERA` 按 AC F1 顺序切换 6 个视角。
- 手柄一按按键/摇杆，触屏的方向盘/踏板/按钮自动隐藏（HUD 保留），手指再点屏幕就恢复显示。
- 触屏支持多点（同时按住油门并拖方向盘）；项目关闭了 `emulate_mouse_from_touch`，触摸只走 `ScreenTouch/Drag`。
- `RESET` 按钮和掉出地图的自动重置都回到「最后一次在有效赛道表面（沥青/路肩）的位姿」，不是起点；车往下掉（竖直速度 < -3 m/s 且低于上次安全位置 1.5 m）或离起点 2.2 km 外立即触发。
- 手机端触摸事件会和模拟鼠标事件同时到达，鼠标事件在收到触摸后 1 秒内被忽略，避免按钮被触发两次（之前 CAMERA 会连切两次看起来像没反应）。

## 声音（真实 AC 采样）

`scripts/engine_audio.gd` 用的是保时捷 911 GT3 R 在 AC 原版音效库里的真实采样：AC 的 `sfx/ks_porsche_911_gt3_r_2016.bank` 是 FMOD Studio bank，里面的 62 个采样以 PCM16 存在 FSB5 容器里；用 `python-fsb5` 解出 PCM，再用 ffmpeg 转成 32 kHz 立体声 OGG（共约 0.6 MB）放进 `sounds/engine/`：

- 油门开：`idle`、`onlow`、`onmid`、`onhigh`、`onveryhigh`
- 松油/拖档：`offlow`、`offmid`、`offhigh`
- 轮胎打滑：`skid`（`slip > 1.05` 或压草时淡入）

播放：每层一个循环 `AudioStreamPlayer`，按 rpm 在相邻层之间线性交叉淡入淡出，音高按 `rpm / 该层 rpm` 调整；油门决定 on/off 两组权重；rpm、油门、滑移都做平滑，不爆音。真实 AC 音效在 Android 上没法直接用（FMOD 运行库不在 APK 里），这是从原版 bank 里直接抽出来的采样，再由 Godot 混音。


## 安卓（GitHub Actions 打包，统一签名）

本机不需要装 Android SDK/NDK，打包在 GitHub Actions 里做（`.github/workflows/android.yml`）：

- 触发：push 到 `main`、推送 `v*` tag、或在 Actions 页手动 `workflow_dispatch`。
- 流程：解包 `track_data/spa_pack.zip` 到 `track_data/spa/`（APK 里放未压缩的单文件，见下）→ Rust 1.97.0 + `aarch64-linux-android` + NDK r27c 编出 `librustyac_bridge.android.arm64.so` → Godot 4.8 Linux + 导出模板 → JDK 17 → 用仓库里固定的 `keystore/linepractice.keystore` 签名 → `godot --headless --export-debug "Android" build/line-practice-mvp.apk` → 校验 APK 内容（`project.binary`、脚本、`.so`、车辆数据、Spa 文件）和签名指纹 → 上传 artifact `line-practice-mvp-apk`；推 `v*` tag 时自动挂到 Release。
- **统一签名**：所有构建都用 `keystore/linepractice.keystore`（别名 `linepractice`，口令 `linepractice`，个人自用；SHA-256 `35:6D:FB:F0:78:BC:B6:CA:B9:5A:57:34:95:71:EB:1A:C8:76:29:69:CF:F6:1F:89:99:9A:13:F1:5E:3E:99:0A`）。CI 会校验签名指纹，指纹不对直接失败。以后新版本可以直接覆盖安装，不用先卸载。
  - v0.5.0 及以前是 CI 每次随机生成的 debug 密钥签的，**装 v0.6.0 前需要卸载一次旧版**；之后就不用再卸了。
- 产物：debug 构建的 `line-practice-mvp.apk`（仅 arm64-v8a，包名 `com.linepractice.mvp`）。手机上装之前允许未知来源。

### 手机端加载流程（先解压，带进度条）

点「开始练习」后先显示加载页：进度条先按字节显示「解压赛道 xx%」（首次进 Spa 把 `assets/track_data/spa/` 复制到 `user://track_data/spa/`，约 78 MB，只做一次），之后「载入赛道物理…」「生成赛道画面…」「生成车辆画面…」。

- 之前手机上要等约 5 分钟，原因是 AC 的 `ai/fast_lane.ai` 是 version 7 但没有存查找网格，rustyAC 每次加载都要现算（`InterpolatingSpline::build_grid`：10 m 网格逐格扫描全部 4470 个点，桌面 5.8 s，手机慢几十倍）。现在 `native/rustyac_bridge/examples/prebuild_ai_grid.rs` 在桌面把网格算好写回 `fast_lane.ai`（411 KB → 2.77 MB）打进赛道包：桌面 `load_track` 6.0 s → **0.16 s**，手机端只剩解析文件。
- 赛道包在 APK 里改成未打包的独立文件（`track_data/spa/3.kn5` 等，CI 导出前解压），GDScript 顺序整文件复制；不再在 Android 上从 APK assets 里用 `ZIPReader` 随机读 36 MB zip（那会反复解压整包）。源码目录里仍保留 `track_data/spa_pack.zip`，编辑器/桌面找不到 AC 安装时走 zip 路径。
- 画面网格构建改用 Rust `Vec` 一次性转成 `PackedVector3Array`（不再逐顶点跨引擎调用），Spa 588,295 三角形约 0.1 s（桌面）。

### 内置日志（文本文件）

`scripts/log.gd`（autoload `Log`）用 Godot 的 `Logger` 把 `print`、`push_warning`、`push_error`、脚本错误以及 Rust 扩展的 `godot_print!` 全部写进文本文件：

- `user://logs/lp_YYYYMMDD_HHMMSS.log`（保留最近 8 次运行），开头写版本、系统、机型、CPU、屏幕、渲染器、显卡、目录。
- 安卓上同时镜像到 `/storage/emulated/0/Android/data/com.linepractice.mvp/files/logs/`（应用自己的外部目录，不需要权限，USB / 文件管理器 / adb 可取）。
- 主界面「日志」按钮：显示日志路径和最后 400 行，可「复制日志到剪贴板」直接发出来。
- 日志里记录每个加载阶段耗时（解压/复制、`load_track` 及 rustyAC 的加载报告、车辆、赛道画面、车辆画面）和总耗时。

首次在手机上运行：装好 APK 直接打开 → 主界面选难度 / 车辆 / 赛道 → 开始练习，无需任何额外文件（内置 8 辆车的 `data.acd` + Spa 赛道包）。

说明与未验证项：

- 安卓真机**还没跑过**，CI 只能证明 APK 能编出来；如果还有问题，主界面「日志」复制发我。
- 手机 333 Hz 下每帧 5~6 步，桌面单步约 12~16 µs，手机耗时、发热、续航待真机实测。
- 换车：改 `scripts/car_controller.gd` 的 `car_model`（或 `--car=`），并选对应车的 `data.acd`；选的文件统一存成该车型目录下的 `data.acd`。

## 安装（旧版 APK）

从 Releases 下载 `line-practice-mvp.apk`（旧版，自写街机物理，不是 rustyAC）。仅 arm64-v8a，最低 Android 7（API 24）。包名：`com.linepractice.mvp`

## 许可证

- rustyAC 是 GPL-3.0-or-later，且从 AC 反编译移植；本仓库内嵌的 `third_party/rustyAC` 与 `native/rustyac_bridge`（链接了它）同样按 GPL-3.0-or-later 提供。对外分发需要整项目按 GPL 提供源码，Kunos 的态度未知；自用/研究没问题。详见 `LICENSE-NOTES.md`。
