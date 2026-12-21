import Foundation

/// Command-line self test of the same ADB layer and TransferViewModel used by the app.
/// It writes only to a uniquely named temporary folder on both Mac and phone, then cleans up.
@main
struct SelfTest {
    @MainActor
    static func main() async {
        let vm = TransferViewModel()
        await vm.refreshDevices(force: true)

        guard let device = vm.selectedDevice, device.isReady else {
            print("SELFTEST FAIL: no ready device")
            exit(1)
        }
        print("device: \(device.displayName) \(device.serial) Android \(vm.androidVersion)")

        let stamp = Int(Date().timeIntervalSince1970)
        let remoteRoot = "/storage/emulated/0/Download/AndroidQuickTransfer_SelfTest_\(stamp)"
        let localRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidQuickTransfer_SelfTest_\(stamp)", isDirectory: true)
        let localOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidQuickTransfer_SelfTest_Out_\(stamp)", isDirectory: true)

        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: localRoot, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: localOut, withIntermediateDirectories: true)
            let text = "你好，安卓快传！\nAndroidQuickTransfer self test \(stamp)\n"
            let plainFile = localRoot.appendingPathComponent("测试 文件.txt")
            try text.write(to: plainFile, atomically: true, encoding: .utf8)

            let subDir = localRoot.appendingPathComponent("子目录", isDirectory: true)
            try fileManager.createDirectory(at: subDir, withIntermediateDirectories: true)
            let nestedText = "nested file content \(stamp)\n"
            let nestedFile = subDir.appendingPathComponent("嵌套 文件.txt")
            try nestedText.write(to: nestedFile, atomically: true, encoding: .utf8)

            let mk = await ADBService.shared.run(
                ["-s", device.serial, "shell", "mkdir -p \(shellQuote(remoteRoot))"]
            )
            guard mk.ok else {
                print("SELFTEST FAIL: mkdir remote: \(mk.summary)")
                exit(1)
            }

            await vm.loadDirectory(remoteRoot)
            guard vm.currentPath == remoteRoot, vm.alertText == nil else {
                print("SELFTEST FAIL: loadDirectory: \(vm.alertText ?? "unknown")")
                exit(1)
            }

            await vm.importFromMac([plainFile, subDir])
            if let alert = vm.alertText {
                print("SELFTEST FAIL: import: \(alert)")
                exit(1)
            }
            print("import: \(vm.statusMessage)")

            let afterImport = await ADBService.shared.listDirectory(serial: device.serial, path: remoteRoot)
            guard afterImport.error == nil else {
                print("SELFTEST FAIL: list after import: \(afterImport.error ?? "")")
                exit(1)
            }
            let names = Set(afterImport.items.map { $0.name })
            guard names.contains("测试 文件.txt"), names.contains("子目录") else {
                print("SELFTEST FAIL: imported entries missing: \(names)")
                exit(1)
            }

            let cat = await ADBService.shared.run(
                ["-s", device.serial, "shell", "cat \(shellQuote(remoteRoot + "/测试 文件.txt"))"]
            )
            guard cat.ok, cat.text == text else {
                print("SELFTEST FAIL: imported content differs: \(cat.summary)")
                exit(1)
            }

            let nestedList = await ADBService.shared.listDirectory(
                serial: device.serial,
                path: remoteRoot + "/子目录"
            )
            guard nestedList.error == nil,
                  nestedList.items.contains(where: { $0.name == "嵌套 文件.txt" }) else {
                print("SELFTEST FAIL: nested import missing: \(nestedList.error ?? "not found")")
                exit(1)
            }
            let nestedCat = await ADBService.shared.run(
                ["-s", device.serial, "shell", "cat \(shellQuote(remoteRoot + "/子目录/嵌套 文件.txt"))"]
            )
            guard nestedCat.ok, nestedCat.text == nestedText else {
                print("SELFTEST FAIL: nested content differs: \(nestedCat.summary)")
                exit(1)
            }
            print("import verified: plain file + nested file + unicode names")

            await vm.loadDirectory(remoteRoot)
            vm.selectedPaths = Set(vm.items.map { $0.path })
            await vm.exportSelected(to: localOut)
            if let alert = vm.alertText {
                print("SELFTEST FAIL: export: \(alert)")
                exit(1)
            }
            print("export: \(vm.statusMessage)")

            let exportedPlain = localOut.appendingPathComponent("测试 文件.txt")
            let exportedNested = localOut.appendingPathComponent("子目录/嵌套 文件.txt")
            guard let exportedText = try? String(contentsOf: exportedPlain, encoding: .utf8),
                  exportedText == text else {
                print("SELFTEST FAIL: exported plain file missing or differs")
                exit(1)
            }
            guard let exportedNestedText = try? String(contentsOf: exportedNested, encoding: .utf8),
                  exportedNestedText == nestedText else {
                print("SELFTEST FAIL: exported nested file missing or differs")
                exit(1)
            }
            print("export verified: plain file + nested folder")

            _ = await ADBService.shared.run(["-s", device.serial, "shell", "rm -rf \(shellQuote(remoteRoot))"])
            try? fileManager.removeItem(at: localRoot)
            try? fileManager.removeItem(at: localOut)

            print("SELFTEST PASS")
            exit(0)
        } catch {
            print("SELFTEST FAIL: exception \(error)")
            exit(1)
        }
    }
}
