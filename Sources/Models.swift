import Foundation

struct AndroidDevice: Identifiable, Hashable {
    let serial: String
    let state: String
    let model: String

    var id: String { serial }

    var displayName: String {
        model.isEmpty ? "安卓设备" : model.replacingOccurrences(of: "_", with: " ")
    }

    var isReady: Bool { state == "device" }

    var stateText: String {
        switch state {
        case "device":
            return "已连接"
        case "unauthorized":
            return "待授权"
        case "offline":
            return "离线"
        case "recovery":
            return "Recovery 模式"
        case "sideload":
            return "Sideload 模式"
        default:
            if state.hasPrefix("no permissions") { return "没有访问权限" }
            return state.isEmpty ? "未知状态" : state
        }
    }
}

struct RemoteItem: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
    let modified: TimeInterval

    var id: String { path }

    var sizeText: String {
        if isDirectory { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var dateText: String {
        guard modified > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: modified)
        return RemoteItem.dateFormatter.string(from: date)
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

struct TransferRecord: Identifiable {
    let id = UUID()
    let time = Date()
    let message: String
    let isError: Bool
}

enum AppPaths {
    static let storageRoot = "/storage/emulated/0"
    static let adbFallbacks = [
        "/opt/homebrew/bin/adb",
        "/usr/local/bin/adb"
    ]
}

func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func joinRemotePath(_ base: String, _ name: String) -> String {
    let trimmedBase = base.count > 1 && base.hasSuffix("/") ? String(base.dropLast()) : base
    if name.hasPrefix("/") { return name }
    if trimmedBase == "/" { return "/" + name }
    return trimmedBase + "/" + name
}
