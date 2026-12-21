# 贡献指南

欢迎 issue、bug 报告和 pull request。

## 开发环境

- macOS 14+（Apple Silicon）
- Xcode Command Line Tools（`swiftc`、`codesign`、`iconutil`）
- Android Platform Tools（`adb`），`brew install --cask android-platform-tools`

## 构建与测试

```bash
./build.sh
```

自测脚本见 `tools/` 和 README 的「自测」一节。提交 PR 前请至少运行与改动相关的自测：

- 修改 Android/ADB 相关：`tools/SelfTest.swift`（需要连接一台开启 USB 调试的 Android 手机）
- 修改 iPhone 网页快传：`tools/WebShareSelfTest.swift`（不需要手机）
- 修改图标：`python3 tools/make_icon.py` 后再运行 `iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns`

## 代码约定

- UI 文案保持简体中文。
- 不引入第三方 Swift 依赖；项目只用系统框架（SwiftUI、AppKit、CoreImage、Foundation、Darwin）。
- 不要提交 `.DS_Store`、`build/`、`dist/*.app/` 或任何个人设备授权信息。
- 处理文件路径时一律用 API，不要拼接 shell 命令字符串；远程命令要经过 `shellQuote`。
- 注意：`adb` 和 `.zip` 发布产物在 `dist/` 中有意保留。

## 报告问题

请附上 macOS 版本、Android/iOS 版本、你执行的操作和界面提示。不要贴出设备序列号、ADB 授权密钥或本地用户名。
