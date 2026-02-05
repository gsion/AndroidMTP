# AndroidMTPManager (macOS)

一个基于 **SwiftUI + libmtp/libusb** 的 macOS Android MTP 文件管理器。  
Bundle ID: `net.gsion.mtp`

- 最低系统：**macOS 12.0**
- 目标：在不安装系统级 libmtp 的机器上，直接运行打包后的 `.app`

---

## 1. 功能清单

### 设备与连接
- 自动扫描 MTP 设备并显示设备/存储列表。
- 显示设备名称、可用空间、USB 速率信息、理论传输速率。
- 支持设备“弹出”：会主动关闭当前会话并执行 USB reset（用于释放占用/冲突场景）。
- 当 MTP 被其他应用占用（如 `libusb_claim_interface=-3`）时，显示明确冲突提示。

### 文件浏览与管理
- 文件夹进入/返回（面包屑导航）。
- 列表支持按 **名称/类型/日期/大小** 排序。
- 行高四档调节（滑杆）。
- 隐藏文件切换（普通文件 / 所有文件）。
- 新建文件夹、新建文件。
- 重命名（行内编辑）。
- 删除文件/文件夹（确认）。

### 传输能力
- 上传：支持拖拽本地文件/文件夹到窗口。
- 下载：支持工具栏下载、右键下载、拖拽到 Finder 导出。
- 复制/剪切/粘贴（设备内）：
  - 复制走进度页。
  - 移动（剪切粘贴）走快速路径。
- 取消传输：上传/下载支持取消，并清理半成品文件。

### 预览与图标
- 图片预览（右侧预览区）。
- 视频预览（内置播放器）。
- 图片/视频支持缩略图；视频缩略图取第一帧并保持宽高比。
- APK 尝试提取应用图标（受文件大小与内容结构影响）。
- 其他常见后缀使用系统类型图标（按 UTType）。

### 多语言
- 中文/英文切换（右上角国旗按钮）。
- 日期格式随语言切换。

---

## 2. 操作流程（推荐）

1. 用 USB 连接 Android 手机，手机解锁。  
2. 手机 USB 用途选择 **文件传输（MTP）**。  
3. 打开 App，点“刷新”。  
4. 左侧选择设备与存储。  
5. 右侧进行浏览、上传、下载、删除、重命名等操作。

### 常用交互
- 双击文件夹：进入文件夹。
- 双击文件：触发下载。
- 右键菜单：按对象类型显示操作（文件/文件夹/空白区域）。
- 拖入窗口：上传到当前目录。
- 从列表拖出到 Finder：导出下载到本地。

---

## 3. 快捷键

- `⌘ + ↑`：返回上级
- `⌘ + ↓`：打开（文件夹）/下载（文件）
- `↩`：重命名当前选中项
- `⌘ + ⌫`：删除
- `⌘ + C`：复制
- `⌘ + X`：剪切
- `⌘ + V`：粘贴
- `⌘ + N`：新建文件夹
- `↑ / ↓`：列表选中项上下移动

---

## 4. 开发环境要求

- macOS 12+
- Xcode 15+（或兼容的 Swift toolchain）
- Homebrew（用于准备 libmtp/libusb）

安装依赖（Apple Silicon 默认）：

```bash
brew install libmtp libusb pkg-config
```

将依赖复制进项目 Vendor：

```bash
./scripts/vendor_libmtp.sh
```

---

## 5. 本地运行

```bash
swift build
swift run AndroidMTPManager
```

---

## 6. 打包独立 App（内含 libmtp/libusb）

```bash
./scripts/package_app.sh
```

输出：

- `dist/AndroidMTPManager.app`

打包脚本会：
- 构建 release 可执行文件。
- 复制 `libmtp.9.dylib` 和 `libusb-1.0.0.dylib` 到 `Contents/Frameworks`。
- 重写动态库引用与 rpath。
- 生成 `Info.plist`（`LSMinimumSystemVersion=12.0`）。
- 使用本地 `iCon.png` 生成应用图标。
- 对 App 执行 ad-hoc 签名。

> `install_name_tool` 输出“会使签名失效”的 warning 是预期行为，脚本末尾会重新签名。

---

## 7. Universal（arm64 + x86_64）构建

默认 `package_app.sh` 会尝试 universal 构建（`UNIVERSAL_BUILD=1`）。

如果缺少 x86_64 的 `libmtp/libusb`，请先准备 Intel Homebrew 版本库，或手动指定路径：

```bash
X86_LIBMTP=/path/to/libmtp.9.dylib \
X86_LIBUSB=/path/to/libusb-1.0.0.dylib \
./scripts/prepare_universal_libs.sh
```

禁用 universal（只打当前架构）：

```bash
UNIVERSAL_BUILD=0 ./scripts/package_app.sh
```

---

## 8. 常见问题

### Q1: 显示“请连接设备”
- 确认手机已解锁。
- 确认 USB 模式为“文件传输（MTP）”。
- 换 USB 数据线/接口后点“刷新”。

### Q2: 提示 MTP 被占用/权限冲突
- 关闭 Android File Transfer、OpenMTP、图像捕获等可能占用 MTP 的程序。
- 再点“刷新”或使用设备右侧“弹出”后重新连接。

### Q3: 有设备但读不到存储
- 手机上确认“允许访问文件/传输文件”。
- 某些机型切换 USB 模式后需要等待几秒再刷新。

### Q4: APK 图标或视频缩略图加载慢
- 缩略图走后台懒加载；大文件会自动降级为默认图标，避免卡顿。

---

## 9. 项目结构

- `Package.swift`：SwiftPM 配置
- `Sources/AndroidMTPManagerApp`：SwiftUI UI + ViewModel
- `Sources/MTPBridge`：C 桥接层（libmtp/libusb 封装）
- `Vendor/libmtp`：随项目分发的头文件与动态库
- `scripts/vendor_libmtp.sh`：从本机安装复制依赖到 Vendor
- `scripts/prepare_universal_libs.sh`：生成 universal dylib
- `scripts/package_app.sh`：打包 `.app`
