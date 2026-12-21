#!/bin/bash
# Build a self-contained, ad-hoc signed macOS app bundle.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP_NAME="安卓快传"
VERSION="1.0.0"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/$APP_NAME.app"
ZIP_NAME="$APP_NAME-$VERSION-macOS-arm64.zip"
ADB_SRC="${ADB_SRC:-}"

if [ -z "$ADB_SRC" ] && command -v adb >/dev/null 2>&1; then
  ADB_SRC="$(command -v adb)"
  if [ -L "$ADB_SRC" ]; then
    ADB_SRC="$(readlink "$ADB_SRC")"
  fi
fi
if [ -z "$ADB_SRC" ] && [ -x /opt/homebrew/bin/adb ]; then
  ADB_SRC="$(readlink /opt/homebrew/bin/adb 2>/dev/null || true)"
fi
if [ -z "$ADB_SRC" ] || [ ! -x "$ADB_SRC" ]; then
  echo "找不到 adb。请先安装 Android Platform Tools（brew install --cask android-platform-tools）。" >&2
  exit 1
fi

echo "==> 编译 Swift 源码"
mkdir -p "$BUILD_DIR"
swiftc -O -swift-version 5 -parse-as-library \
  -target arm64-apple-macos14.0 \
  -framework SwiftUI -framework AppKit -framework CoreImage \
  Sources/*.swift \
  -o "$BUILD_DIR/AndroidQuickTransfer"

echo "==> 生成 App Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/AndroidQuickTransfer" "$APP/Contents/MacOS/AndroidQuickTransfer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$ADB_SRC" "$APP/Contents/Resources/adb"
chmod +x "$APP/Contents/Resources/adb" "$APP/Contents/MacOS/AndroidQuickTransfer"
xattr -d com.apple.quarantine "$APP/Contents/Resources/adb" 2>/dev/null || true

ADB_DIR="$(dirname "$ADB_SRC")"
if [ -f "$ADB_DIR/NOTICE.txt" ]; then
  cp "$ADB_DIR/NOTICE.txt" "$APP/Contents/Resources/ADB-NOTICE.txt"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> ad-hoc 签名"
codesign --force --deep --sign - "$APP" >/dev/null

echo "==> 打包 zip"
python3 - "$DIST_DIR/$APP_NAME.app" "$DIST_DIR/$ZIP_NAME" <<'PY'
import os
import sys
import zipfile

app_dir, zip_path = sys.argv[1], sys.argv[2]
if os.path.exists(zip_path):
    os.remove(zip_path)
with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
    for dirpath, dirnames, filenames in os.walk(app_dir):
        dirnames[:] = [d for d in dirnames if not d.startswith("._")]
        for filename in filenames:
            if filename.startswith("._"):
                continue
            full_path = os.path.join(dirpath, filename)
            arcname = os.path.join(os.path.basename(app_dir), os.path.relpath(full_path, app_dir))
            info = zipfile.ZipInfo.from_file(full_path, arcname)
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(full_path, "rb") as source, archive.open(info, "w") as target:
                target.write(source.read())
PY
(cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > SHA256SUMS.txt)

echo "完成：$APP"
