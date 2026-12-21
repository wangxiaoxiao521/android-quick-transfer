# 安卓快传 · AndroidQuickTransfer

[English](README.en.md) | 简体中文

[![GitHub stars](https://img.shields.io/github/stars/wangxiaoxiao521/android-quick-transfer?style=social)](https://github.com/wangxiaoxiao521/android-quick-transfer)
[![Build](https://github.com/wangxiaoxiao521/android-quick-transfer/actions/workflows/build.yml/badge.svg)](https://github.com/wangxiaoxiao521/android-quick-transfer/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

> 如果这个工具帮到了你，欢迎点一个 ⭐ **Star**，让更多 Mac 用户看到它。

一个 macOS 原生的文件互传小工具：

- **Android ↔ Mac**：通过 USB（ADB）浏览、导入、导出文件
- **iPhone ↔ Mac**：用 iPhone 的 Safari 打开一个临时网页，互传图片、压缩包、CSV 等任意文件
- 安卓 ↔ iPhone 可以经 Mac 中转

它不依赖 MTP，所以不会被「预览 / 图像捕捉」抢占手机接口；不需要 Android File Transfer，也不需要在手机上安装任何 App。

## 和其他工具对比

| | Android File Transfer | OpenMTP | 安卓快传 |
|---|---|---|---|
| Android ↔ Mac | MTP | MTP（Kalam 等） | **ADB（USB 调试）** |
| iPhone ↔ Mac | 不支持 | 不支持 | **Safari 网页快传（同一 Wi‑Fi）** |
| 受「预览 / 图像捕捉」抢占 MTP 接口影响 | 会 | 会（常见 `LIBUSB_ERROR_NOT_FOUND`） | **不会**（不走 MTP） |
| 需要在手机上安装 App | 否 | 否 | 否 |
| 开源 | 否 | 是 | 是（MIT） |

OpenMTP 是一个功能很完整的开源 MTP 工具。它在 macOS 上「识别不到手机」时，常常不是数据线的问题，而是「预览 / 图像捕捉」占着 MTP 接口——详见 [排查记录](docs/openmtp-mtp-conflict.md)。安卓快传的 Android 通道直接用 ADB 绕开这个冲突；代价是需要开启 USB 调试。

![安卓快传主界面](docs/screenshot.png)

![iPhone 网页互传](docs/webshare-screenshot.png)

## 功能

### Android（USB / ADB）

- 自动检测 Android 设备，状态变化会在 4 秒内刷新
- 浏览手机内部存储：常用目录快捷入口、上一级、地址栏直达、隐藏文件开关
- **从 Mac 导入…**：多选文件/文件夹（文件夹递归导入），支持中文、空格、括号等文件名
- **导出所选到 Mac…**：多选文件/文件夹，选择 Mac 保存位置；同名文件先确认覆盖
- 传输进度条、取消、最近 200 条记录、导出后「在 Finder 中显示」
- 未检测到设备 / 未授权 / 离线时的中文指引

### iPhone（Safari 网页快传）

- 不需要在 iPhone 上安装 App，也不需要数据线；同一 Wi‑Fi 即可
- iPhone → Mac：可多选照片或「文件」里的任意文件（zip、CSV、图片…）上传
- Mac → iPhone：添加文件后，在网页里点文件名下载到「文件」App
- 每次打开生成带随机口令的临时链接；窗口关闭即失效
- 上传默认保存到 `~/Downloads/安卓快传/来自 iPhone`，可在窗口里改；重名自动加序号

## 系统要求

- macOS 14 或更高版本；Apple Silicon（仓库中的构建为 arm64）
- Android：能传数据的 USB 线，手机开启「USB 调试」并授权此 Mac
- iPhone：Safari，iPhone 与 Mac 连接同一个 Wi‑Fi / 热点
- 构建需要 Xcode Command Line Tools 和 Android Platform Tools 的 `adb`（见「构建」）

## 下载并运行

- 从本仓库的 **Releases** 下载最新压缩包，或直接下载
  [`dist/安卓快传-1.0.0-macOS-arm64.zip`](dist/安卓快传-1.0.0-macOS-arm64.zip)
- 解压后把 `安卓快传.app` 拖到「应用程序」，双击启动
- 校验文件在 [`dist/SHA256SUMS.txt`](dist/SHA256SUMS.txt)

这个 App 使用 ad-hoc 签名、没有 Apple 公证。如果 macOS 提示无法验证开发者，可在 App 上**右键 → 打开**一次。

## 使用

### Android

1. 用 USB 数据线连接手机并解锁；手机上通知里选「文件传输 / 传输文件」。
2. 在「设置 → 开发者选项」打开「USB 调试」。
3. 手机弹出「允许 USB 调试吗？」时勾选「始终允许」并点「允许」。
4. 回到 App，设备出现后即可浏览。进入目标文件夹，点「从 Mac 导入…」，或勾选文件后点「导出所选到 Mac…」。

### iPhone

1. 在 App 右上角点「iPhone 互传」。
2. 确保 iPhone 和 Mac 在同一个 Wi‑Fi（热点也可以）。用 iPhone 相机扫窗口里的二维码，或在 Safari 输入窗口里的链接。
3. **iPhone → Mac**：网页里点「选择文件 / 照片」，选好后点「开始上传」。
4. **Mac → iPhone**：Mac 窗口里点「添加文件…」，然后在 iPhone 网页里点文件名下载。

Safari 会把下载的文件存到「文件」App 的「下载项」。图片打开后可在 Safari 分享菜单里点「存储到照片」。

> iPhone 的网页互传只在「iPhone 互传」窗口打开期间有效，关闭窗口后链接立即失效。
> 如果 Mac 弹出「允许本地网络访问 / 允许传入连接」之类的提示，请选择允许。

## 构建

需要 Xcode Command Line Tools（`swiftc`、`codesign`）以及 Android Platform Tools 的 `adb`。

```bash
./build.sh
```

脚本会：

1. 编译 `Sources/*.swift` 为 arm64、macOS 14+ 的 SwiftUI App
2. 组装 `dist/安卓快传.app`（并拷贝 App 内自带的 adb）
3. 做 ad-hoc 签名并打包 `dist/安卓快传-1.0.0-macOS-arm64.zip`

产物：`dist/安卓快传.app` 与 `dist/安卓快传-1.0.0-macOS-arm64.zip`。

## 自测

### Android ADB 端到端

`tools/SelfTest.swift` 使用和 App 相同的 `ADBService` / `TransferViewModel`：在手机 `Download` 下建立临时目录，导入一个中文名文件和一个嵌套目录，再导出回 Mac 比对内容，最后清理。

```bash
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  -framework SwiftUI -framework AppKit \
  Sources/Models.swift Sources/ADBService.swift Sources/TransferViewModel.swift \
  tools/SelfTest.swift -o /tmp/aqt_selftest
/tmp/aqt_selftest
```

### iPhone 网页快传服务

`tools/WebShareSelfTest.swift` 在 127.0.0.1 上验证页面加载、文件列表、下载字节一致性，以及 2 MB 二进制上传（中文名、重名自动改名）：

```bash
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/WebShareServer.swift tools/WebShareSelfTest.swift -o /tmp/aqt_web_selftest
/tmp/aqt_web_selftest
# 末尾应输出：WEBSHARE SELFTEST PASS
```

## 项目结构

```
Sources/
  AndroidQuickTransferApp.swift   SwiftUI 入口
  ContentView.swift               主界面与各个子视图
  TransferViewModel.swift         Android 状态、导入/导出流程
  ADBService.swift                adb 调用、设备与目录解析
  WebShareServer.swift            iPhone 网页快传的本地 HTTP 服务
  WebShareView.swift              iPhone 互传窗口、二维码与文件列表
  Models.swift                    数据模型与路径工具

Resources/                        Info.plist、图标
tools/                            自测脚本、图标生成脚本
docs/                             截图与排查记录
build.sh                          编译、组装 App、签名、打包
```

## 隐私

- 不访问互联网，不收集遥测；所有数据只在本机处理。
- iPhone 网页快传是短暂的本地 HTTP 服务，只监听局域网，地址含随机口令，关闭窗口即停止。
- ADB 授权关系由手机系统管理；App 不保存任何凭据。

## 已知限制

- 需要开启 USB 调试（Android）或使用 Safari（iPhone 网页）；不能像 Android 一样浏览 iPhone 的整个文件系统。
- iPhone 图片进相册需在 Safari 分享菜单中手动选「存储到照片」；zip/CSV 等在「文件」App 的「下载项」。
- iPhone 网页快传需要同一 Wi‑Fi，且 Mac 窗口保持打开。
- 仅支持 Apple Silicon 构建；Intel Mac 请自行修改 `-target` 后重新编译。
- 不支持重命名、删除、安卓无线连接；不支持把 iPhone 的照片库当文件系统直接读写。
- Android `Android/data` 等受系统保护的目录可能访问失败，取决于 Android 版本/厂商策略。
- Android 导入时目标位置已有同名文件会直接覆盖（Mac → iPhone 网页上传会自动改名、不覆盖）。
- 极端文件名（如包含换行符）未覆盖；中文、空格、括号等已实际验证。
- 目前没有 Apple 公证，首次运行可能需要右键 → 打开。

## 常见问题

- **Android 一直显示未检测到设备？** 确认数据线支持数据传输、手机已解锁并选「文件传输」、已开启 USB 调试并授权此 Mac；换一根线/换一个 USB 口也可以试。
- **提示未授权？** 解锁手机，在「允许 USB 调试吗？」弹窗里点允许；没有弹窗时，在开发者选项里关闭再打开 USB 调试。
- **iPhone 打不开网页？** 确认手机和 Mac 在同一个 Wi‑Fi，在 Mac 上选窗口里的另一个地址（如果有），并确认系统没有阻止本地网络访问。
- **为什么不用 MTP？** 见 [`docs/openmtp-mtp-conflict.md`](docs/openmtp-mtp-conflict.md) 的排查记录：macOS 的「预览 / 图像捕捉」会占用 MTP 接口，导致 MTP 工具发现不了设备。

## 许可

[MIT](LICENSE)
