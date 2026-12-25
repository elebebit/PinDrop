# PinDrop

这是独立 iOS 工程，使用 MapKit 和 idevice 的真机接口。Mac 只用于签名安装、首次生成配对文件和必要时重新准备设备。没有 Mac 后台服务。模拟器仅支持界面和地图。真机能否脱机模拟取决于当前系统、开发者服务和回环网络。

## 首次设置

1. iPhone 开启开发者模式并解锁。首次可在 Xcode 中连接一次以准备开发者磁盘映像。
2. iOS 27 及以上可在「PinDrop」选择“在这台 iPhone 上配对”，允许本地网络访问，保持 Wi-Fi 开启。切换到系统设置 → 隐私与安全性 → 开发者模式，选择 PinDrop 并确认，再返回应用。配对记录保存在本机。若使用文件导入方式，在 Mac 上使用 [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases)，优先用 USB 选本机，选择 Remote pairing → Create → Save to file。不要选 Lockdown。iOS 27 也可在同一网络选择 Pair over Wi-Fi，在手机上确认配对码并保存生成的远程记录。
3. 使用文件导入时，通过隔空投送给自己的 iPhone，存到“我的 iPhone”。打开「PinDrop」右上角齿轮，导入此文件。导入后妥善清理外部副本。文件包含设备凭据，请勿上传或发给他人。
4. 设置模拟定位时自动开启回环 VPN，切换地点时复用定位会话。恢复实际定位成功后自动断开 VPN，恢复指令失败时保持 VPN 连接以便重试。测试连接只关闭测试时新开的 VPN。首次使用需在系统弹窗中允许添加配置。无需安装 Clash Mi。只将 10.7.0.1/32 路由至扩展，可能与其他 VPN 冲突。保持 Wi-Fi 开启并允许本地网络访问。
5. 断开数据线并关闭 Mac 上的 Xcode，点击“测试连接”。选择一个容易辨认的测试位置，点“设置模拟定位”，切到苹果地图确认，再回到本应用点“恢复实际定位”并复核。选点本身不改变定位。模拟期间请保持回环 VPN 开启。不要依赖退出应用自动恢复。
6. 若服务不可用，先确认 VPN 和开发者模式，再检查配对是否失效。重启或升级后如开发者磁盘映像不可用，本版没有自动挂载功能，可能需要再连接 Mac。应用签名也要在到期前续签。不保证第三方应用接受模拟位置。

## 构建和依赖

打开 PinDrop.xcodeproj，将签名团队（`YOUR_TEAM_ID`）替换为你自己的 Apple 开发者团队并选择真机运行 PinDrop。工程已生成，只有修改 project.yml 才需要运行 xcodegen generate。请勿提交配对文件。

本目录按 AGPL-3.0 提供，见 LICENSE。连接流程参考 [StikDebug](https://github.com/StikDebug/StikDebug/tree/a70698fb4d720c8dfcbe98b444e28ebfb8fe2b36)，Vendor 下的 arm64 静态库、头文件和 loopback.yaml 来自该修订的 StikDebug/idevice 与根目录。底层库项目为 [idevice](https://github.com/jkcoxson/idevice)。静态库 SHA-256 为 4db23fe1d342927b9480bb9a8577f219994365621dc28aa0018e23ea1990ecc8。当前为本机开发构建，未做公开分发。
