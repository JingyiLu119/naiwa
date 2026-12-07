import Foundation
import CryptoKit
import Darwin

private let chunkSize = 393_216
private let indexLimit = 2 * 1024 * 1024
private let payloadLimit = 64 * 1024 * 1024 + 28

private struct RelayError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func hexID(_ value: String) -> Bool {
    value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

private func limitedFile(_ url: URL, _ limit: Int) throws -> Data {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_size > 0,
          info.st_size <= Int64(limit), let data = try file.read(upToCount: limit + 1),
          data.count == Int(info.st_size) else { throw RelayError("文件不完整或超出大小限制。") }
    return data
}

// Create with 0600 before writing even the first byte of private pairing data.
private func privateWrite(_ bytes: Data, to target: URL) throws {
    let stage = target.deletingLastPathComponent().appendingPathComponent(".relay-" + UUID().uuidString)
    let fd = open(stage.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close(); unlink(stage.path) }
    try file.write(contentsOf: bytes)
    try file.synchronize()
    guard rename(stage.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

private struct Pair: Codable, Equatable {
    let format: String
    let repository: String
    let channel: String
    let key: Data

    static func read(_ url: URL) throws -> Pair {
        let pair = try JSONDecoder().decode(Pair.self, from: limitedFile(url, 8192))
        let components = pair.repository.components(separatedBy: "/")
        let permitted = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._-")
        guard pair.format == "naiwa.pair.v1", pair.key.count == 32, hexID(pair.channel), components.count == 2,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 100 &&
                  $0.unicodeScalars.allSatisfy(permitted.contains) }) else {
            throw RelayError("请打开有效的奶蛙衣橱配对文件。")
        }
        return pair
    }

    func ledger(in root: URL) -> URL {
        var identity = Data((repository.lowercased() + "/" + channel + "/").utf8)
        identity.append(key)
        let hash = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(".relay-seen-" + hash + ".json")
    }

    func decrypt(_ bytes: Data, name: String) throws -> Data {
        let aad = Data(("naiwa-sync-v1/" + channel + "/" + name).utf8)
        let box = try AES.GCM.SealedBox(combined: bytes)
        return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }
}

private struct Item: Decodable {
    let id: String
    let bytes: Int
    let parts: Int
}

private struct Index: Decodable {
    let format: String
    let items: [Item]

    func validate() throws {
        var ids: Set<String> = []
        guard format == "naiwa.index.v1", items.count <= 10_000,
              items.allSatisfy({ item in
                  hexID(item.id) && ids.insert(item.id).inserted &&
                  (29...payloadLimit).contains(item.bytes) && item.parts == (item.bytes + chunkSize - 1) / chunkSize
              }) else { throw RelayError("收件清单格式错误。") }
    }
}

// Delegate callbacks are serialized by URLSession. Stop the body at the configured
// cap even when the response has no Content-Length. Never follow redirects.
private final class LimitedGET: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let limit: Int
    let done = DispatchSemaphore(value: 0)
    var bytes = Data()
    var failure: Error?
    var status = 0

    init(limit: Int) { self.limit = limit }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, response.expectedContentLength <= Int64(limit) else {
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= limit - bytes.count else {
            failure = RelayError("收件文件过大。")
            dataTask.cancel()
            return
        }
        bytes.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        failure = failure ?? error
        done.signal()
    }

    func read(_ url: URL, missingOK: Bool) throws -> Data? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        // Called only on a background queue.
        session.dataTask(with: url).resume()
        done.wait()
        if status == 404 && missingOK { return nil }
        guard status == 200 else { throw RelayError(status == 0 ? "网络暂不可用。" : "收件服务返回 HTTP \(status)。") }
        if let failure = failure { throw failure }
        return bytes
    }
}

private struct Inbox {
    let base: URL
    let pair: Pair
    let fixture: Bool

    init(_ pair: Pair, fixtureRoot: URL?) {
        self.pair = pair
        fixture = fixtureRoot != nil
        let repository = URL(string: "https://raw.githubusercontent.com")!
            .appendingPathComponent(pair.repository).appendingPathComponent("naiwa-inbox")
        base = (fixtureRoot ?? repository).appendingPathComponent("inbox").appendingPathComponent(pair.channel)
    }

    func read(_ path: String, limit: Int, optional: Bool = false) throws -> Data? {
        let url = base.appendingPathComponent(path)
        if fixture {
            do { return try limitedFile(url, limit) }
            catch let error as POSIXError where optional && error.code == .ENOENT { return nil }
        }
        return try LimitedGET(limit: limit).read(url, missingOK: optional)
    }

