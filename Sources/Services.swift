import AppKit
import Foundation
import IOKit.pwr_mgt
import Security
import SystemConfiguration

typealias Packet = [String: Any]

enum AppEdition {
    static let trial = Bundle.main.bundleIdentifier == "app.messagebridge.mac.trial"
    static let name = trial ? "消息桥试用版" : "消息桥"
}

struct ClientID: Codable {
    let api_id: Int
    let api_hash: String
    var valid: Bool { api_id > 0 && api_id <= Int(Int32.max) && api_hash.range(of: "^[a-fA-F0-9]{32}$", options: .regularExpression) != nil }
    static func load() throws -> Self? {
        if let url = Bundle.main.url(forResource: "Application", withExtension: "json") {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
        guard !AppEdition.trial else { return nil }
        return try Vault.get("local-development", as: Self.self)
    }
}
struct Profile: Codable {
    let application: Int
    let userId: Int64
    let name: String
    let session: String
    var hook = ""
    var consent = false
    // Absent in 1.0.5 and earlier. The account's Keychain record owns the
    // selection. No Telegram address book or display names are persisted.
    static let favoriteLimit = 2000
    var favoriteIDs: [Int64]?

    var selectedIDs: Set<Int64> {
        guard let ids = favoriteIDs, ids.count <= Self.favoriteLimit,
              ids.allSatisfy({ $0 > 0 && $0 != userId }) else { return [] }
        return Set(ids)
    }
}

struct FavoriteContact: Identifiable, Equatable, Decodable {
    let id: Int64
    let name: String
}

// Contact names live only in memory for one open picker. A new query or
// account must never receive rows left over from a previous request.
struct ContactRequest {
    let token: Int
    let account: Int64
    private var rows: [Int64:FavoriteContact] = [:]
    init(token: Int, account: Int64) {
        self.token = token
        self.account = account
    }
    private struct Page: Decodable {
        let request_id: Int
        let user_id: Int64
        let items: [FavoriteContact]
        let done: Bool
    }
    enum Result { case waiting, failed, ready([FavoriteContact]) }
    mutating func receive(_ packet: Packet) -> Result {
        guard packet["request_id"] as? Int == token else { return .waiting }
        guard packet["event"] as? String == "contacts",
              let bytes = try? JSONSerialization.data(withJSONObject:packet),
              let page = try? JSONDecoder().decode(Page.self,from:bytes),
              page.request_id == token, page.user_id == account, page.items.count <= 48 else {
            return .failed
        }
        for item in page.items where item.id > 0 && item.id != account {
            rows[item.id] = item
        }
        guard page.done else { return .waiting }
        return .ready(rows.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        })
    }
}

enum Vault {
    static let service = AppEdition.trial ? "app.messagebridge.mac.trial.v1" : "app.messagebridge.mac.v1"
    private static func query(_ account: String) -> Packet {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }
    static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    static func get<T: Decodable>(_ account: String, as: T.Type) throws -> T? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let bytes = item as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(T.self, from: bytes)
    }
    static func put<T: Encodable>(_ value: T, account: String) throws {
        var q = query(account)
        let attrs = [kSecValueData as String: try JSONEncoder().encode(value)] as Packet
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(attrs) { _, new in new }
            q[kSecAttrLabel as String] = "消息桥 · " + (account.hasPrefix("profile-") ? "登录与推送" : "本机调试")
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            try check(SecItemAdd(q as CFDictionary, nil))
        } else { try check(status) }
    }
    static func delete(_ account: String) throws {
        let code = SecItemDelete(query(account) as CFDictionary)
        if code != errSecItemNotFound { try check(code) }
    }
}

enum ProxyMode: String, Codable, CaseIterable {
    case automatic = "跟随系统", socks5 = "SOCKS5", http = "HTTP", direct = "直连"
}
struct Route: Equatable {
    let kind: String
    let host: String
    let port: Int
    var packet: Packet { ["proxy_type": kind, "addr": host, "port": port] }
    var label: String { "\(kind.uppercased()) · \(host):\(port)" }
}

