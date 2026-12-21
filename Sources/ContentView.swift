import SwiftUI
import AppKit

private struct SidebarShortcut: Identifiable {
    let title: String
    let icon: String
    let path: String
    var id: String { path }
}

struct ContentView: View {
    @ObservedObject var model: TransferViewModel
    @State private var pathField = ""
    @State private var showLogs = false
    @State private var showHelp = false
    @State private var showWebShare = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                Divider()
                mainContent
                Divider()
                footer
            }
            if model.isBusy {
                busyOverlay
            }
        }
        .frame(minWidth: 1080, minHeight: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            pathField = model.currentPath
            if CommandLine.arguments.contains("--show-web-share") {
                showWebShare = true
            }
            await model.startAutoRefresh()
        }
        .onChange(of: model.currentPath) { _, newValue in
            pathField = newValue
        }
        .sheet(isPresented: $showHelp) {
            HelpView()
        }
        .sheet(isPresented: $showWebShare) {
            WebShareView()
        }
        .sheet(isPresented: $showLogs) {
            RecordsView(records: model.records)
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { model.alertText != nil },
                set: { isPresented in
                    if !isPresented { model.alertText = nil }
                }
            )
        ) {
            Button("好", role: .cancel) { model.alertText = nil }
        } message: {
            Text(model.alertText ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("安卓快传")
                    .font(.system(size: 20, weight: .bold))
                Text("安卓设备 ↔ Mac · iPhone 网页快传")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let device = model.selectedDevice {
                deviceMenu(device)
            }

            Button {
                showWebShare = true
            } label: {
                Label("iPhone 互传", systemImage: "iphone")
            }
            .help("用 Safari 网页与 iPhone 互传图片、压缩包、CSV 等文件")

            Button {
                Task { await model.refreshDevices(force: true) }
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
            }
            .disabled(model.isRefreshingDevices || model.isBusy)

            Button {
                showHelp = true
            } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16))
            }
            .buttonStyle(.borderless)
            .help("连接帮助")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func deviceMenu(_ device: AndroidDevice) -> some View {
        if model.devices.count > 1 {
            Menu {
                ForEach(model.devices) { candidate in
                    Button("\(candidate.displayName) · \(candidate.stateText)") {
                        Task { await model.selectDevice(candidate.serial) }
                    }
                }
            } label: {
                deviceChip(device)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        } else {
            deviceChip(device)
        }
    }

    private func deviceChip(_ device: AndroidDevice) -> some View {
        let color: Color = device.isReady ? .green : (device.state == "unauthorized" ? .orange : .red)
        let subtitle: String
        if device.isReady {
            subtitle = model.androidVersion.isEmpty
                ? "已连接"
                : "已连接 · Android \(model.androidVersion)"
        } else {
            subtitle = device.stateText
        }
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Main content

    @ViewBuilder
    private var mainContent: some View {
        if let device = model.selectedDevice, device.isReady {
            browser
        } else {
            ConnectionHelpView(model: model, openHelp: { showHelp = true })
        }
    }

    private var browser: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                pathBar
                actionBar
                Divider()
                columnHeader
                Divider()
                listingArea
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shortcuts: [SidebarShortcut] {
        let root = AppPaths.storageRoot
        return [
            SidebarShortcut(title: "内部存储", icon: "internaldrive", path: root),
            SidebarShortcut(title: "下载", icon: "arrow.down.circle", path: root + "/Download"),
            SidebarShortcut(title: "相册", icon: "photo.on.rectangle", path: root + "/DCIM"),
            SidebarShortcut(title: "图片", icon: "photo", path: root + "/Pictures"),
            SidebarShortcut(title: "文档", icon: "doc.text", path: root + "/Documents"),
            SidebarShortcut(title: "音乐", icon: "music.note", path: root + "/Music"),
            SidebarShortcut(title: "电影", icon: "film", path: root + "/Movies")
        ]
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("常用位置")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .padding(.bottom, 3)

            ForEach(shortcuts) { shortcut in
                let isCurrent = model.currentPath == shortcut.path
                Button {
                    Task { await model.loadDirectory(shortcut.path) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: shortcut.icon)
                            .frame(width: 18)
                            .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                        Text(shortcut.title)
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isCurrent ? Color.accentColor.opacity(0.13) : Color.clear)
                )
                .disabled(model.isBusy)
            }

            Spacer(minLength: 12)
            Divider()

            if let device = model.selectedDevice {
                VStack(alignment: .leading, spacing: 5) {
                    infoRow("型号", device.displayName)
                    if !model.androidVersion.isEmpty {
                        infoRow("系统", "Android \(model.androidVersion)")
                    }
                    if !model.freeSpaceText.isEmpty {
                        infoRow("可用空间", model.freeSpaceText)
                    }
                }
                .padding(.top, 4)
            }

            Text("通过 USB 调试通道传输，不依赖 MTP。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .padding(12)
        .frame(width: 196)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var pathBar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.goUp() }
            } label: {
                Image(systemName: "chevron.up")
            }
            .help("上一级")
            .disabled(!model.canGoUp || model.isBusy)

            Image(systemName: "iphone")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            TextField("手机上的文件夹路径", text: $pathField)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .onSubmit { goFromField() }
                .disabled(model.isBusy)

            Button("前往") { goFromField() }
                .disabled(pathField.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)

            Button {
                Task { await model.loadDirectory(model.currentPath, clearSelection: false) }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(model.isLoading || model.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 5)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Text(model.isLoading ? "正在读取…" : "共 \(model.items.count) 个项目")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if !model.selectedPaths.isEmpty {
                Text("· 已选 \(model.selectedPaths.count) 项")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            Toggle("隐藏文件", isOn: $model.showHidden)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .help("显示以 . 开头的隐藏文件")

            Button {
                chooseImport()
            } label: {
                Label("从 Mac 导入…", systemImage: "square.and.arrow.down")
            }
            .disabled(model.isBusy || model.isLoading)

            Button {
                chooseExport()
            } label: {
                Label("导出所选到 Mac…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.selectedPaths.isEmpty || model.isBusy || model.isLoading)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var columnHeader: some View {
        HStack(spacing: 8) {
            Toggle(
                "",
                isOn: Binding(
                    get: { model.allVisibleSelected },
                    set: { _ in model.toggleAllVisible() }
                )
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help("全选 / 取消全选")
            .disabled(model.visibleItems.isEmpty || model.isBusy)

            Text("名称").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Text("大小")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
            Text("修改时间")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 132, alignment: .leading)
            Color.clear.frame(width: 10, height: 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var listingArea: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)

            if model.isLoading && model.items.isEmpty {
                ProgressView("正在读取…")
            } else if model.visibleItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text(model.items.isEmpty ? "此文件夹为空" : "隐藏文件已折叠")
                        .foregroundStyle(.secondary)
                    if !model.items.isEmpty {
                        Text("打开「隐藏文件」即可查看。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.visibleItems) { item in
                            RemoteItemRow(model: model, item: item)
                            Divider().padding(.leading, 46)
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let busyTitle = model.busyTitle {
                ProgressView().controlSize(.small)
                Text(busyTitle).font(.system(size: 12)).lineLimit(1)
                if let value = model.progress {
                    ProgressView(value: value).frame(width: 120)
                }
            } else {
                Text(model.statusMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let folder = model.lastExportFolder {
                Button {
                    NSWorkspace.shared.open(folder)
                } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .disabled(model.isBusy)
            }

            Button("传输记录 \(model.records.count)") { showLogs = true }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .disabled(model.records.isEmpty)

            Text("USB / ADB")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.22).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text(model.busyTitle ?? "正在处理…")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let value = model.progress {
                    ProgressView(value: value).frame(width: 280)
                    Text("\(Int((value * 100).rounded()))%")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Button("取消") { model.cancelTransfer() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(26)
            .frame(width: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 24, x: 0, y: 8)
        }
    }

    // MARK: - Actions

    private func goFromField() {
        let target = pathField
        Task { await model.loadDirectory(target) }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.title = "选择要导入到手机的文件或文件夹"
        panel.message = "它们会被导入到手机当前文件夹：\(model.currentPath)"
        panel.prompt = "导入"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let urls = panel.urls
            Task { await model.importFromMac(urls) }
        }
    }

    private func chooseExport() {
        let targets = model.selectedItems
        guard !targets.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.title = "选择导出到的 Mac 文件夹"
        panel.message = "将把 \(targets.count) 个所选项目导出到："
        panel.prompt = "导出到这里"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let directory = panel.url else { return }

        let conflicts = targets.filter {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.name).path)
        }
        if !conflicts.isEmpty {
            let alert = NSAlert()
            alert.messageText = "目标位置已有同名项目"
            alert.informativeText = "以下 \(conflicts.count) 个项目会被覆盖：\n" +
                conflicts.prefix(5).map { $0.name }.joined(separator: "、") +
                (conflicts.count > 5 ? " 等" : "")
            alert.alertStyle = .warning
            alert.addButton(withTitle: "覆盖并继续")
            alert.addButton(withTitle: "取消")
            if alert.runModal() != .alertFirstButtonReturn { return }
        }

        Task { await model.exportSelected(to: directory) }
    }
}

// MARK: - File row

private struct RemoteItemRow: View {
    @ObservedObject var model: TransferViewModel
    let item: RemoteItem

    var body: some View {
        HStack(spacing: 8) {
            Toggle(
                "",
                isOn: Binding(
                    get: { model.selectedPaths.contains(item.path) },
                    set: { _ in model.toggleSelection(item) }
                )
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(model.isBusy)

            Image(systemName: iconName)
                .font(.system(size: 14))
                .foregroundStyle(iconColor)
                .frame(width: 18)

            Text(item.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.name)

            if item.isSymlink {
                Image(systemName: "link")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(item.sizeText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)

            Text(item.dateText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 132, alignment: .leading)

            if item.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 10)
            } else {
                Color.clear.frame(width: 10, height: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            model.selectedPaths.contains(item.path)
                ? Color.accentColor.opacity(0.12)
                : Color.clear
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if item.isDirectory {
                Task { await model.open(item) }
            }
        }
    }

    private var iconName: String {
        if item.isDirectory { return "folder.fill" }
        let ext = (item.name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "webp", "bmp", "tiff":
            return "photo"
        case "mp4", "mov", "mkv", "avi", "webm":
            return "film"
        case "mp3", "wav", "flac", "m4a", "aac", "ogg":
            return "music.note"
        case "zip", "rar", "7z", "tar", "gz":
            return "archivebox"
        case "apk":
            return "shippingbox"
        case "txt", "md", "json", "xml", "csv", "pdf":
            return "doc.text"
        default:
            return "doc"
        }
    }

    private var iconColor: Color {
        if item.isDirectory { return .accentColor }
        return .secondary
    }
}

// MARK: - Connection help

struct ConnectionHelpView: View {
    @ObservedObject var model: TransferViewModel
    let openHelp: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 8)
            Image(systemName: iconName)
                .font(.system(size: 52))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(iconColor)
            Text(title)
                .font(.system(size: 24, weight: .bold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(iconColor.opacity(0.15)))
                            .foregroundStyle(iconColor)
                        Text(step)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 580, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )

            HStack(spacing: 12) {
                Button {
                    Task { await model.refreshDevices(force: true) }
                } label: {
                    HStack(spacing: 6) {
                        if model.isRefreshingDevices {
                            ProgressView().controlSize(.small)
                        }
                        Text("重新检测")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isRefreshingDevices)

                Button("查看连接帮助") { openHelp() }
                    .buttonStyle(.borderless)
            }

            Text("数据仅通过 USB 在本机传输，不会上传到网络。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 30)
        .padding(.vertical, 12)
    }

    private var isNoDevice: Bool { model.devices.isEmpty }

    private var title: String {
        if isNoDevice { return "未检测到安卓设备" }
        if let device = model.selectedDevice {
            switch device.state {
            case "unauthorized": return "这台手机还没有授权"
            case "offline": return "设备已离线"
            default: return "设备当前不可用"
            }
        }
        return "未选择设备"
    }

    private var detail: String {
        if isNoDevice {
            return "用 USB 数据线把手机连到 Mac，然后完成下面几步。连接成功后，这里会自动变成手机的文件列表。"
        }
        if let device = model.selectedDevice {
            switch device.state {
            case "unauthorized":
                return "手机已经连上，但还没有允许这台 Mac 进行 USB 调试。"
            case "offline":
                return "电脑已记住这台设备，但现在联系不上它。请重新插拔 USB 数据线。"
            default:
                return "设备状态：\(device.stateText)。请解锁手机，确认 USB 调试授权后重新检测。"
            }
        }
        return "请点击「重新检测」。"
    }

    private var steps: [String] {
        if isNoDevice {
            return [
                "用支持数据传输的 USB 线连接手机与 Mac，并解锁手机屏幕。",
                "在手机的通知里把 USB 用途设为「文件传输 / 传输文件」。",
                "打开手机「设置 → 开发者选项 → USB 调试」。",
                "手机出现「允许 USB 调试吗？」弹窗时，勾选「始终允许」并点「允许」。",
                "回到这里，点击「重新检测」。"
            ]
        }
        if let device = model.selectedDevice, device.state == "unauthorized" {
            return [
                "解锁手机，查看「允许 USB 调试吗？」弹窗。",
                "勾选「始终允许」，然后点「允许」。",
                "如果没有弹窗，请拔插数据线，或到开发者选项里关闭后重新打开「USB 调试」。",
                "回到这里，点击「重新检测」。"
            ]
        }
        return [
            "重新插拔 USB 数据线，并保持手机解锁。",
            "确认 USB 用途为「文件传输」，USB 调试仍然打开。",
            "点击「重新检测」。"
        ]
    }

    private var iconName: String {
        if isNoDevice { return "iphone" }
        if model.selectedDevice?.state == "unauthorized" { return "lock.fill" }
        return "exclamationmark.triangle.fill"
    }

    private var iconColor: Color {
        if model.selectedDevice?.state == "unauthorized" { return .orange }
        return .accentColor
    }
}

// MARK: - Help and records

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("安卓快传 · 使用帮助")
                    .font(.title3.bold())
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    helpSection(
                        "连接步骤",
                        [
                            "用支持数据传输的 USB 线连接手机与 Mac，并解锁手机。",
                            "在手机通知里选择「文件传输 / 传输文件」。",
                            "在「设置 → 开发者选项」中打开「USB 调试」。",
                            "在手机弹窗中勾选「始终允许」并点「允许」。",
                            "回到「安卓快传」窗口，设备会自动出现；也可以点「重新检测」。"
                        ]
                    )
                    helpSection(
                        "为什么比 MTP 工具更稳？",
                        [
                            "macOS 的「预览」「图像捕捉」等程序会抢占手机的 MTP 会话，导致 MTP 工具发现不了设备或报错。",
                            "安卓快传使用 Android 官方调试通道（ADB）读写文件，不经过 MTP，因此不会和「预览」争用设备。",
                            "应用已经自带 adb，不需要另外安装 Android File Transfer 或手机端 App。"
                        ]
                    )
                    helpSection(
                        "文件怎么传？",
                        [
                            "导入：进入手机上的目标文件夹，点「从 Mac 导入…」，选择文件或整个文件夹（可多选）。",
                            "导出：勾选手机文件或文件夹，点「导出所选到 Mac…」，再选择 Mac 上的保存位置。",
                            "双击文件夹进入；「上一级」返回；地址栏可以直接输入手机路径，例如 /storage/emulated/0/Pictures。"
                        ]
                    )
                    helpSection(
                        "常见问题",
                        [
                            "未检测到设备：确认数据线能传数据（不是仅充电线）、手机已解锁并选择「文件传输」，并已开启 USB 调试。",
                            "未授权 / 没有弹窗：拔插数据线，或在开发者选项中关闭后重新打开「USB 调试」。",
                            "传输中文件名含中文或空格没有问题；如果空间不足，请先在手机上清理空间。",
                            "此工具不会联网，也不会上传或收集任何文件。"
                        ]
                    )
                }
                .padding(20)
            }
        }
        .frame(width: 620, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func helpSection(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 8) {
                    Text("•").foregroundStyle(.secondary)
                    Text(line)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct RecordsView: View {
    let records: [TransferRecord]
    @Environment(\.dismiss) private var dismiss

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("传输记录")
                    .font(.title3.bold())
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider()

            if records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 30))
                        .foregroundStyle(.tertiary)
                    Text("还没有传输记录").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(records) { record in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: record.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(record.isError ? .red : .green)
                                Text(RecordsView.timeFormatter.string(from: record.time))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 72, alignment: .leading)
                                Text(record.message)
                                    .font(.system(size: 12))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            Divider().padding(.leading, 46)
                        }
                    }
                }
            }
        }
        .frame(width: 600, height: 420)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