    func items() throws -> [Item] {
        guard let bytes = try read("index.bin", limit: indexLimit, optional: true) else { return [] }
        let index = try JSONDecoder().decode(Index.self, from: pair.decrypt(bytes, name: "index"))
        try index.validate()
        return index.items
    }

    func unpack(_ item: Item, stillPaired: () -> Bool) throws -> Data {
        var combined = Data()
        combined.reserveCapacity(item.bytes)
        for number in 0..<item.parts {
            guard stillPaired() else { throw RelayError("配对已更改。") }
            let size = min(chunkSize, item.bytes - combined.count)
            let path = item.id + "/" + String(format: "%04d.bin", number)
            guard let chunk = try read(path, limit: size), chunk.count == size
            else { throw RelayError("收件文件暂未完整。") }
            combined.append(chunk)
        }
        return try pair.decrypt(combined, name: item.id)
    }
}

@objc(NaiwaRelay) public final class NaiwaRelay: NSObject {
    // State and wardrobe import are serialized on AppKit's main thread.
    private let root: URL
    private let fixtureRoot: URL?
    private let receive: (Data, String) -> Bool
    private var pair: Pair?
    private var seen: Set<String> = []
    private var generation = UUID()
    private var busy = false
    @objc public private(set) var status = "尚未配对"
    @objc public var connected: Bool { pair != nil }
    private var pairFile: URL { root.appendingPathComponent(".relay-pair.json") }

    @objc(initWithRoot:fixtureRoot:receive:)
    public init(root: URL, fixtureRoot: URL?, receive: @escaping (Data, String) -> Bool) {
        self.root = root
        self.fixtureRoot = fixtureRoot
        self.receive = receive
        super.init()
        if FileManager.default.fileExists(atPath: pairFile.path) {
            do { try select(Pair.read(pairFile), persist: false) }
            catch { status = "配对资料无法读取，请重新连接。" }
        }
    }

    private func select(_ incoming: Pair, persist: Bool) throws {
        if incoming == pair { return }
        let ledger = incoming.ledger(in: root)
        var history: Set<String> = []
        if FileManager.default.fileExists(atPath: ledger.path) {
            history = try JSONDecoder().decode(Set<String>.self, from: limitedFile(ledger, 4 * 1024 * 1024))
        }
        if persist { try privateWrite(JSONEncoder().encode(incoming), to: pairFile) }
        generation = UUID()
        pair = incoming
        seen = history
        busy = false
        status = "已连接，等候穿搭"
    }

    @objc(openPair:error:) public func openPair(_ url: URL) throws {
        try select(Pair.read(url), persist: true)
        poll()
    }

    @objc(disconnectWithError:) public func disconnect() throws {
        if FileManager.default.fileExists(atPath: pairFile.path) { try FileManager.default.removeItem(at: pairFile) }
        generation = UUID()
        pair = nil
        busy = false
        seen.removeAll()
        status = "已断开同步"
    }

    @objc public func poll() {
        guard let pair = pair, !busy else { return }
        let epoch = generation
        let known = seen
        let inbox = Inbox(pair, fixtureRoot: fixtureRoot)
        busy = true
        status = "正在检查新穿搭…"
        DispatchQueue.global(qos: .utility).async {
            let current = { DispatchQueue.main.sync { self.generation == epoch } }
            var outcome = "已连接，等候穿搭"
            do {
                for item in try inbox.items() where !known.contains(item.id) {
                    try autoreleasepool {
                        let document = try inbox.unpack(item, stillPaired: current)
                        try DispatchQueue.main.sync {
                            guard self.generation == epoch else { throw RelayError("配对已更改。") }
                            guard self.receive(document, item.id) else { throw RelayError("无法将穿搭存入衣橱。") }
                            var saved = self.seen
                            saved.insert(item.id)
                            try privateWrite(JSONEncoder().encode(saved), to: pair.ledger(in: self.root))
                            self.seen = saved
                        }
                    }
                }
            } catch {
                outcome = "同步未完成，稍后重试"
                let diagnostic = "奶蛙衣橱同步：" + error.localizedDescription + "\n"
                FileHandle.standardError.write(Data(diagnostic.utf8))
            }
            let finalStatus = outcome
            DispatchQueue.main.async {
                guard self.generation == epoch else { return }
                self.status = finalStatus
                self.busy = false
            }
        }
    }
}
