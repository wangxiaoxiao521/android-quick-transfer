import Foundation
import Darwin

struct WebShareUpload {
    let fileName: String
    let url: URL
    let size: Int64
}

struct LocalIPv4Interface: Identifiable {
    let name: String
    let address: String
    var id: String { "\(name)-\(address)" }
}

enum WebShareServerError: LocalizedError {
    case socket(String)
    case missingAddress

    var errorDescription: String? {
        switch self {
        case .socket(let message):
            return "无法启动网页快传：\(message)"
        case .missingAddress:
            return "没有找到可用的局域网地址。请先把 Mac 连接到 Wi-Fi 或以太网。"
        }
    }
}

/// A tiny HTTP server that serves a Safari-friendly page for iPhone ↔ Mac transfer.
///
/// It only listens while the sheet is open. Every URL contains a random token so that
/// other devices on the same network cannot browse the page without scanning the QR code
/// or having the link.
final class WebShareServer {
    private(set) var port: UInt16 = 0
    private(set) var token = ""
    var onUpload: ((WebShareUpload) -> Void)?

    private var incomingDirectory: URL?
    private var outgoingFiles: [URL] = []
    private let filesLock = NSLock()
    private var source: DispatchSourceRead?
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "local.androidquicktransfer.webshare.accept")
    private let ioQueue = DispatchQueue(
        label: "local.androidquicktransfer.webshare.io",
        attributes: .concurrent
    )

    deinit {
        stop()
    }

    // MARK: - Lifecycle

    @discardableResult
    func start(incomingDirectory: URL, outgoingFiles: [URL]) throws -> UInt16 {
        stop()
        self.incomingDirectory = incomingDirectory
        setOutgoingFiles(outgoingFiles)
        try FileManager.default.createDirectory(
            at: incomingDirectory,
            withIntermediateDirectories: true
        )

        token = WebShareServer.makeToken()

        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw WebShareServerError.socket(String(cString: strerror(errno)))
        }

        var reuse: Int32 = 1
        setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_REUSEADDR,
            &reuse,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: 0)

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(
                    descriptor,
                    socketAddress,
                    socklen_t(MemoryLayout<sockaddr_in>.size)
                )
            }
        }
        guard bound == 0 else {
            let message = String(cString: strerror(errno))
            close(descriptor)
            throw WebShareServerError.socket(message)
        }

        guard listen(descriptor, 16) == 0 else {
            let message = String(cString: strerror(errno))
            close(descriptor)
            throw WebShareServerError.socket(message)
        }

        var actualAddress = sockaddr_in()
        var actualLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &actualAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                getsockname(descriptor, socketAddress, &actualLength)
            }
        }
        guard nameResult == 0 else {
            close(descriptor)
            throw WebShareServerError.socket("无法获取监听端口")
        }

        port = UInt16(bigEndian: actualAddress.sin_port)

        let flags = fcntl(descriptor, F_GETFL, 0)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)

        let newSource = DispatchSource.makeReadSource(
            fileDescriptor: descriptor,
            queue: acceptQueue
        )
        newSource.setEventHandler { [weak self] in
            self?.acceptPendingConnections(on: descriptor)
        }
        newSource.setCancelHandler {
            close(descriptor)
        }
        source = newSource
        listenFD = descriptor
        newSource.resume()

        return port
    }

    func stop() {
        source?.cancel()
        source = nil
        listenFD = -1
        port = 0
        token = ""
    }

    func setOutgoingFiles(_ files: [URL]) {
        filesLock.lock()
        outgoingFiles = files
        filesLock.unlock()
    }

    private func snapshotOutgoingFiles() -> [URL] {
        filesLock.lock()
        defer { filesLock.unlock() }
        return outgoingFiles
    }

    // MARK: - Socket handling

    private func acceptPendingConnections(on descriptor: Int32) {
        while true {
            var clientAddress = sockaddr_in()
            var clientLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &clientAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    accept(descriptor, socketAddress, &clientLength)
                }
            }
            if client < 0 { break }

            // On macOS an accepted socket can inherit O_NONBLOCK from the listener.
            // Clear it so recv() waits for the browser's request instead of failing with EAGAIN.
            let clientFlags = fcntl(client, F_GETFL, 0)
            _ = fcntl(client, F_SETFL, clientFlags & ~O_NONBLOCK)

            var noSignal: Int32 = 1
            setsockopt(
                client,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSignal,
                socklen_t(MemoryLayout<Int32>.size)
            )
            var timeout = timeval(tv_sec: 120, tv_usec: 0)
            setsockopt(
                client,
                SOL_SOCKET,
                SO_RCVTIMEO,
                &timeout,
                socklen_t(MemoryLayout<timeval>.size)
            )
            ioQueue.async { [weak self] in
                self?.handleConnection(client)
            }
        }
    }

    private func handleConnection(_ descriptor: Int32) {
        defer {
            shutdown(descriptor, SHUT_RDWR)
            close(descriptor)
        }

        let connection = HTTPConnection(fd: descriptor)
        guard let requestLine = connection.readLine() else { return }
        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count >= 2 else {
            sendText(descriptor, status: 400, body: "Bad Request")
            return
        }

        let method = String(requestParts[0])
        let target = String(requestParts[1])

        var headers: [String: String] = [:]
        while true {
            guard let line = connection.readLine() else { return }
            if line.isEmpty { break }
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon]
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                let value = line[line.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
            if headers.count > 200 { return }
        }

        if target == "/favicon.ico" {
            sendText(descriptor, status: 204, body: "")
            return
        }

        guard let components = URLComponents(string: target) else {
            sendText(descriptor, status: 400, body: "Bad Request")
            return
        }

        let path = components.path
        let prefix = "/s/\(token)"
        guard path == prefix || path.hasPrefix(prefix + "/") else {
            sendText(descriptor, status: 404, body: "Not Found")
            return
        }
        let rest = String(path.dropFirst(prefix.count))

        if method == "GET" {
            switch rest {
            case "", "/":
                let page = WebShareServer.htmlPage(token: token)
                sendHTML(descriptor, page)
            case "/api/list":
                sendListing(descriptor)
            case "/ping":
                sendText(descriptor, status: 200, body: "ok")
            case "/download":
                sendDownload(descriptor, components: components)
            default:
                sendText(descriptor, status: 404, body: "Not Found")
            }
            return
        }

        if method == "POST" {
            if rest == "/upload" {
                if let expect = headers["expect"], expect.lowercased().contains("100-continue") {
                    _ = sendAll(descriptor, Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
                }
                guard let lengthText = headers["content-length"],
                      let length = Int(lengthText),
                      length >= 0 else {
                    sendText(descriptor, status: 411, body: "Content-Length required")
                    return
                }
                receiveUpload(
                    connection,
                    descriptor: descriptor,
                    components: components,
                    contentLength: length
                )
            } else {
                sendText(descriptor, status: 404, body: "Not Found")
            }
            return
        }

        sendText(descriptor, status: 405, body: "Method Not Allowed")
    }

    // MARK: - Routes

    private func sendListing(_ descriptor: Int32) {
        let files = snapshotOutgoingFiles()
        var payload: [[String: Any]] = []
        for (index, file) in files.enumerated() {
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            payload.append([
                "index": index,
                "name": file.lastPathComponent,
                "size": size
            ])
        }

        let body = (try? JSONSerialization.data(withJSONObject: ["files": payload])) ?? Data()
        sendResponse(descriptor, status: 200, contentType: "application/json; charset=utf-8", body: body)
    }

    private func sendDownload(_ descriptor: Int32, components: URLComponents) {
        let indexText = components.queryItems?.first(where: { $0.name == "i" })?.value ?? ""
        guard let index = Int(indexText) else {
            sendText(descriptor, status: 400, body: "Bad index")
            return
        }
        let files = snapshotOutgoingFiles()
        guard index >= 0, index < files.count else {
            sendText(descriptor, status: 404, body: "File not found")
            return
        }

        let file = files[index]
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: file) else {
            sendText(descriptor, status: 404, body: "File not found")
            return
        }
        defer { try? handle.close() }

        let encodedName = WebShareServer.encodedFilename(file.lastPathComponent)
        var header = "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: application/octet-stream\r\n"
        header += "Content-Length: \(fileSize)\r\n"
        header += "Content-Disposition: attachment; filename=\"download\"; filename*=UTF-8''\(encodedName)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        guard sendAll(descriptor, Data(header.utf8)) else { return }

        while true {
            guard let chunk = try? handle.read(upToCount: 262_144), !chunk.isEmpty else { break }
            if !sendAll(descriptor, chunk) { break }
        }
    }

    private func receiveUpload(
        _ connection: HTTPConnection,
        descriptor: Int32,
        components: URLComponents,
        contentLength: Int
    ) {
        guard let directory = incomingDirectory else {
            sendText(descriptor, status: 500, body: "No destination")
            return
        }
        let requestedName = components.queryItems?
            .first(where: { $0.name == "name" })?.value ?? "上传文件-\(Int(Date().timeIntervalSince1970))"
        let safeName = WebShareServer.sanitizedFileName(requestedName)
        let destination = WebShareServer.availableDestination(in: directory, name: safeName)

        guard FileManager.default.createFile(atPath: destination.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: destination) else {
            sendText(descriptor, status: 500, body: "无法在 Mac 创建文件")
            return
        }

        let success = connection.readBody(length: contentLength, writingTo: handle)
        try? handle.close()

        guard success else {
            try? FileManager.default.removeItem(at: destination)
            sendText(descriptor, status: 500, body: "接收文件失败")
            return
        }

        onUpload?(
            WebShareUpload(
                fileName: destination.lastPathComponent,
                url: destination,
                size: Int64(contentLength)
            )
        )

        let responseBody = (try? JSONSerialization.data(withJSONObject: [
            "ok": true,
            "name": destination.lastPathComponent
        ])) ?? Data()
        sendResponse(
            descriptor,
            status: 200,
            contentType: "application/json; charset=utf-8",
            body: responseBody
        )
    }

    // MARK: - HTTP helpers

    private func sendHTML(_ descriptor: Int32, _ html: String) {
        sendResponse(
            descriptor,
            status: 200,
            contentType: "text/html; charset=utf-8",
            body: Data(html.utf8)
        )
    }

    private func sendText(_ descriptor: Int32, status: Int, body: String) {
        sendResponse(
            descriptor,
            status: status,
            contentType: "text/plain; charset=utf-8",
            body: Data(body.utf8)
        )
    }

    private func sendResponse(_ descriptor: Int32, status: Int, contentType: String, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 411: reason = "Length Required"
        default: reason = "Error"
        }
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        _ = sendAll(descriptor, Data(header.utf8))
        if status != 204 {
            _ = sendAll(descriptor, body)
        }
    }

    @discardableResult
    private func sendAll(_ descriptor: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, raw.count > 0 else { return true }
            var sent = 0
            while sent < raw.count {
                let written = send(
                    descriptor,
                    base.advanced(by: sent),
                    raw.count - sent,
                    0
                )
                if written > 0 {
                    sent += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    // MARK: - Naming

    private static func makeToken() -> String {
        let characters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<12).map { _ in
            characters[Int.random(in: 0..<characters.count, using: &generator)]
        })
    }

    private static func sanitizedFileName(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "\\", with: "/")
        value = (value as NSString).lastPathComponent
        value = value.components(separatedBy: .controlCharacters).joined()
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == "." || value == ".." {
            return "上传文件-\(Int(Date().timeIntervalSince1970))"
        }
        return value
    }

    private static func availableDestination(in directory: URL, name: String) -> URL {
        let first = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: first.path) { return first }

        let extensionName = (name as NSString).pathExtension
        let baseName = (name as NSString).deletingPathExtension
        for index in 1..<10_000 {
            let candidateName = extensionName.isEmpty
                ? "\(baseName) (\(index))"
                : "\(baseName) (\(index)).\(extensionName)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return directory.appendingPathComponent("上传文件-\(UUID().uuidString)")
    }

    private static func encodedFilename(_ name: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.formUnion(CharacterSet(charactersIn: "-._~"))
        return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
    }

    // MARK: - HTML

    private static func htmlPage(token: String) -> String {
        webShareHTML.replacingOccurrences(of: "__BASE__", with: "/s/\(token)/")
    }

    private static let webShareHTML = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>安卓快传 · iPhone 互传</title>
