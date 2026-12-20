import Foundation
import Darwin

enum MihomoError: Error, Sendable {
    case unavailable, unsupported, changed
}

struct NodeSnapshot: Sendable {
    let group: String
    let selected: String
    let candidates: [String]
    fileprivate let port: Int
    fileprivate let original: String

    init(group: String, selected: String, candidates: [String], port: Int = 0, original: String? = nil) {
        self.group = group
        self.selected = selected
        self.candidates = candidates
        self.port = port
        self.original = original ?? selected
    }

    // Preserve the initial choice across multiple trials, including a nested policy.
    func replacingSelection(_ name: String) -> Self {
        Self(group: group, selected: name, candidates: candidates, port: port, original: original)
    }
}

struct NodeCandidate: Sendable {
    let name: String
    let ms: Int
}

struct Mihomo: Sendable {
    // A non-nil body denotes a PUT. Tests inject a local, in-memory controller.
    typealias Request = @Sendable (String, Data?) async throws -> Data
    private let request: Request

    init() {
        request = { path, body in try await VergeSocket().request(path, body) }
    }
    init(request: @escaping Request) { self.request = request }

    private struct Config: Decodable {
        let mode: String
        let port: Int
        enum CodingKeys: String, CodingKey { case mode, port = "mixed-port" }
    }
    private struct Rules: Decodable {
        struct Rule: Decodable { let type: String; let proxy: String? }
        let rules: [Rule]
    }
    private struct Delay: Decodable { let delay: Int }
    private struct Proxies: Decodable {
        struct Proxy: Decodable {
            let type: String
            let now: String?
            let all: [String]?
            let alive: Bool?
            let history: [Delay]?

            var eligible: Bool {
                guard all == nil, now == nil, alive != false else { return false }
                switch type.lowercased().replacingOccurrences(of: "-", with: "") {
                case "", "direct", "reject", "rejectdrop", "pass", "compatible", "dns", "global",
                     "selector", "relay", "fallback", "urltest", "loadbalance", "smart":
                    return false
                default:
                    if let ms = history?.last?.delay { return (1..<65535).contains(ms) }
                    return true
                }
            }
        }
        let proxies: [String: Proxy]
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        try Task.checkCancellation()
        let data = try await request(path, nil)
        try Task.checkCancellation()
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw MihomoError.unavailable }
        return value
    }

    private static func component(_ name: String) -> String? {
        guard !name.isEmpty, name.utf8.count <= 1024, name != ".", name != "..",
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
    }

    private func read(port: Int, replacing old: NodeSnapshot? = nil) async throws -> (NodeSnapshot, [String]) {
        let config = try await get("/configs", as: Config.self)
        guard (1...65535).contains(port), config.port == port, config.mode.lowercased() == "rule"
        else { throw MihomoError.unsupported }
        let rules = try await get("/rules", as: Rules.self)
        guard let last = rules.rules.last, last.type.lowercased() == "match",
              let group = last.proxy, Self.component(group) != nil else { throw MihomoError.unsupported }
        if let old, old.group != group { throw MihomoError.changed }
        let nodes = try await get("/proxies", as: Proxies.self).proxies
        guard let selector = nodes[group], selector.type.lowercased() == "selector",
              let members = selector.all, let selected = selector.now, members.contains(selected)
        else { throw MihomoError.unsupported }
        if let old, old.selected != selected { throw MihomoError.changed }

        var seen: Set<String> = [selected, group]
        var choices: [(String, Int)] = []
        for name in members where seen.insert(name).inserted {
            guard Self.component(name) != nil, let node = nodes[name], node.eligible else { continue }
            choices.append((name, node.history?.last?.delay ?? Int.max))
        }
        // Stable sort keeps the configuration's own order among unmeasured peers.
        let names = choices.sorted { $0.1 < $1.1 }.map { $0.0 }
        return (NodeSnapshot(group: group, selected: selected, candidates: names, port: port), members)
    }

    func snapshot(port: Int) async throws -> NodeSnapshot {
        try await read(port: port).0
    }

    func select(_ name: String, replacing snapshot: NodeSnapshot) async throws {
        let (current, members) = try await read(port: snapshot.port, replacing: snapshot)
        guard name != current.selected, let group = Self.component(current.group),
              name == snapshot.original || snapshot.candidates.contains(name)
        else { throw MihomoError.changed }
        guard members.contains(name), name == snapshot.original || current.candidates.contains(name)
        else { throw MihomoError.unavailable }
        let body = try JSONEncoder().encode(["name": name])
        try Task.checkCancellation()
        _ = try await request("/proxies/" + group, body)
    }

    private func measure(_ name: String) async -> NodeCandidate? {
        guard let node = Self.component(name), !Task.isCancelled else { return nil }
        let path = "/proxies/" + node + "/delay?url=https%3A%2F%2Ftelegram.org%2F&timeout=4000"
        guard let result = try? await get(path, as: Delay.self), (1...4000).contains(result.delay)
        else { return nil }
        return NodeCandidate(name: name, ms: result.delay)
    }

    func testBatch(_ names: [String]) async -> [NodeCandidate] {
        var seen = Set<String>()
        var batch: [String] = []
        for name in names where Self.component(name) != nil && seen.insert(name).inserted {
            batch.append(name)
            if batch.count == 12 { break }
        }
        var queue = batch.makeIterator()
        return await withTaskGroup(of: NodeCandidate?.self) { group in
            var tested: [NodeCandidate] = []
            for _ in 0..<4 {
                guard !Task.isCancelled, let name = queue.next() else { break }
                group.addTask { await measure(name) }
            }
            while let result = await group.next() {
                if Task.isCancelled { group.cancelAll(); return [] }
                if let result { tested.append(result) }
                if let name = queue.next() { group.addTask { await measure(name) } }
            }
            return tested.sorted { ($0.ms, $0.name) < ($1.ms, $1.name) }
        }
    }
}

