import AppKit
import SwiftUI
import Network

protocol ProxyControl: Sendable {
    func snapshot(port:Int) async throws -> NodeSnapshot
    func testBatch(_ names:[String]) async -> [NodeCandidate]
    func select(_ name:String, replacing snapshot:NodeSnapshot) async throws
}
extension Mihomo: ProxyControl {}

// The model, engine callbacks, timer, and continuation after each socket request
// all run on the main thread. A new epoch invalidates every outstanding request.
final class ConnectionGuard: ObservableObject {
    @Published private(set) var nodeName = "未识别"
    @Published private(set) var latencyMS: Int?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var status = ""
    @Published private(set) var severity = 0 { didSet { if oldValue != severity { menuChanged?() } } }
    @Published private(set) var notificationDenied = false
    @Published var autoSwitch = false {
        didSet {
            save()
            guard active, oldValue != autoSwitch else { return }
            if !autoSwitch {
                cancelRound()
                if downSince != nil { status = "正在重连，已关闭自动切换" }
            } else { nextRound = 0 }
        }
    }
    @Published var macAlerts = true {
        didSet {
            save()
            if !binding && live { alerts.configure(macAlerts) }
        }
    }
    @Published var groupAlerts = false {
        didSet { save(); if !groupAlerts { alerts.cancel() } }
    }
    @Published var threshold = 30 { didSet { save() } }

    var menuChanged: (() -> Void)?
    var log: ((BridgeEntry.Kind,Packet) -> Void)?
    var restart: (() -> Void)?
    var pause: (() -> Void)?
    var offlineState: (() -> Void)?
    var noticeObserver: ((GuardNotice,Bool,Bool) -> Void)?
    let alerts = GuardAlerts()
    private let client: ProxyControl
    private let defaults: UserDefaults
    private let now: () -> TimeInterval
    private let live: Bool
    private var binding = false
    private var preferenceKey: String?
    private var address = ""
    private var active = false
    private var pathMonitor: NWPathMonitor?
    private var timer: Timer?
    private var port: Int?
    private var lastSignal: TimeInterval = 0
    private var downSince: TimeInterval?
    private var warned = false
    private var unreachable = false
    private var manual = false
    private var needsSummary = false
    private var deliveryProblem = false
    private var suspended: String?
    private var skipChecksUntil: TimeInterval = 0
    private var nextRound: TimeInterval = 0
    private var nextLookup: TimeInterval = 0
    private var seen: NodeSnapshot?
    private var group: String?
    private var original: NodeSnapshot?
    private var switched = false
    private var paused = false
    private var failedAttempt = false
    private var verifying = false
    private var round: Task<Void,Never>?
    private var lookup: Task<Void,Never>?
    private var epoch: UInt64 = 0
    private var cursor = 0

    init(client: ProxyControl = Mihomo(), defaults: UserDefaults = .standard,
         live: Bool = true, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.client = client
        self.defaults = defaults
        self.live = live
        self.now = now
        alerts.denied = { [weak self] in self?.notificationDenied = $0 }
        alerts.result = { [weak self] ok in
            guard let self else { return }
            self.log?(ok ? .noticeSent : .noticeFailed, [:])
            if !ok && self.warned { self.needsSummary = true }
        }
    }

