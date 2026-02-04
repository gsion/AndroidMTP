# Android MTP Manager (macOS)

这是一个基于 SwiftUI + libmtp 的 macOS 文件管理应用，支持：

- 浏览 Android MTP 设备与存储
- 上传文件到当前目录
- 下载文件到本地
- 删除文件/文件夹
- 重命名文件/文件夹

## 环境要求（开发机）

1. macOS 13+
2. Xcode 15+（或 Swift 6.1+）
3. 首次准备 vendor 库（已安装 libmtp 后执行）：

```bash
brew install libmtp libusb pkg-config
./scripts/vendor_libmtp.sh
```

## 运行

`swift run AndroidMTPManager`

## 打包（目标机器无需安装 libmtp）

执行：

`./scripts/package_app.sh`

产物：

- `dist/AndroidMTPManager.app`
- Bundle Identifier: `net.gsion.mtp`

这个 `.app` 会把 `libmtp` 和 `libusb` 一起打进 `Contents/Frameworks`，在未安装 libmtp 的 macOS 机器上也可运行。

## 使用说明

1. 用 USB 连接安卓手机。
2. 手机端选择 **文件传输（MTP）**，并保持解锁状态。
3. 应用里点击「刷新」，选择设备和存储。
4. 在右侧文件区进行上传 / 下载 / 重命名 / 删除。

## 项目结构

- `Package.swift`: SwiftPM 配置（链接 Vendor/libmtp）
- `Sources/AndroidMTPManagerApp`: SwiftUI 应用与业务逻辑
- `Sources/MTPBridge`: C 层桥接（封装 libmtp）
- `Vendor/libmtp`: 随项目分发的 libmtp/libusb 及头文件
- `scripts/vendor_libmtp.sh`: 从本机安装复制依赖到 Vendor
- `scripts/package_app.sh`: 打包 `.app` 并修正动态库引用

## 说明

- 当前为 MVP 版本，优先实现核心文件管理流程。
- 若遇到设备识别失败，先检查 USB 线、手机是否解锁、是否已切换到 MTP 模式。
