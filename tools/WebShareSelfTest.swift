import Foundation

/// Exercises the Safari web-share HTTP server without a browser.
/// Runs on 127.0.0.1 only and cleans up its temporary files.
@main
struct WebShareSelfTest {
    static func fail(_ message: String) -> Never {
        print("WEBSHARE SELFTEST FAIL: \(message)")
        exit(1)
    }

    static func main() async {
        let fileManager = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("AQT_WebShareTest_\(stamp)", isDirectory: true)
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        let outgoing = root.appendingPathComponent("outgoing", isDirectory: true)
        let uploadName = "中文 上传(1).bin"
        let outgoingName = "发送 给 iPhone.csv"

        do {
            try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: outgoing, withIntermediateDirectories: true)

            var outgoingData = Data()
            for index in 0..<4096 { outgoingData.append(UInt8((index * 37) % 256)) }
            let outgoingFile = outgoing.appendingPathComponent(outgoingName)
            try outgoingData.write(to: outgoingFile)

            let server = WebShareServer()
            let lock = NSLock()
            var uploads: [WebShareUpload] = []
            server.onUpload = { upload in
                lock.lock()
                uploads.append(upload)
                lock.unlock()
            }

            let port = try server.start(
                incomingDirectory: incoming,
                outgoingFiles: [outgoingFile]
            )
            let baseString = "http://127.0.0.1:\(port)/s/\(server.token)/"
            guard let base = URL(string: baseString) else { fail("bad base URL") }
            print("server: \(baseString)")

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            let session = URLSession(configuration: config)

            // 1. Page loads.
            let (html, pageResponse) = try await session.data(from: base)
            guard (pageResponse as? HTTPURLResponse)?.statusCode == 200,
                  let htmlText = String(data: html, encoding: .utf8),
                  htmlText.contains("iPhone") && htmlText.contains("选择文件") else {
                fail("page did not load correctly")
            }
            print("page verified (\(html.count) bytes)")

            // 2. Listing returns the outgoing file.
            guard let listURL = URL(string: baseString + "api/list") else { fail("bad list URL") }
            let (listData, listResponse) = try await session.data(from: listURL)
            guard (listResponse as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
                  let files = json["files"] as? [[String: Any]],
                  files.count == 1,
                  files[0]["name"] as? String == outgoingName else {
                fail("api/list response was wrong")
            }
            print("list verified: \(files[0]["name"] ?? "?")")

            // 3. Download returns the exact local bytes.
            guard let downloadURL = URL(string: baseString + "download?i=0") else {
                fail("bad download URL")
            }
            let (downloaded, downloadResponse) = try await session.data(from: downloadURL)
            guard (downloadResponse as? HTTPURLResponse)?.statusCode == 200,
                  downloaded == outgoingData else {
                fail("downloaded bytes differ from the Mac file")
            }
            print("download verified: \(downloaded.count) bytes identical")

            // 4. A binary upload (2 MB + unicode filename) is received exactly.
            var uploadData = Data()
            for index in 0..<(2 * 1024 * 1024 + 137) {
                uploadData.append(UInt8((index * 13 + 7) % 256))
            }
            guard let uploadBase = URL(string: baseString + "upload") else {
                fail("bad upload URL")
            }
            var components = URLComponents(url: uploadBase, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "name", value: uploadName)]
            guard let uploadURL = components?.url else { fail("bad upload URL components") }

            var request = URLRequest(url: uploadURL)
            request.httpMethod = "POST"
            request.httpBody = uploadData
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let (uploadResponseData, uploadResponse) = try await session.data(for: request)
            guard (uploadResponse as? HTTPURLResponse)?.statusCode == 200 else {
                fail("upload status: \(String(data: uploadResponseData, encoding: .utf8) ?? "?")")
            }

            let uploadedPath = incoming.appendingPathComponent(uploadName)
            guard let uploadedData = try? Data(contentsOf: uploadedPath),
                  uploadedData == uploadData else {
                fail("uploaded bytes differ from what the client sent")
            }
            lock.lock()
            let uploadedCount = uploads.count
            lock.unlock()
            guard uploadedCount == 1 else { fail("upload callback count \(uploadedCount)") }
            print("binary upload verified: \(uploadedData.count) bytes identical")

            // 5. A duplicate upload gets a new name instead of overwriting.
            let (_, duplicateResponse) = try await session.data(for: request)
            guard (duplicateResponse as? HTTPURLResponse)?.statusCode == 200 else {
                fail("duplicate upload failed")
            }
            let duplicatePath = incoming.appendingPathComponent("中文 上传(1) (1).bin")
            guard fileManager.fileExists(atPath: duplicatePath.path) else {
                fail("duplicate upload did not get a unique name")
            }
            print("duplicate upload verified: new name, original preserved")

            server.stop()
            try? fileManager.removeItem(at: root)
            print("WEBSHARE SELFTEST PASS")
            exit(0)
        } catch {
            try? fileManager.removeItem(at: root)
            fail("exception: \(error)")
        }
    }
}
