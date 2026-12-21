import Foundation
import SwiftUI
import AppKit

private struct ImportPush {
    let localURL: URL
    let remotePath: String
    let displayName: String
}

private struct ImportPlan {
    var directories: Set<String>
    var pushes: [ImportPush]
}

@MainActor
final class TransferViewModel: ObservableObject {
    @Published var devices: [AndroidDevice] = []
    @Published var selectedDeviceSerial = ""
    @Published var androidVersion = ""
    @Published var freeSpaceText = ""
    @Published var currentPath = AppPaths.storageRoot
    @Published var items: [RemoteItem] = []
    @Published var selectedPaths: Set<String> = []
    @Published var isLoading = false
    @Published var isRefreshingDevices = false
    @Published var busyTitle: String? = nil
    @Published var progress: Double? = nil
    @Published var statusMessage = "正在检测设备…"
    @Published var alertText: String? = nil
    @Published var showHidden = false
    @Published var records: [TransferRecord] = []
    @Published var lastExportFolder: URL? = nil

    let rootPath = AppPaths.storageRoot
    private let adb = ADBService.shared
    private var lastDeviceSignature: String?
    private var listGeneration = 0
    private var cancelRequested = false
    private var hasStarted = false

    var selectedDevice: AndroidDevice? {
        devices.first { $0.serial == selectedDeviceSerial }
    }

    var visibleItems: [RemoteItem] {
        showHidden ? items : items.filter { !$0.name.hasPrefix(".") }
    }

    var selectedItems: [RemoteItem] {
        items.filter { selectedPaths.contains($0.path) }
    }

    var isBusy: Bool { busyTitle != nil }

    var canGoUp: Bool {
        currentPath != rootPath && currentPath.hasPrefix(rootPath + "/")
    }

    var allVisibleSelected: Bool {
        let visible = visibleItems
        return !visible.isEmpty && visible.allSatisfy { selectedPaths.contains($0.path) }
    }

    var connectionTitle: String {
        if devices.isEmpty { return "未检测到安卓设备" }
        guard let device = selectedDevice else { return "未选择设备" }
        switch device.state {
        case "unauthorized":
            return "这台手机还没有授权"
        case "offline":
            return "设备已离线"
        default:
            return "设备暂时不可用"
        }
    }

    // MARK: - Lifecycle and device detection

