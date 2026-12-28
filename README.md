# Line Practice MVP

极低模赛道 + 赛车的安卓走线练习。Godot 4.8 项目。

## 物理

这版车用的是自写街机模型（`scripts/car_controller.gd`，`CharacterBody3D`），不是 rustyAC 物理，也不是 Godot `VehicleBody3D`。

rustyAC 的车辆初始化需要神力科莎格式的车辆数据。本仓库不包含任何 Kunos / Assetto Corsa 资源。赛道和车由方块在运行时生成。

## 操作

- 左下 ◀ ▶：转向
- 右下：油门
- 右中：刹车

## 安装

从 Releases 下载 `line-practice-mvp.apk`。仅 arm64-v8a，最低 Android 7（API 24）。安装时需要允许未知来源。这是用调试证书签名的包，仅供自己试用。

包名：`com.linepractice.mvp`