<base href="__BASE__">
<style>
:root{color-scheme:light;--blue:#1f6feb;--ink:#111827;--sub:#6b7280;--line:#d7dde7;--bg:#eef3fb}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:var(--bg);color:var(--ink);font:-apple-system,"PingFang SC","Helvetica Neue",sans-serif}
main{max-width:680px;margin:0 auto;padding:22px 16px 48px}
header{text-align:center;padding:8px 0 20px}
.badge{width:64px;height:64px;border-radius:18px;background:linear-gradient(135deg,#2563eb,#0eaaa3);display:flex;align-items:center;justify-content:center;font-size:34px;color:#fff;margin:0 auto 10px}
h1{font-size:28px;margin:0 0 6px}
header p{margin:0;color:var(--sub);font-size:14px}
.card{background:#fff;border-radius:18px;padding:18px 16px;margin-bottom:16px;box-shadow:0 6px 22px rgba(31,52,90,.06)}
h2{margin:0 0 8px;font-size:20px}
.hint{font-size:13px;color:var(--sub);line-height:1.55;margin:0 0 12px}
.btn,button{font:inherit;border:0;border-radius:13px;padding:14px 16px;font-weight:650;font-size:16px;cursor:pointer}
.primary{display:block;width:100%;text-align:center;background:var(--blue);color:#fff;margin:12px 0}
.primary[disabled]{opacity:.45}
.secondary{background:#eef3ff;color:#174aa4;padding:10px 14px;font-size:14px}
.queue{margin:8px 0 0}
.qitem,.fitem{display:flex;align-items:center;gap:10px;padding:10px 0;border-top:1px solid var(--line);font-size:14px}
.qitem:first-child,.fitem:first-child{border-top:0}
.nm{flex:1;word-break:break-all}
.sz{color:var(--sub);font-size:12px;white-space:nowrap}
.prog{height:8px;border-radius:999px;background:#e6edff;overflow:hidden;margin:8px 0 4px}
.prog>i{display:block;height:100%;width:0;background:var(--blue)}
.status{white-space:pre-wrap;font-size:13px;color:#365}
a.dl{color:#174aa4;font-weight:600;text-decoration:none}
footer{text-align:center;color:var(--sub);font-size:12px;line-height:1.6;padding-top:6px}
@media (prefers-color-scheme:dark){:root{color-scheme:dark;--ink:#e8edf5;--sub:#9aa6b8;--line:#2a3446;--bg:#0e1624}.card{background:#172132;box-shadow:none}.secondary{background:#223254;color:#bcd3ff}.prog{background:#2a3c5e}}
</style>
</head>
<body>
<main>
<header>
<div class="badge">⇄</div>
<h1>iPhone ↔ Mac 快传</h1>
<p>在 Safari 里直接传：不需要安装 App，不需要数据线</p>
</header>

<section class="card">
<h2>iPhone → Mac</h2>
<p class="hint">选择图片、压缩包、CSV 或其他任何文件，点「开始上传」。文件会保存到 Mac 上本应用指定的文件夹。</p>
<label class="primary" for="picker">选择文件 / 照片</label>
<input id="picker" type="file" multiple style="display:none">
<div class="queue" id="queue"></div>
<button id="uploadBtn" class="primary" style="display:none" onclick="startUpload()">开始上传</button>
<div class="prog" id="progWrap" style="display:none"><i id="progBar"></i></div>
<div id="uploadStatus" class="status"></div>
</section>

<section class="card">
<h2>Mac → iPhone</h2>
<p class="hint">下面是 Mac 端添加的文件。点文件名下载；Safari 会存到「文件」App 的「下载项」。图片可在打开后点分享 → 存储到照片。</p>
<div id="files" class="queue"><span class="hint">正在读取…</span></div>
<button class="secondary" onclick="loadList()">刷新列表</button>
</section>

<footer>只有在 Mac 上的「安卓快传」打开并停留在 iPhone 互传页面时，这个网页才有效。<br>地址里带有随机口令，请勿转发给陌生人。</footer>
</main>

<script>
const picker=document.getElementById('picker');
const queueEl=document.getElementById('queue');
const uploadBtn=document.getElementById('uploadBtn');
const uploadStatus=document.getElementById('uploadStatus');
const progWrap=document.getElementById('progWrap');
const progBar=document.getElementById('progBar');
let chosen=[];

function fmt(n){
  if(n===undefined||n===null)return '';
  if(n<1024)return n+' B';
  const u=['KB','MB','GB','TB'];let v=n,i=-1;
  do{v/=1024;i++;}while(v>=1024&&i<u.length-1);
  return (v>=10?v.toFixed(0):v.toFixed(1))+' '+u[i];
}

picker.addEventListener('change',()=>{
  chosen=Array.from(picker.files||[]);
  queueEl.innerHTML='';
  for(const f of chosen){
    const row=document.createElement('div');row.className='qitem';
    const nm=document.createElement('span');nm.className='nm';nm.textContent=f.name;
    const sz=document.createElement('span');sz.className='sz';sz.textContent=fmt(f.size);
    row.append(nm,sz);queueEl.append(row);
  }
  uploadBtn.style.display=chosen.length?'block':'none';
  if(chosen.length)uploadStatus.textContent='';
});

function uploadOne(file,totalSize,doneBefore){
  return new Promise((resolve,reject)=>{
    const xhr=new XMLHttpRequest();
    xhr.open('POST','upload?name='+encodeURIComponent(file.name));
    xhr.setRequestHeader('Content-Type','application/octet-stream');
    xhr.upload.onprogress=(e)=>{
      if(e.lengthComputable){
        const p=Math.min(1,(doneBefore+e.loaded)/totalSize);
        progBar.style.width=(p*100).toFixed(1)+'%';
      }
    };
    xhr.onload=()=>{
      if(xhr.status>=200&&xhr.status<300){
        let j={};try{j=JSON.parse(xhr.responseText);}catch(e){}
        resolve(j);
      }else{
        reject(new Error(xhr.responseText||('HTTP '+xhr.status)));
      }
    };
    xhr.onerror=()=>reject(new Error('网络错误'));
    xhr.send(file);
  });
}

async function startUpload(){
  if(!chosen.length)return;
  uploadBtn.disabled=true;
  progWrap.style.display='block';
  const total=chosen.reduce((a,f)=>a+f.size,0)||1;
  let done=0;
  try{
    for(let i=0;i<chosen.length;i++){
      const f=chosen[i];
      uploadStatus.textContent='正在上传 '+(i+1)+'/'+chosen.length+'：'+f.name;
      await uploadOne(f,total,done);
      done+=f.size;
    }
    progBar.style.width='100%';
    uploadStatus.textContent='✅ 已上传 '+chosen.length+' 个文件到 Mac';
    chosen=[];picker.value='';queueEl.innerHTML='';uploadBtn.style.display='none';
  }catch(e){
    uploadStatus.textContent='❌ 上传失败：'+(e.message||e);
  }finally{
    uploadBtn.disabled=false;
  }
}

async function loadList(){
  const box=document.getElementById('files');
  try{
    const r=await fetch('api/list',{cache:'no-store'});
    if(!r.ok)throw new Error('HTTP '+r.status);
    const j=await r.json();
    box.innerHTML='';
    if(!j.files||!j.files.length){
      const s=document.createElement('span');s.className='hint';
      s.textContent='Mac 端还没有添加文件。请在 Mac 窗口里点「添加文件…」。';
      box.append(s);return;
    }
    for(const f of j.files){
      const row=document.createElement('div');row.className='fitem';
      const a=document.createElement('a');a.className='nm dl';
      a.textContent=f.name;a.href='download?i='+f.index;
      const sz=document.createElement('span');sz.className='sz';sz.textContent=fmt(f.size);
      row.append(a,sz);box.append(row);
    }
  }catch(e){
    box.textContent='读取失败：'+e.message;
  }
}
loadList();
setInterval(loadList,3000);
</script>
</body>
</html>
"""#
}

// MARK: - Socket buffered reader

private final class HTTPConnection {
    let fd: Int32
    private var buffer = Data()

    init(fd: Int32) {
        self.fd = fd
    }

    private func fill() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let count = recv(fd, &chunk, chunk.count, 0)
        if count > 0 {
            buffer.append(contentsOf: chunk[0..<count])
            return true
        }
        return false
    }

    func readLine() -> String? {
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex...newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                return String(decoding: lineData, as: UTF8.self)
                    .trimmingCharacters(in: .newlines)
            }
            if buffer.count > 1_048_576 { return nil }
            if !fill() { return nil }
        }
    }

    func readBody(length: Int, writingTo handle: FileHandle) -> Bool {
        var remaining = length
        while remaining > 0 {
            if !buffer.isEmpty {
                let take = min(buffer.count, remaining)
                let piece = Data(buffer.prefix(take))
                buffer.removeFirst(take)
                do {
                    try handle.write(contentsOf: piece)
                } catch {
                    return false
                }
                remaining -= take
                continue
            }

            var chunk = [UInt8](repeating: 0, count: min(262_144, remaining))
            let count = recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { return false }
            do {
                try handle.write(contentsOf: Data(chunk[0..<count]))
            } catch {
                return false
            }
            remaining -= count
        }
        return true
    }
}

// MARK: - LAN addresses

func localIPv4Interfaces() -> [LocalIPv4Interface] {
    var results: [LocalIPv4Interface] = []
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }

    var pointer = list
    while let current = pointer {
        let interface = current.pointee
        pointer = interface.ifa_next

        guard let address = interface.ifa_addr,
              address.pointee.sa_family == UInt8(AF_INET) else { continue }

        let flags = Int32(interface.ifa_flags)
        guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

        let name = String(cString: interface.ifa_name)
        if name.hasPrefix("utun") || name.hasPrefix("awdl") || name.hasPrefix("llw") { continue }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let length = socklen_t(address.pointee.sa_len)
        guard getnameinfo(
            address,
            length,
            &host,
            socklen_t(host.count),
            nil,
            0,
            NI_NUMERICHOST
        ) == 0 else { continue }

        let hostString = String(cString: host)
        if hostString.hasPrefix("127.") || hostString.hasPrefix("169.254.") { continue }
        results.append(LocalIPv4Interface(name: name, address: hostString))
    }

    results.sort { left, right in
        let leftRank = left.name == "en0" ? 0 : (left.name.hasPrefix("en") ? 1 : 2)
        let rightRank = right.name == "en0" ? 0 : (right.name.hasPrefix("en") ? 1 : 2)
        if leftRank != rightRank { return leftRank < rightRank }
        return left.name < right.name
    }

    var seen = Set<String>()
    return results.filter { seen.insert($0.address).inserted }
}
