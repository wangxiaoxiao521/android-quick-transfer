import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

struct WebShareLink: Identifiable {
    let url: URL
    let interfaceName: String
    var id: String { url.absoluteString }
}

@MainActor
final class WebShareModel: ObservableObject {
    @Published var isRunning = false
    @Published var links: [WebShareLink] = []
    @Published var qrImage: NSImage?
    @Published var incomingFolder: URL
    @Published var outgoingFiles: [URL] = []
    @Published var uploads: [WebShareUpload] = []
    @Published var errorMessage: String?
    @Published var infoMessage = ""

    private let server = WebShareServer()

    var incomingFolderDisplayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = incomingFolder.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    init() {
        let downloads = FileManager.default.urls(
            for: .downloadsDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
        incomingFolder = downloads.appendingPathComponent(
            "安卓快传/来自 iPhone",
            isDirectory: true
        )
        server.onUpload = { [weak self] upload in
            DispatchQueue.main.async {
                self?.recordUpload(upload)
            }
        }
    }

    func startServer() {
        guard !isRunning else { return }
        errorMessage = nil

        do {
            let port = try server.start(
                incomingDirectory: incomingFolder,
                outgoingFiles: outgoingFiles
            )
            let interfaces = localIPv4Interfaces()
            guard !interfaces.isEmpty else {
                server.stop()
                errorMessage = WebShareServerError.missingAddress.localizedDescription
                isRunning = false
                return
            }

            links = interfaces.compactMap { interface in
                guard let url = URL(
                    string: "http://\(interface.address):\(port)/s/\(server.token)/"
                ) else { return nil }
                return WebShareLink(url: url, interfaceName: interface.name)
            }
            if links.isEmpty {
                server.stop()
                errorMessage = WebShareServerError.missingAddress.localizedDescription
                isRunning = false
                return
            }
            qrImage = WebShareModel.makeQRCode(links[0].url.absoluteString)
            isRunning = true
        } catch {
            errorMessage = error.localizedDescription
            isRunning = false
        }
    }

    func stopServer() {
        server.stop()
        isRunning = false
        links = []
        qrImage = nil
    }

    func restartServer() {
        stopServer()
        startServer()
    }

    func chooseIncomingFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 iPhone 上传文件的保存位置"
        panel.message = "从 iPhone 网页上传的文件会保存到这个文件夹"
        panel.prompt = "使用此文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = incomingFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        incomingFolder = url
        if isRunning { restartServer() }
    }

    func chooseOutgoingFiles() {
        let panel = NSOpenPanel()
        panel.title = "选择要发送到 iPhone 的文件"
        panel.message = "添加后，在 iPhone 网页里点击文件名即可下载"
        panel.prompt = "添加"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }

        let existing = Set(outgoingFiles.map { $0.standardizedFileURL.path })
        let additions = panel.urls.filter { !existing.contains($0.standardizedFileURL.path) }
        outgoingFiles.append(contentsOf: additions)
        server.setOutgoingFiles(outgoingFiles)
        infoMessage = additions.isEmpty
            ? "没有添加新文件"
            : "已添加 \(additions.count) 个文件；iPhone 网页会自动刷新列表。"
    }

    func removeOutgoing(at index: Int) {
        guard outgoingFiles.indices.contains(index) else { return }
        outgoingFiles.remove(at: index)
        server.setOutgoingFiles(outgoingFiles)
    }

    func clearOutgoing() {
        outgoingFiles = []
        server.setOutgoingFiles(outgoingFiles)
    }

    func revealIncomingFolder() {
        try? FileManager.default.createDirectory(
            at: incomingFolder,
            withIntermediateDirectories: true
        )
        NSWorkspace.shared.open(incomingFolder)
    }

    private func recordUpload(_ upload: WebShareUpload) {
        uploads.insert(upload, at: 0)
        if uploads.count > 50 {
            uploads.removeLast(uploads.count - 50)
        }
        infoMessage = "已收到 iPhone 上传：\(upload.fileName)"
    }

    private static func makeQRCode(_ string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}

