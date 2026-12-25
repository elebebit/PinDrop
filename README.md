<p align="center">
  <img src="assets/app-icon.png" width="112" height="112" alt="PinDrop App Icon" />
</p>

<h1 align="center">PinDrop</h1>

<p align="center">
  轻量、原生的 iPhone 模拟定位工具，基于 SwiftUI 与 Apple MapKit 构建，同时提供 <strong>iOS 独立端</strong> 与 <strong>macOS 本地端</strong>。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2017.4%2B%20%7C%20macOS-007AFF?style=flat-square&logo=apple" alt="Platform" />
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20MapKit-FF3B30?style=flat-square&logo=swift" alt="SwiftUI + MapKit" />
  <img src="https://img.shields.io/badge/License-AGPL--3.0-34C759?style=flat-square" alt="License" />
</p>

<p align="center">
  <img src="assets/preview.png" alt="PinDrop 产品示意图" width="100%" />
</p>

---

## 功能特性

- **原生 Apple 地图交互**：支持拖动、缩放、轻点地图直接选点，配合毛玻璃浮动卡片，简洁顺手。
- **地点与地址搜索**：内置 Apple 地图搜索（`MKLocalSearch`），支持关键词、完整地址快速定位。
- **一键模拟 / 恢复定位**：确认坐标后一键应用到真机，随时一键清除并恢复实际定位。
- **双端形态，按需使用**：
  - **iOS 独立端（`iOS/`）**：通过本机回环 VPN 与真机开发者通道，无需连接电脑即可在 iPhone 上独立切换定位。
  - **macOS 本地端（`main.swift`）**：通过 Xcode `devicectl` 给 USB / 已配对的 iPhone 设置或清除模拟位置，支持手动输入十进制经纬度。

---

## 快速开始

### 方式一：iOS 独立端（推荐）

适用于希望在 iPhone 上直接点选地图、脱机切换模拟定位的场景。

1. 打开 [`iOS/PinDrop.xcodeproj`](iOS/PinDrop.xcodeproj)。
2. 在 Signing & Capabilities 中将 `PinDrop` 与 `PinDropTunnel` 的签名团队（`YOUR_TEAM_ID`）替换为你自己的 Apple 开发者团队。
3. 在 iPhone 上开启 **设置 → 隐私与安全性 → 开发者模式**，连接真机运行安装。
4. 首次使用请按指南完成本机配对（或导入远程配对文件）并允许添加本机回环 VPN 配置。

> 详细的真机配对、回环 VPN 机制与常见问题请阅读 [**iOS 端完整说明文档 (`iOS/README.md`)**](iOS/README.md)。

---

### 方式二：macOS 本地端

适用于在 Mac 上通过 Xcode `devicectl` 快速给连接的 iPhone 设置或恢复位置。

#### 环境要求
- 安装完整的 **Xcode**（默认路径 `/Applications/Xcode.app`），打开一次完成首次组件初始化，且支持 `devicectl device simulate location`。
- iPhone 使用数据线连接 Mac、解锁并信任电脑，并开启 **开发者模式**。

#### 构建与运行

```bash
./build.sh
open "build/PinDrop.app"
```

也可以直接双击根目录的 `启动定位工具.command` 自动构建并打开应用。

#### 使用说明
1. 点击 **刷新设备** 列出已配对的真机，若开发者通道未连接可点击 **连接设备** 重试。
2. 在地图上单击选点、搜索地点，或直接输入十进制 WGS-84 经纬度后点击 **定位到坐标**。
3. 确认红色标记位置后点击 **设置模拟定位**；使用完毕点击 **恢复实际定位** 清除模拟状态。

---

## 项目结构

```text
PinDrop/
├── iOS/                        # iOS 独立应用工程（SwiftUI + MapKit + PacketTunnelProvider）
│   ├── Source/                 # 主界面、设备连接、本机配对、回环 VPN 与 AppIcon 资源
│   ├── Tunnel/                 # 本机回环 Network Extension
│   ├── Vendor/                 # idevice FFI 静态库与头文件
│   ├── project.yml             # XcodeGen 工程配置
│   └── README.md               # iOS 端详细配对与构建指南
├── assets/
│   ├── app-icon.png            # macOS 应用图标原图（build.sh 自动生成 .icns）
│   └── preview.png             # 产品示意图
├── main.swift                  # macOS 本地定位工具单文件 SwiftUI 源码
├── build.sh                    # macOS 端图标打包与编译脚本
└── 启动定位工具.command          # macOS 一键构建启动脚本
```

---

## 注意事项

- 地图搜索使用 Apple 地图，搜索结果可能存在偏差或缺失，设置前请确认地址与坐标；手动输入坐标需为 **WGS-84** 坐标系。
- 模拟定位是否生效及持续时间取决于系统版本与具体 App，重启设备或断开回环 VPN 可能恢复实际定位。
- 远程配对文件包含设备凭据，**切勿提交到公开仓库或分享给他人**（已在 `.gitignore` 中排除）。

## 许可与致谢

- iOS 端代码与静态库按 **AGPL-3.0** 许可提供，详见 [`iOS/LICENSE`](iOS/LICENSE)。
- 连接流程参考 [StikDebug](https://github.com/StikDebug/StikDebug)，底层通信库来自 [idevice](https://github.com/jkcoxson/idevice)。
