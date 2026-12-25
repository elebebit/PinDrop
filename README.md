<p align="center">
  <img src="assets/app-icon.png" width="112" height="112" alt="PinDrop App Icon" />
</p>

<h1 align="center">PinDrop</h1>

<p align="center">
  轻量、原生的 iPhone 模拟定位应用，基于 SwiftUI 与 Apple MapKit 构建，支持本机回环脱机模拟定位。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2017.4%2B-007AFF?style=flat-square&logo=apple" alt="Platform" />
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20MapKit-FF3B30?style=flat-square&logo=swift" alt="SwiftUI + MapKit" />
  <img src="https://img.shields.io/badge/License-AGPL--3.0-34C759?style=flat-square" alt="License" />
</p>

<p align="center">
  <img src="assets/preview.png" alt="PinDrop 产品示意图" width="100%" />
</p>

---

## 功能特性

- **原生 Apple 地图交互**：支持拖动、缩放、轻点地图直接选点，配合毛玻璃浮动卡片与系统触觉反馈，简洁顺手。
- **实时搜索联想 & 经纬度直达**：接入 `MKLocalSearchCompleter` 边输边联想，也支持直接输入或粘贴十进制经纬度（如 `35.6812, 139.7671`）一键跳转落点。
- **收藏夹与最近使用**：支持将常用地点星标收藏、自定义重命名，并自动记录最近使用位置，一键快速切换。
- **本机脱机运行**：通过本机回环 VPN（`PacketTunnelProvider`）与真机开发者通道直接通信，无需电脑常驻后台。
- **一键模拟 / 恢复定位**：确认坐标后一键应用到本机，随时一键清除并自动断开回环 VPN 恢复实际定位。

---

## 快速开始

### 1. 编译与安装
1. 使用 Xcode 打开 [`iOS/PinDrop.xcodeproj`](iOS/PinDrop.xcodeproj)。
2. 在 Signing & Capabilities 中将 `PinDrop` 与 `PinDropTunnel` 的签名团队（`YOUR_TEAM_ID`）替换为你自己的 Apple 开发者团队。
3. 在 iPhone 上开启 **设置 → 隐私与安全性 → 开发者模式**，连接真机运行安装。

### 2. 首次配对与使用
- **本机配对（iOS 27+）**：在 App 右上角设置中选择「在这台 iPhone 上配对」，保持 Wi-Fi 开启并允许本地网络访问，随后前往系统设置 → 开发者模式确认与 `PinDrop` 配对。
- **导入配对文件**：也可在电脑端使用 [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases) 生成远程配对文件后隔空投送到手机导入。
- **设置 / 恢复定位**：在地图上轻点或搜索目标地点，点击 **设置模拟定位**（首次使用请允许添加本机回环 VPN 配置）；使用完毕点击 **恢复实际定位** 即可清除并自动断开 VPN。

> 更详细的真机配对步骤、回环 VPN 机制与故障排查请查看 [**详细说明文档 (`iOS/README.md`)**](iOS/README.md)。

---

## 项目结构

```text
PinDrop/
├── iOS/                        # PinDrop iOS 主工程（SwiftUI + MapKit + NetworkExtension）
│   ├── Source/                 # 主界面、设备连接、本机配对、回环 VPN 与 AppIcon 资源
│   ├── Tunnel/                 # 本机回环 PacketTunnelProvider 扩展
│   ├── Vendor/                 # idevice FFI 静态库与头文件
│   ├── project.yml             # XcodeGen 工程配置
│   ├── LICENSE                 # AGPL-3.0 许可证
│   └── README.md               # 详细真机配对与构建指南
└── assets/
    ├── app-icon.png            # 展示用圆角图标
    └── preview.png             # 产品示意图
```

---

## 注意事项

- 地图搜索使用 Apple 地图，搜索结果可能存在偏差或缺失，设置前请确认地址与坐标。
- 模拟定位是否生效及持续时间取决于系统版本与具体 App，重启设备或断开回环 VPN 可能恢复实际定位。
- 远程配对文件包含设备凭据，**切勿提交到公开仓库或分享给他人**（已在 `.gitignore` 中排除）。

## 许可与致谢

- 本项目按 **AGPL-3.0** 许可提供，详见 [`iOS/LICENSE`](iOS/LICENSE)。
- 连接流程参考 [StikDebug](https://github.com/StikDebug/StikDebug)，底层通信库来自 [idevice](https://github.com/jkcoxson/idevice)。