struct WebShareView: View {
    @StateObject private var model = WebShareModel()
    @Environment(\.dismiss) private var dismiss
    @State private var copiedLink = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = model.errorMessage {
                        errorBanner(error)
                    }
                    if model.isRunning {
                        connectionPanel
                    } else {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("正在启动网页快传…").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 50)
                    }

                    Divider()
                    transferColumns
                }
                .padding(20)
            }
        }
        .frame(width: 880, height: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.startServer() }
        .onDisappear { model.stopServer() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("iPhone 互传")
                    .font(.system(size: 20, weight: .bold))
                Text("用 Safari 网页快传 · 图片、zip、CSV 等任意文件 · 不需要安装 App")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.system(size: 13))
                Text("请确认 Mac 已连接 Wi‑Fi 或以太网，然后重试。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("重试") { model.startServer() }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    private var connectionPanel: some View {
        HStack(alignment: .top, spacing: 20) {
            qrBox
            VStack(alignment: .leading, spacing: 9) {
                Text("在 iPhone 的 Safari 中打开")
                    .font(.system(size: 17, weight: .semibold))
                if let main = model.links.first {
                    Text(main.url.absoluteString)
                        .font(.system(size: 14, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                    HStack(spacing: 10) {
                        Button(copiedLink ? "已复制" : "复制链接") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(main.url.absoluteString, forType: .string)
                            copiedLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedLink = false
                            }
                        }
                        Text("或者用 iPhone 相机扫左侧二维码")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if model.links.count > 1 {
                    Text("其他可用地址（上面的地址打不开时换这个）：")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    ForEach(Array(model.links.dropFirst())) { link in
                        HStack(spacing: 6) {
                            Text("\(link.interfaceName)  \(link.url.absoluteString)")
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("复制") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 12))
                        }
                    }
                }

                Text("iPhone 和 Mac 需要连接同一个 Wi‑Fi。网页只在当前窗口打开期间有效；地址里带有随机口令。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("重新生成链接") { model.restartServer() }
                        .font(.system(size: 12))
                    if !model.infoMessage.isEmpty {
                        Text(model.infoMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var qrBox: some View {
        VStack(spacing: 6) {
            if let image = model.qrImage {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 172, height: 172)
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 60))
                    .foregroundStyle(.secondary)
                    .frame(width: 172, height: 172)
            }
            Text(model.links.first?.interfaceName ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var transferColumns: some View {
        HStack(alignment: .top, spacing: 22) {
            iphoneToMacColumn
            Divider()
            macToIPhoneColumn
        }
    }

    private var iphoneToMacColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("iPhone → Mac", systemImage: "arrow.down.to.line")
                .font(.system(size: 16, weight: .semibold))
            Text("在 iPhone 网页里选择图片、压缩包、CSV 或其他文件并上传。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text(model.incomingFolderDisplayPath)
                    .font(.system(size: 11))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Button("更改…") { model.chooseIncomingFolder() }
                    .font(.system(size: 12))
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )

            HStack {
                Text("最近收到")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("打开文件夹") { model.revealIncomingFolder() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
            }
            .padding(.top, 2)

            if model.uploads.isEmpty {
                Text("还没有收到文件。在 iPhone 上打开网页并上传后会显示在这里。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(model.uploads.prefix(5).enumerated()), id: \.offset) { _, upload in
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(.green)
                            Text(upload.fileName)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: upload.size, countStyle: .file))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var macToIPhoneColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Mac → iPhone", systemImage: "arrow.up.to.line")
                .font(.system(size: 16, weight: .semibold))
            Text("添加文件后，在 iPhone 网页里点文件名下载。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button("添加文件…") { model.chooseOutgoingFiles() }
                if !model.outgoingFiles.isEmpty {
                    Button("清空") { model.clearOutgoing() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                }
                Spacer()
                Text(model.outgoingFiles.isEmpty ? "" : "\(model.outgoingFiles.count) 个文件")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if model.outgoingFiles.isEmpty {
                Text("还没有要发送的文件。点「添加文件…」选择 Mac 上的图片、zip、csv 等文件。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.outgoingFiles.enumerated()), id: \.offset) { index, url in
                            HStack(spacing: 6) {
                                Image(systemName: "doc")
                                    .foregroundStyle(.secondary)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    model.removeOutgoing(at: index)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("移除")
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }

            Text("Safari 会把下载的文件存到「文件」App 的「下载项」。图片也可以打开后点分享 → 存储到照片。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