    func bind(scope: String) {
        binding = true
        preferenceKey = "protection.v1." + scope
        let saved = defaults.dictionary(forKey:preferenceKey!) ?? [:]
        // One-shot migration written only on the owner's Mac. Never packaged.
        let optedIn = defaults.bool(forKey:"protection103.localOnce")
        if optedIn { defaults.removeObject(forKey:"protection103.localOnce") }
        autoSwitch = saved["auto"] as? Bool ?? optedIn
        groupAlerts = saved["group"] as? Bool ?? optedIn
        macAlerts = saved["mac"] as? Bool ?? true
        let value = saved["threshold"] as? Int ?? 30
        threshold = [15,30,60,120].contains(value) ? value : 30
        binding = false
        save()
        if live { alerts.configure(macAlerts) }
    }
    private func save() {
        guard let key = preferenceKey, !binding else { return }
        defaults.set(["auto":autoSwitch,"mac":macAlerts,"group":groupAlerts,"threshold":threshold], forKey:key)
    }
    func forget() {
        if let key = preferenceKey { defaults.removeObject(forKey:key) }
        preferenceKey = nil
    }
    func openNotificationSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
    func refreshNotifications() {
        if live && preferenceKey != nil { alerts.configure(macAlerts, request:false) }
    }
    private func announce(_ kind: GuardNotice.Kind, seconds: Int = 0, group: Bool = true) {
        let missing = autoSwitch && !unreachable && (port == nil || nodeName == "未识别")
        let notice = GuardNotice(kind:kind, duration:max(0,seconds), ms:latencyMS, switched:switched,
                                 auto:autoSwitch && port != nil && !manual && !unreachable && !missing,
                                 missingController:missing)
        let sendGroup = group && groupAlerts && !unreachable && validWebhook(address)
        noticeObserver?(notice,macAlerts,sendGroup)
        if live { alerts.send(notice,mac:macAlerts,webhook:sendGroup ? address : nil) }
    }