// No TCP fallback. Only connect to a Verge Unix socket owned by this user or root.
// A separate instance owns the cancellation state of each in-flight HTTP request.
private final class VergeSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func request(_ path: String, _ body: Data?) async throws -> Data {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try self.exchange(path, body) })
                }
            }
        } onCancel: {
            self.lock.withLock { self.cancelled = true }
        }
    }

    private func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    private func socketPath() throws -> String {
        let file = NSHomeDirectory() + "/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml"
        let fd = open(file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw MihomoError.unavailable }
        guard let stream = fdopen(fd, "r") else { close(fd); throw MihomoError.unavailable }
        defer { fclose(stream) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o022 == 0 else { throw MihomoError.unsupported }
        // Only extract the top-level controller path. Ignore other settings.
        let key = "external-controller-unix:"
        var line = [CChar](repeating: 0, count: 4096)
        var start = true
        for _ in 0..<2048 {
            guard fgets(&line, Int32(line.count), stream) != nil else { break }
            let begins = start
            start = strchr(line, 10) != nil
            guard begins, strncmp(line, key, key.utf8.count) == 0 else { continue }
            let path = String(cString: line).dropFirst(key.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard (path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/")),
                  !path.contains("/../"), path.lowercased().contains("verge"), path.hasSuffix(".sock"),
                  lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK,
                  info.st_uid == getuid() || info.st_uid == 0 else { throw MihomoError.unavailable }
            return path
        }
        throw MihomoError.unsupported
    }

    private func exchange(_ path: String, _ body: Data?) throws -> Data {
        try check()
        let timeout: TimeInterval = path.contains("/delay?") ? 5.5 : 3
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let bytes = try socketPath().utf8CString
        var address = sockaddr_un()
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw MihomoError.unsupported }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            bytes.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MihomoError.unavailable }
        defer { close(fd) }
        var yes: Int32 = 1
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0
        else { throw MihomoError.unavailable }

        func ready(_ events: Int32) throws {
            var item = pollfd(fd: fd, events: Int16(events), revents: 0)
            while ProcessInfo.processInfo.systemUptime < deadline {
                try check()
                let n = poll(&item, 1, 60)
                if n > 0 { try check(); return }
                if n < 0 && errno != EINTR { break }
            }
            throw MihomoError.unavailable
        }

        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connected != 0 {
            guard errno == EINPROGRESS else { throw MihomoError.unavailable }
            try ready(POLLOUT)
        }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() || uid == 0 else { throw MihomoError.unavailable }

        // HTTP/1.0 close-delimited responses avoid a chunked transfer on the Go server.
        let verb = body == nil ? "GET" : "PUT"
        var head = "\(verb) \(path) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n"
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        var request = Data((head + "\r\n").utf8)
        if let body { request.append(body) }
        try request.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                try ready(POLLOUT)
                let n = Darwin.send(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard n > 0 else { throw MihomoError.unavailable }
                offset += n
            }
        }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            try ready(POLLIN)
            let n = recv(fd, &buffer, buffer.count, 0)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            guard n >= 0, response.count + n <= 16 * 1024 * 1024 else { throw MihomoError.unavailable }
            if n == 0 { break }
            response.append(buffer, count: n)
        }
        guard let split = response.range(of: Data("\r\n\r\n".utf8)),
              let header = String(data: response[..<split.lowerBound], encoding: .utf8),
              let status = header.split(separator: " ", maxSplits: 2).dropFirst().first,
              status == "200" || (body != nil && status == "204")
        else { throw MihomoError.unavailable }
        return response.subdata(in: split.upperBound..<response.endIndex)
    }
}