    func startAutoRefresh() async {
        if !hasStarted {
            hasStarted = true
            await refreshDevices(force: true)
        }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if Task.isCancelled { break }
            await refreshDevices(force: false)
        }
    }

    func refreshDevices(force: Bool = false) async {
        if isBusy || isRefreshingDevices { return }
        isRefreshingDevices = true
        defer { isRefreshingDevices = false }

        let result = await adb.listDevices()
        if let error = result.error {
            statusMessage = "无法检测设备"
            if force { alertText = "无法检测设备：\n\(error)" }
            return
        }

        let fresh = result.devices
        let signature = fresh.map { "\($0.serial)|\($0.state)" }.joined(separator: "\n")
        if !force && signature == lastDeviceSignature { return }
        lastDeviceSignature = signature
        devices = fresh

        if let kept = fresh.first(where: { $0.serial == selectedDeviceSerial }) {
            if kept.isReady {
                if force || items.isEmpty {
                    await reloadForSelectedDevice()
                }
            } else if let ready = fresh.first(where: { $0.isReady }) {
                selectedDeviceSerial = ready.serial
                clearLoadedData()
                await reloadForSelectedDevice()
            } else {
                clearLoadedData()
                statusMessage = kept.state == "unauthorized" ? "等待手机授权…" : "设备当前不可用"
            }
        } else if let first = fresh.first {
            selectedDeviceSerial = first.serial
            clearLoadedData()
            if first.isReady {
                await reloadForSelectedDevice()
            } else {
                statusMessage = first.state == "unauthorized" ? "等待手机授权…" : "设备当前不可用"
            }
        } else {
            selectedDeviceSerial = ""
            clearLoadedData()
            statusMessage = "未检测到安卓设备"
        }
    }

    func selectDevice(_ serial: String) async {
        guard serial != selectedDeviceSerial, !isBusy else { return }
        selectedDeviceSerial = serial
        clearLoadedData()
        currentPath = rootPath
        if let device = selectedDevice, device.isReady {
            await reloadForSelectedDevice()
        } else if let device = selectedDevice {
            statusMessage = device.state == "unauthorized" ? "等待手机授权…" : "设备当前不可用"
        }
    }

    private func reloadForSelectedDevice() async {
        guard let device = selectedDevice, device.isReady else { return }
        let previousSerial = selectedDeviceSerial
        let versionResult = await adb.run(
            ["-s", device.serial, "shell", "getprop ro.build.version.release"],
            timeout: 15
        )
        if selectedDeviceSerial == previousSerial {
            androidVersion = versionResult.ok
                ? versionResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
        }
        await refreshFreeSpace(serial: device.serial)
        await loadDirectory(currentPath)
    }

    private func refreshFreeSpace(serial: String) async {
        let text = await adb.availableSpace(serial: serial)
        if selectedDeviceSerial == serial { freeSpaceText = text ?? "" }
    }

    private func clearLoadedData() {
        listGeneration += 1
        isLoading = false
        items = []
        selectedPaths = []
        androidVersion = ""
        freeSpaceText = ""
    }

    // MARK: - Browsing the phone

    func normalizeRemotePath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty || path == "~" { return rootPath }
        if !path.hasPrefix("/") { path = joinRemotePath(rootPath, path) }

        var stack: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(String(component))
        }
        return "/" + stack.joined(separator: "/")
    }

    func loadDirectory(_ newPath: String? = nil, clearSelection: Bool = true) async {
        guard let device = selectedDevice, device.isReady else { return }
        let target = normalizeRemotePath(newPath ?? currentPath)
        currentPath = target
        if clearSelection { selectedPaths = [] }

        listGeneration += 1
        let generation = listGeneration
        isLoading = true
        if !isBusy { statusMessage = "正在读取文件夹…" }

        let result = await adb.listDirectory(serial: device.serial, path: target)
        guard generation == listGeneration, selectedDeviceSerial == device.serial else { return }
        isLoading = false

        if let error = result.error {
            items = []
            selectedPaths = []
            statusMessage = "无法打开文件夹"
            alertText = error
            return
        }

        items = result.items
        let existing = Set(items.map { $0.path })
        selectedPaths = selectedPaths.intersection(existing)
        statusMessage = items.isEmpty ? "此文件夹为空" : "共 \(items.count) 个项目"
        await refreshFreeSpace(serial: device.serial)
    }

    func goUp() async {
        guard canGoUp else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        await loadDirectory(parent)
    }

    func open(_ item: RemoteItem) async {
        if item.isDirectory {
            await loadDirectory(item.path)
        }
    }

    func toggleSelection(_ item: RemoteItem) {
        if selectedPaths.contains(item.path) {
            selectedPaths.remove(item.path)
        } else {
            selectedPaths.insert(item.path)
        }
    }

    func toggleAllVisible() {
        let visible = visibleItems
        if visible.allSatisfy({ selectedPaths.contains($0.path) }) {
            for item in visible { selectedPaths.remove(item.path) }
        } else {
            for item in visible { selectedPaths.insert(item.path) }
        }
    }

    // MARK: - Import (Mac → phone)

    func importFromMac(_ urls: [URL]) async {
        guard !isBusy, let device = selectedDevice, device.isReady, !urls.isEmpty else { return }

        busyTitle = "正在扫描要导入的内容…"
        progress = nil
        cancelRequested = false
        let remoteDirectory = currentPath
        let plan = await Task.detached(priority: .userInitiated) {
            TransferViewModel.buildImportPlan(urls: urls, remoteDirectory: remoteDirectory)
        }.value

        let directories = plan.directories.sorted { $0.count < $1.count }
        let pushes = plan.pushes
        let total = directories.count + pushes.count
        guard total > 0 else {
            busyTitle = nil
            statusMessage = "没有可导入的文件"
            return
        }

        var done = 0
        var failure: String?
        progress = 0

        for directory in directories {
            if cancelRequested { break }
            busyTitle = "正在创建手机文件夹（\(min(done + 1, total))/\(total)）"
            let result = await adb.run(
                ["-s", device.serial, "shell", "mkdir -p \(shellQuote(directory))"],
                timeout: 20
            )
            if !result.ok {
                failure = "无法创建手机文件夹：\n\(directory)\n\(result.summary)"
                break
            }
            done += 1
            progress = Double(done) / Double(total)
        }

        if failure == nil && !cancelRequested {
            for (index, push) in pushes.enumerated() {
                if cancelRequested { break }
                busyTitle = "正在导入 \(index + 1)/\(pushes.count)：\(push.displayName)"
                let result = await adb.run(
                    ["-s", device.serial, "push", push.localURL.path, push.remotePath]
                )
                if !result.ok {
                    failure = "导入失败：\(push.displayName)\n\(result.summary)"
                    break
                }
                done += 1
                progress = Double(done) / Double(total)
            }
        }

        let wasCancelled = cancelRequested
        cancelRequested = false
        busyTitle = nil
        progress = nil

        if wasCancelled {
            statusMessage = "已取消导入"
            addRecord("已取消导入")
        } else if let failure = failure {
            statusMessage = "导入未完成"
            alertText = failure
            addRecord("导入失败：\(failure)", isError: true)
        } else {
            statusMessage = pushes.isEmpty ? "已导入完成" : "已导入 \(pushes.count) 个文件"
            addRecord("已导入 \(pushes.count) 个文件到 \(remoteDirectory)")
        }

        await loadDirectory(currentPath, clearSelection: true)
        if !wasCancelled && failure == nil {
            statusMessage = pushes.isEmpty ? "已导入完成" : "已导入 \(pushes.count) 个文件"
        }
    }

    nonisolated private static func buildImportPlan(urls: [URL], remoteDirectory: String) -> ImportPlan {
        let fileManager = FileManager.default
        var directories = Set<String>()
        var pushes: [ImportPush] = []

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                continue
            }
            if values.isSymbolicLink == true { continue }
            let name = url.lastPathComponent
            if name.isEmpty || name == ".DS_Store" { continue }

            let destination = joinRemotePath(remoteDirectory, name)
            if values.isDirectory == true {
                directories.insert(destination)
                let basePath = url.standardizedFileURL.path
                guard let enumerator = fileManager.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                ) else { continue }

                for case let child as URL in enumerator {
                    guard let childValues = try? child.resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    ) else { continue }
                    if childValues.isSymbolicLink == true { continue }
                    let childPath = child.standardizedFileURL.path
                    let relative: String
                    if childPath.hasPrefix(basePath + "/") {
                        relative = String(childPath.dropFirst(basePath.count + 1))
                    } else {
                        relative = child.lastPathComponent
                    }
                    if relative.isEmpty { continue }
                    let remotePath = joinRemotePath(destination, relative)
                    if childValues.isDirectory == true {
                        directories.insert(remotePath)
                    } else if child.lastPathComponent != ".DS_Store" {
                        pushes.append(
                            ImportPush(
                                localURL: child,
                                remotePath: remotePath,
                                displayName: relative
                            )
                        )
                    }
                }
            } else {
                pushes.append(
                    ImportPush(localURL: url, remotePath: destination, displayName: name)
                )
            }
        }

        return ImportPlan(directories: directories, pushes: pushes)
    }

    // MARK: - Export (phone → Mac)

    func exportSelected(to directory: URL) async {
        guard !isBusy, let device = selectedDevice, device.isReady else { return }
        let targets = selectedItems.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !targets.isEmpty else { return }

        busyTitle = "正在导出…"
        progress = 0
        cancelRequested = false
        var failure: String?

        for (index, item) in targets.enumerated() {
            if cancelRequested { break }
            busyTitle = "正在导出 \(index + 1)/\(targets.count)：\(item.name)"
            let result = await adb.run(["-s", device.serial, "pull", item.path, directory.path])
            if !result.ok {
                failure = "导出失败：\(item.name)\n\(result.summary)"
                break
            }
            progress = Double(index + 1) / Double(targets.count)
        }

        let wasCancelled = cancelRequested
        cancelRequested = false
        busyTitle = nil
        progress = nil

        if wasCancelled {
            statusMessage = "已取消导出"
            addRecord("已取消导出")
        } else if let failure = failure {
            statusMessage = "导出未完成"
            alertText = failure
            addRecord("导出失败：\(failure)", isError: true)
        } else {
            lastExportFolder = directory
            statusMessage = "已导出 \(targets.count) 个项目到 \(directory.lastPathComponent)"
            addRecord("已导出 \(targets.count) 个项目到 \(directory.path)")
        }
    }

    func cancelTransfer() {
        guard isBusy else { return }
        cancelRequested = true
        adb.terminateCurrent()
    }

    func addRecord(_ message: String, isError: Bool = false) {
        records.insert(TransferRecord(message: message, isError: isError), at: 0)
        if records.count > 200 {
            records.removeLast(records.count - 200)
        }
    }
}