    func begin(route: Route?, webhook: String) {
        let local = route.flatMap { ["127.0.0.1","localhost","::1"].contains($0.host.lowercased()) ? $0.port : nil }
        if active && address == webhook && local == port { return }
        stop()
        active = true
        address = webhook
        port = local
        lastSignal = now()
        if live {
            let monitor = NWPathMonitor()
            pathMonitor = monitor
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                guard let self, self.pathMonitor === monitor, self.active else { return }
                self.network(available:path.status == .satisfied)
            }
            monitor.start(queue:.main)
            let t = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t,forMode:.common)
            timer = t
        }
        tick()
    }

    func stop() {
        active = false
        pathMonitor?.cancel(); pathMonitor = nil
        timer?.invalidate(); timer = nil
        cancelRound()
        alerts.cancel()
        address = ""; port = nil; lastCheck = nil; latencyMS = nil
        status = ""; severity = 0; nodeName = "未识别"
        seen = nil; group = nil; original = nil; downSince = nil
        unreachable = false; manual = false; warned = false; needsSummary = false
        suspended = nil; deliveryProblem = false; switched = false
        nextRound = 0; nextLookup = 0; skipChecksUntil = 0; cursor = 0
    }

    func network(available:Bool) {
        guard active, unreachable == available else { return }
        unreachable = !available
        if !available {
            cancelRound()
            lost()
            status = "电脑网络不可用，等待网络恢复"
        } else if downSince != nil && suspended == nil {
            status = "网络已恢复，正在验证 Telegram"
            nextRound = now()+15
            restart?()
        }
    }

    func healthy(_ packet: Packet) {
        guard active, !paused else { return }
        unreachable = false
        lastSignal = now()
        lastCheck = Date()
        if let ms = packet["ms"] as? Int, (0...60000).contains(ms) { latencyMS = ms }
        suspended = nil; skipChecksUntil = 0
        if let start = downSince {
            let duration = Int(max(0,now()-start))
            if switched { log?(.switchOK,[:]) }
            log?(.restored,["seconds":duration])
            if warned { announce(needsSummary ? .summary : .up,seconds:duration) }
            cancelRound()
            nextLookup = 0
        }
        downSince = nil; warned = false; needsSummary = false; switched = false
        manual = false; original = nil; nextRound = 0; cursor = 0
        status = ""; severity = 0
    }

    func lost() {
        guard active else { return }
        suspended = nil
        lastSignal = now()
        if verifying { failedAttempt = true }
        if downSince == nil {
            downSince = lastSignal
            status = "连接中断，正在尝试原节点"
            severity = 1; latencyMS = nil
            log?(.disconnected,[:])
            offlineState?()
        }
    }

    func retry(reason: String, seconds: Int) {
        guard active else { return }
        lastSignal = now()
        skipChecksUntil = lastSignal + Double(max(0,seconds))
        if reason == "network" || reason == "proxy" {
            lost()
            return
        }
        // A valid server response (including an RPC limit) is never evidence
        // that changing a shared proxy will fix the problem.
        let kind: GuardNotice.Kind = reason == "flood" ? .flood : .service
        let first = suspended != reason
        suspended = reason
        cancelRound()
        latencyMS = nil; severity = 2
        status = reason == "flood" ? "Telegram 限流，等待 \(seconds) 秒" :
            (reason == "auth" ? "正在重新核验 Telegram 会话" : "服务异常，已暂停切换节点")
        if first { announce(kind) }
    }

    func terminal(auth:Bool) {
        guard active else { return }
        let hook = address
        stop()
        address = hook
        announce(auth ? .auth : .service)
        address = ""
    }

    func delivery(_ packet:Packet) {
        guard active else { return }
        if packet["ok"] as? Bool == true { deliveryProblem = false; return }
        guard !deliveryProblem else { return }
        let reason = packet["reason"] as? String ?? ""
        if ["http","timeout","tls","dns","wecomNetwork","wecom","response","rate","rejected","webhook"].contains(reason) {
            deliveryProblem = true
            announce(.webhook,group:false)
        } else if reason == "flood" {
            deliveryProblem = true
            announce(.flood)
        }
    }

    func tick() {
        guard active else { return }
        let stamp = now()
        if !paused && !unreachable && stamp > max(lastSignal,skipChecksUntil)+27 {
            lastSignal = stamp
            if suspended == nil { lost() }
            restart?()
        }
        if port != nil && stamp >= nextLookup && lookup == nil && !paused {
            refreshNode()
        }
        guard let start = downSince, suspended == nil, stamp-start >= Double(threshold) else { return }
        if !warned {
            warned = true; needsSummary = unreachable
            announce(.down,seconds:Int(stamp-start))
        }
        guard !unreachable else { severity = 2; return }
        guard autoSwitch, !manual else {
            severity = 2
            if !manual { status = "正在重连，自动切换已关闭" }
            return
        }
        guard let port else {
            severity = 2; status = "请打开 Clash Verge 并使用本机代理端口"
            return
        }
        guard stamp >= nextRound, round == nil else { return }
        let id = epoch
        round = Task { @MainActor [weak self] in
            guard let self, self.epoch == id, !Task.isCancelled else { return }
            await self.tryNodes(port:port)
            if self.epoch == id { self.round = nil }
        }
    }

    private func cancelRound() {
        epoch &+= 1
        round?.cancel(); round = nil
        lookup?.cancel(); lookup = nil
        verifying = false; failedAttempt = false
        if paused {
            paused = false
            if active { restart?() }
        }
    }

    private func manualChange(_ actual: NodeSnapshot?) {
        cancelRound()
        manual = true; original = nil; switched = false
        if let actual { seen = actual; nodeName = actual.selected }
        severity = 1; status = "节点选择已更改，正在使用你的选择重连"
        log?(.switchManual,[:])
        restart?()
    }

    private func refreshNode() {
        guard let port else { return }
        nextLookup = now() + (downSince == nil ? 12 : 2)
        let id = epoch
        lookup = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.epoch == id { self.lookup = nil } }
            do {
                let snapshot = try await self.client.snapshot(port:port)
                guard self.epoch == id, !Task.isCancelled, !self.paused else { return }
                if let old = self.seen, self.downSince != nil,
                   old.group != snapshot.group || old.selected != snapshot.selected {
                    self.manualChange(snapshot)
                    return
                }
                if self.group == nil { self.group = snapshot.group }
                self.nodeName = snapshot.selected
                self.seen = snapshot
            } catch {
                if self.epoch == id && !Task.isCancelled { self.nodeName = "未识别" }
            }
        }
    }

    // Pause the old session before writing, so its last heartbeat cannot
    // confirm a different route. The worker's online event verifies get_me.
    @MainActor
    private func choose(_ name: String, from before: NodeSnapshot, restoring: Bool) async throws {
        try Task.checkCancellation()
        paused = true
        lookup?.cancel()
        pause?()
        do {
            try await client.select(name,replacing:before)
            try Task.checkCancellation()
        } catch {
            if !Task.isCancelled {
                paused = false
                if case MihomoError.changed = error { manualChange(nil) }
                else { restart?() }
            }
            throw error
        }
        seen = before.replacingSelection(name)
        nodeName = name
        paused = false
        switched = !restoring
        verifying = !restoring
        failedAttempt = false
        lastSignal = now()
        nextLookup = 0
        if restoring {
            original = nil
            log?(.rollback,[:])
        } else {
            status = "已切换候选节点，正在验证 Telegram"
            log?(.switchTrial,[:])
        }
        restart?()
    }

    @MainActor
    private func tryNodes(port:Int) async {
        var attempts = 0
        do {
            var source = try await client.snapshot(port:port)
            try Task.checkCancellation()
            if let old = seen, old.group != source.group || old.selected != source.selected {
                manualChange(source); return
            }
            if let group, group != source.group { manualChange(source); return }
            group = source.group
            if switched, let prior = original {
                // A previous round lost contact with the controller during a trial.
                try await choose(prior.selected,from:prior.replacingSelection(source.selected),restoring:true)
                try Task.checkCancellation()
                source = try await client.snapshot(port:port)
                try Task.checkCancellation()
            }
            original = source
            seen = source
            nodeName = source.selected
            severity = 1
            let names = source.candidates
            let offset = names.isEmpty ? 0 : cursor % names.count
            let ordered = Array(names.dropFirst(offset)) + Array(names.prefix(offset))
            var index = 0
            while index < ordered.count && attempts < 3 {
                try Task.checkCancellation()
                let batch = Array(ordered[index...].prefix(12))
                index += batch.count
                cursor = (offset+index) % names.count
                status = "正在测试备用节点 · \(index) / \(ordered.count)"
                let candidates = await client.testBatch(batch)
                try Task.checkCancellation()
                log?(.speedTest,["number":candidates.count])
                for candidate in candidates where attempts < 3 {
                    try Task.checkCancellation()
                    guard let current = seen else { throw MihomoError.unavailable }
                    attempts += 1
                    try await choose(candidate.name,from:current,restoring:false)
                    try Task.checkCancellation()
                    // A successful get_me cancels the round in healthy(). A
                    // structured network error ends this trial early.
                    let deadline = now()+20
                    while !failedAttempt && now() < deadline {
                        try await Task.sleep(nanoseconds:200_000_000)
                    }
                    try Task.checkCancellation()
                    verifying = false
                    log?(.switchFailed,[:])
                }
            }
            if switched, let current = seen {
                try await choose(source.selected,from:source.replacingSelection(current.selected),restoring:true)
                try Task.checkCancellation()
            }
            status = attempts == 0 ? "没有可用节点，60 秒后重新检测" : "已恢复原选择，60 秒后重新检测"
            log?(.noNodes,[:])
        } catch {
            guard !Task.isCancelled else { return }
            if switched, let current = seen, let prior = original {
                do {
                    try await choose(prior.selected,from:prior.replacingSelection(current.selected),restoring:true)
                } catch {
                    guard !Task.isCancelled else { return }
                    log?(.rollbackFailed,[:])
                }
            }
            guard !Task.isCancelled else { return }
            status = switched ? "未能恢复原节点，请检查 Clash Verge" : "请打开 Clash Verge 并核对规则模式和端口"
            log?(.controllerUnavailable,[:])
        }
        severity = 2
        nextRound = now()+60
    }
}
