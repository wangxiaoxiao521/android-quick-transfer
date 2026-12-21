# 附：OpenMTP 为什么会识别不到手机

这是本项目起点的排查记录（macOS 27.3，OpenMTP 3.3.0，Kalam 模式，Android 16 三星手机）。它解释了为什么「安卓快传」没有走 MTP。

## 现象

- 手机在 USB 总线上可见，MTP 接口存在，USB 配置是 `mtp,adb`，`adb devices -l` 也显示设备在线。
- OpenMTP 的错误日志反复出现：

```text
opening after reset: LIBUSB_ERROR_NO_DEVICE
OpenSession after reset: LIBUSB_ERROR_NOT_FOUND
```

- 同一时间的 macOS 内核日志：

```text
OpenMTP Helper (Renderer): AppleUSBHostUserClient::openGated: failed to open MTP@0:
provider is already opened for exclusive access by pid 14246, ptpcamerad
```

- `ptpcamerad`（macOS 图像捕捉守护进程）的日志显示请求来自「预览」：

```text
requestStart | Process: com.apple.Preview
```

## 原因

「预览」通过 macOS 的 ImageCapture 框架请求了手机的 MTP 接口。`ptpcamerad` 以独占方式打开 `MTP@0`，OpenMTP 每次重置 USB 去抢接口，都会让设备重新枚举，然后接口又被 `ptpcamerad` 拿回去，形成循环，最后看到 `LIBUSB_ERROR_NOT_FOUND`。

另外，USB 调试打开时 `adb` 也会独占 USB 设备，对 MTP 工具来说是另一个竞争因素。

## 如果还要用 MTP 工具

1. 完全退出「预览」「图像捕捉」「照片」、Android File Transfer、Samsung Smart Switch 等可能读手机的程序。
2. 只传文件时，可以暂时关闭 USB 调试（或不用 MTP 工具时执行 `adb kill-server`）。
3. 拔插数据线让手机重置 MTP 会话，再打开 OpenMTP。

`安卓快传` 因此改用 Android 官方的 ADB 通道（USB 调试）完成安卓文件读写，iPhone 则通过 Safari 网页快传，都不经过 MTP。
