# AndroidQuickTransfer

[简体中文](README.md) | English

[![GitHub stars](https://img.shields.io/github/stars/wangxiaoxiao521/android-quick-transfer?style=social)](https://github.com/wangxiaoxiao521/android-quick-transfer)
[![Build](https://github.com/wangxiaoxiao521/android-quick-transfer/actions/workflows/build.yml/badge.svg)](https://github.com/wangxiaoxiao521/android-quick-transfer/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A native macOS file transfer tool:

- **Android ↔ Mac** via USB (ADB): browse, import and export files and folders
- **iPhone ↔ Mac** via a temporary Safari web page: transfer photos, ZIPs, CSVs — any file
- **Android ↔ iPhone** through the Mac as a relay

It does not use MTP, so macOS Preview / Image Capture cannot steal the phone's interface. No Android File Transfer and no phone-side app required.

> If this tool saves you some time, please consider leaving a ⭐ **Star** — it helps other Mac users find it.

![AndroidQuickTransfer](docs/screenshot.png)

![iPhone web share](docs/webshare-screenshot.png)

## How it compares

| | Android File Transfer | OpenMTP | AndroidQuickTransfer |
|---|---|---|---|
| Android ↔ Mac | MTP | MTP (Kalam etc.) | **ADB over USB debugging** |
| iPhone ↔ Mac | No | No | **Safari web share (same Wi‑Fi)** |
| Affected by Preview / Image Capture holding the MTP interface? | Yes | Yes (common `LIBUSB_ERROR_NOT_FOUND`) | **No — no MTP involved** |
| App required on the phone | No | No | No |
| Open source | No | Yes | Yes (MIT) |

OpenMTP is a capable open-source MTP manager. When it cannot see a phone on macOS, the cable is often not the culprit: Preview / Image Capture is holding the MTP interface. See the [diagnostic write-up](docs/openmtp-mtp-conflict.md) (in Chinese). AndroidQuickTransfer uses ADB for Android to avoid that conflict; the trade-off is that USB debugging must be enabled.

## Features

### Android (USB / ADB)

- Automatic device detection, refreshed every 4 seconds
- Browse internal storage: shortcuts, parent folder, editable path bar, hidden-file toggle
- **Import from Mac…**: multi-select files and folders, recursive folder import; supports Unicode, spaces and parentheses in names
- **Export selected to Mac…**: multi-select; asks before overwriting existing files
- Progress, cancel, last 200 transfer records, “Reveal in Finder”
- Clear Chinese UI guidance for missing device / unauthorized / offline states

### iPhone (Safari web sharing)

- No iPhone app and no cable; works on the same Wi‑Fi
- iPhone → Mac: pick multiple photos or any files from Files (ZIP, CSV, images…)
- Mac → iPhone: add files on the Mac, then tap a filename in the web page to download
- A fresh random-token link is created each time; it dies when the window closes
- Uploads are saved to `~/Downloads/安卓快传/来自 iPhone` by default (configurable); duplicate names get a suffix instead of being overwritten

## Requirements

- macOS 14 or later; Apple Silicon (the release is arm64)
- Android: a data-capable USB cable, **USB debugging** enabled and this Mac authorized
- iPhone: Safari and the same Wi‑Fi / hotspot as the Mac
- Building: Xcode Command Line Tools and `adb` from Android Platform Tools

## Download & run

- Grab the latest ZIP from **Releases**, or download
  [`dist/安卓快传-1.0.0-macOS-arm64.zip`](<dist/安卓快传-1.0.0-macOS-arm64.zip>) directly
- Unzip, move `安卓快传.app` to Applications and open it
- Checksum: [`dist/SHA256SUMS.txt`](dist/SHA256SUMS.txt)

The app is ad-hoc signed and not notarized by Apple. If macOS warns about an unidentified developer, **right-click → Open** once.

## Usage

### Android

1. Connect the phone with a USB cable and unlock it; choose **File transfer** in the phone notification.
2. Enable **USB debugging** in Settings → Developer options.
3. When “Allow USB debugging?” appears, check “Always allow” and tap Allow.
4. Back in the app, browse to the target folder and click **Import from Mac…** or select files and click **Export selected to Mac…**.

### iPhone

1. Click **iPhone 互传** in the top-right corner of the app.
2. Put the iPhone and Mac on the same Wi‑Fi. Scan the QR code with the iPhone camera, or type the URL shown in the window into Safari.
3. **iPhone → Mac**: tap “选择文件 / 照片”, choose files, then “开始上传”.
4. **Mac → iPhone**: click “添加文件…” on the Mac, then tap a filename in the iPhone page.

Safari saves downloads to the **Downloads** folder in the Files app. For images, tap Share → Save to Photos.

> The iPhone page only works while the “iPhone 互传” window is open; closing the window kills the URL.
> If macOS asks whether to allow incoming/local network connections, click Allow.

## Build

Requires Xcode Command Line Tools (`swiftc`, `codesign`) and `adb` from Android Platform Tools.

```bash
./build.sh
```

The script compiles `Sources/*.swift` for arm64/macOS 14+, assembles `dist/安卓快传.app` (with adb bundled), signs it ad-hoc and produces `dist/安卓快传-1.0.0-macOS-arm64.zip`.

## Tests

### Android ADB end-to-end

`tools/SelfTest.swift` uses the same `ADBService` / `TransferViewModel` as the app: it creates a temporary folder under `Download`, imports a Unicode-named file and a nested folder, exports them back to the Mac, compares the contents, then cleans up.

```bash
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  -framework SwiftUI -framework AppKit \
  Sources/Models.swift Sources/ADBService.swift Sources/TransferViewModel.swift \
  tools/SelfTest.swift -o /tmp/aqt_selftest
/tmp/aqt_selftest
```

### iPhone web-share server

`tools/WebShareSelfTest.swift` verifies page loading, file listing, identical download bytes, and a 2 MB binary upload (Unicode name, automatic duplicate rename) on 127.0.0.1:

```bash
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/WebShareServer.swift tools/WebShareSelfTest.swift -o /tmp/aqt_web_selftest
/tmp/aqt_web_selftest
# ends with: WEBSHARE SELFTEST PASS
```

## Project layout

```
Sources/
  AndroidQuickTransferApp.swift   SwiftUI entry point
  ContentView.swift               Main views
  TransferViewModel.swift         Android state and transfer flows
  ADBService.swift                adb process runner and directory parser
  WebShareServer.swift            Local HTTP server for iPhone sharing
  WebShareView.swift              iPhone sharing UI, QR code and file list
  Models.swift                    Models and path helpers

Resources/                        Info.plist and icons
tools/                            Self-tests and icon generator
docs/                             Screenshots and the MTP diagnostic notes
build.sh                          Compile, assemble, sign, package
```

## Privacy

- No internet access, no telemetry; everything is processed locally.
- The iPhone web share is a short-lived local HTTP server on the LAN with a random token; it stops when the window closes.
- ADB authorization is managed by Android; the app stores no credentials.

## Known limitations

- Requires USB debugging (Android) or Safari (iPhone web share); iPhone's entire filesystem cannot be browsed like Android's.
- Photos go to the iPhone photo library only via Safari Share → Save to Photos; ZIP/CSV files land in the Files app's Downloads folder.
- iPhone sharing requires the same Wi‑Fi and the Mac window staying open.
- Apple Silicon build only (change `-target` to build for Intel).
- No rename, delete, or Android wireless mode yet.
- Protected directories such as Android `Android/data` may be inaccessible depending on Android version/vendor policy.
- Importing to Android overwrites same-name files without asking; iPhone web uploads are renamed instead.
- Extreme filenames (e.g. containing newlines) are not handled; Chinese, spaces and parentheses are tested.
- Not notarized by Apple yet; first launch may require right-click → Open.

## FAQ

- **Android device not detected?** Check for a data cable, unlock the phone and choose File transfer, enable USB debugging and authorize this Mac. Try another cable/port if needed.
- **Unauthorized?** Unlock the phone and allow the “Allow USB debugging?” prompt; if there is no prompt, toggle USB debugging off/on.
- **iPhone page will not open?** Make sure both devices share the same Wi‑Fi, try the other address shown in the Mac window (if any), and allow local network access if macOS asks.
- **Why not MTP?** See [`docs/openmtp-mtp-conflict.md`](docs/openmtp-mtp-conflict.md): Preview / Image Capture holds the MTP interface on macOS and MTP tools then lose the device.

## License

[MIT](LICENSE)