struct ProxySettings: Codable, Equatable {
    var mode: ProxyMode = .automatic
    var host = "127.0.0.1"
    var port = "7890"
    enum Issue: Error { case manual, unsupported }
    func resolve(_ supplied: Packet? = nil) throws -> Route? {
        if mode == .direct { return nil }
        if mode != .automatic {
            let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard h.range(of:"^[A-Za-z0-9._:-]+$",options:.regularExpression) != nil,
                  let n = Int(port), (1...65535).contains(n)
            else { throw Issue.manual }
            return Route(kind: mode == .socks5 ? "socks5" : "http", host: h, port: n)
        }
        let sys = supplied ?? (SCDynamicStoreCopyProxies(nil) as? Packet ?? [:])
        for spec in ["SOCKS", "HTTPS", "HTTP"] where (sys[spec+"Enable"] as? NSNumber)?.boolValue == true {
            guard let addr = sys[spec+"Proxy"] as? String, !addr.isEmpty,
                  let n = sys[spec+"Port"] as? Int, (1...65535).contains(n) else { throw Issue.unsupported }
            return Route(kind: spec == "SOCKS" ? "socks5" : "http", host: addr, port: n)
        }
        if ["ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"].contains(where: { (sys[$0] as? NSNumber)?.boolValue == true }) {
            throw Issue.unsupported
        }
        return nil // direct network path also covers TUN/VPN clients
    }
    var label: String {
        do { return try resolve()?.label ?? (mode == .direct ? "直接连接" : "跟随系统 · 无显式代理") }
        catch { return "请手动指定代理端口" }
    }
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "proxy") else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "proxy") }
}

func validWebhook(_ text: String) -> Bool {
    text.range(of:#"^https://qyapi\.weixin\.qq\.com/cgi-bin/webhook/send\?key=[A-Za-z0-9._~-]{1,512}\z"#,
               options: .regularExpression) != nil
}

final class PowerGuard {
    private var token: IOPMAssertionID = 0
    var active: Bool { token != 0 }
    func set(_ on: Bool) {
        if on && !active {
            var id: IOPMAssertionID = 0
            let code = IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "MessageBridge forwarding" as CFString, &id)
            if code == kIOReturnSuccess { token = id }
        } else if !on && active {
            IOPMAssertionRelease(token)
            token = 0
        }
    }
    deinit { set(false) }
}

struct Stats: Codable {
    var day = Calendar.current.startOfDay(for: Date())
    var success = 0
    var failure = 0
    var last: Date?
    mutating func rollover(_ now: Date = Date()) {
        if !Calendar.current.isDate(now, inSameDayAs: day) {
            day = Calendar.current.startOfDay(for: now)
            success = 0; failure = 0
        }
    }
    mutating func add(_ ok: Bool, now: Date = Date()) {
        rollover(now)
        if ok { success += 1; last = now } else { failure += 1 }
    }
    static func load() -> Stats {
        var value = UserDefaults.standard.data(forKey: "counters").flatMap { try? JSONDecoder().decode(Stats.self, from: $0) } ?? Stats()
        value.rollover()
        return value
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "counters") }
}

// Private stdio only. No port, process arguments, or temporary files for credentials.
final class Engine {
    static var binary: URL {
        #if arch(arm64)
        let cpu = "arm64"
        #else
        let cpu = "x86_64"
        #endif
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(cpu)/bridge")
    }
    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private(set) var stopped = false
    var running: Bool { child.isRunning }
    func start(_ initial: Packet, event: @escaping (Packet) -> Void, ended: @escaping () -> Void) throws {
        child.executableURL = Self.binary
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
                             "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        DispatchQueue.global(qos: .utility).async { [self] in
            var bytes = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { break }
                bytes.append(chunk)
                while let newline = bytes.firstIndex(of: 10) {
                    let line = bytes.prefix(upTo: newline)
                    if let packet = try? JSONSerialization.jsonObject(with: Data(line)) as? Packet {
                        DispatchQueue.main.async { event(packet) }
                    }
                    bytes.removeSubrange(...newline)
                }
                if bytes.count > 128 * 1024 { child.terminate(); break }
            }
            child.waitUntilExit()
            DispatchQueue.main.async { ended() }
        }
        try send(initial)
    }
    func send(_ packet: Packet) throws {
        guard running else { throw CocoaError(.fileWriteUnknown) }
        var bytes = try JSONSerialization.data(withJSONObject: packet)
        guard bytes.count < 60000 else { throw CocoaError(.fileWriteUnknown) }
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }
    func stop() {
        if stopped { return }
        stopped = true
        if running { try? send(["cmd": "stop"]) }
        try? input.fileHandleForWriting.close()
        DispatchQueue.global().asyncAfter(deadline: .now()+3) { [self] in
            if child.isRunning { child.terminate() }
        }
    }
}
