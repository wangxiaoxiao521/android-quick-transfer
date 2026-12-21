import Foundation

struct ADBResult {
    let status: Int32
    let output: Data
    let launchError: String?

    var text: String { String(decoding: output, as: UTF8.self) }
    var ok: Bool { launchError == nil && status == 0 }

    var summary: String {
        if let launchError = launchError { return launchError }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let lines = trimmed
                .components(separatedBy: .newlines)
                .filter { !$0.hasPrefix("* daemon") }
            let joined = lines.joined(separator: "\n")
            return joined.count > 500 ? String(joined.prefix(500)) : joined
        }
        return "adb 退出码 \(status)"
    }
}

final class ADBService: @unchecked Sendable {
    static let shared = ADBService()

    let executableURL: URL
    private let stateLock = NSLock()
    private var currentProcess: Process?

    private init() {
        if let bundled = Bundle.main.url(forResource: "adb", withExtension: nil) {
            executableURL = bundled
        } else if let fallback = AppPaths.adbFallbacks.first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) {
            executableURL = URL(fileURLWithPath: fallback)
        } else {
            executableURL = URL(fileURLWithPath: "/usr/bin/adb")
        }
    }

    func run(_ arguments: [String], timeout: TimeInterval? = nil) async -> ADBResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<ADBResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: self.runSync(arguments, timeout: timeout))
            }
        }
    }

    private func runSync(_ arguments: [String], timeout: TimeInterval?) -> ADBResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        process.environment = environment

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ADBResult(
                status: -1,
                output: Data(),
                launchError: "无法启动 adb：\(error.localizedDescription)"
            )
        }

        stateLock.lock()
        currentProcess = process
        stateLock.unlock()

        var timer: DispatchWorkItem?
        if let timeout = timeout {
            let item = DispatchWorkItem { [weak process] in
                if process?.isRunning == true { process?.terminate() }
            }
            timer = item
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: item)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer?.cancel()

        stateLock.lock()
        if currentProcess === process { currentProcess = nil }
        stateLock.unlock()

        return ADBResult(status: process.terminationStatus, output: data, launchError: nil)
    }

    /// Terminates the adb client that is currently running (used by the Cancel button).
    func terminateCurrent() {
        stateLock.lock()
        let process = currentProcess
        stateLock.unlock()
        if let process = process, process.isRunning {
            process.terminate()
        }
    }

    func listDevices() async -> (devices: [AndroidDevice], error: String?) {
        let result = await run(["devices", "-l"], timeout: 20)
        if let launchError = result.launchError { return ([], launchError) }
        if result.status != 0 { return ([], result.summary) }

        var devices: [AndroidDevice] = []
        for rawLine in result.text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
            }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            var state = parts[1]
            if state == "no", parts.count > 2, parts[2].hasPrefix("permissions") {
                state = "no permissions"
            }
            let model = parts
                .first(where: { $0.hasPrefix("model:") })
                .map { String($0.dropFirst("model:".count)) } ?? ""
            devices.append(AndroidDevice(serial: parts[0], state: state, model: model))
        }
        return (devices, nil)
    }

    func listDirectory(serial: String, path: String) async -> (items: [RemoteItem], error: String?) {
        let script = "cd \(shellQuote(path)) || exit 42; " +
            "find . -mindepth 1 -maxdepth 1 -print0 | " +
            "xargs -0 -r stat -c '%A|%s|%Y|%F|%n'"
        let result = await run(["-s", serial, "shell", script], timeout: 25)
        if let launchError = result.launchError { return ([], launchError) }
        if result.status == 42 {
            return ([], "无法打开该文件夹：\(path)\n文件夹不存在，或当前账号没有访问权限。")
        }
        if result.status != 0 {
            return ([], "读取文件夹失败：\n\(result.summary)")
        }
        return (ADBService.parseListing(result.text, parentPath: path), nil)
    }

    /// Parses output of: stat -c '%A|%s|%Y|%F|%n'
    static func parseListing(_ text: String, parentPath: String) -> [RemoteItem] {
        let base = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
        var items: [RemoteItem] = []

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.isEmpty { continue }
            let parts = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count == 5 else { continue }

            let size = Int64(parts[1]) ?? 0
            let modified = TimeInterval(parts[2]) ?? 0
            let type = String(parts[3])
            var name = String(parts[4])
            if name.hasPrefix("./") { name.removeFirst(2) }
            if name.isEmpty || name == "." || name == ".." { continue }

            let isDirectory = type.contains("directory")
            let isSymlink = type.contains("symbolic link")
            items.append(
                RemoteItem(
                    name: name,
                    path: base + name,
                    isDirectory: isDirectory,
                    isSymlink: isSymlink,
                    size: size,
                    modified: modified
                )
            )
        }

        return items.sorted { left, right in
            if left.isDirectory != right.isDirectory { return left.isDirectory }
            let comparison = left.name.localizedStandardCompare(right.name)
            if comparison == .orderedSame { return left.name < right.name }
            return comparison == .orderedAscending
        }
    }

    func availableSpace(serial: String) async -> String? {
        let result = await run(
            ["-s", serial, "shell", "df -k /storage/emulated/0 | tail -n 1"],
            timeout: 15
        )
        guard result.ok else { return nil }
        let columns = result.text
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
        guard columns.count >= 4, let kilobytes = Int64(columns[3]) else { return nil }
        let bytes = kilobytes * 1024
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
