import Foundation

// All proxy operations, time, network path changes and notifications are synthetic.
// A suspended batch models a controller that returns after the user stopped a run.
@MainActor
private final class GuardProxyStub: ProxyControl {
    var selected = "synthetic-original"
    var batches: [[String]] = []
    var changes: [String] = []
    var snapshots = 0
    var holdBatch = false
    var missing = false
    var noResults = false
    private var held: CheckedContinuation<Void, Never>?
    var awaitingRelease: Bool { held != nil }

    func snapshot(port: Int) async throws -> NodeSnapshot {
        precondition(port == 17890)
        snapshots += 1
        if missing { throw MihomoError.unavailable }
        let names = (1...19).map { "synthetic-trial-\($0)" }
        return NodeSnapshot(group:"synthetic-group", selected:selected, candidates:names)
    }
    func testBatch(_ names: [String]) async -> [NodeCandidate] {
        batches.append(names)
        if noResults { return [] }
        if holdBatch { await withCheckedContinuation { held = $0 } }
        // The last candidate in the original group is the fastest in this batch.
        return names.reversed().enumerated().map { NodeCandidate(name:$0.element, ms:12+$0.offset) }
    }
    func release() {
        holdBatch = false
        held?.resume()
        held = nil
    }
    func select(_ name: String, replacing snapshot: NodeSnapshot) async throws {
        guard snapshot.selected == selected else { throw MihomoError.changed }
        changes.append(name)
        selected = name
    }
}

private final class GuardClock { var seconds: TimeInterval = 1_000 }

@MainActor
private final class GuardScenario {
    enum Check { case pending, pass, fail }
    let clock: GuardClock
    let proxy: GuardProxyStub
    let monitor: ConnectionGuard
    var check = Check.pending
    var pauses = 0
    var restarts = 0
    var notices: [(event:GuardNotice, mac:Bool, group:Bool)] = []
    var kinds: [GuardNotice.Kind] { notices.map { $0.event.kind } }
    var logs: [BridgeEntry.Kind] = []

    init(_ suite: UserDefaults) {
        let client = GuardProxyStub()
        let time = GuardClock()
        proxy = client
        clock = time
        monitor = ConnectionGuard(client:client, defaults:suite, live:false, now:{ time.seconds })
        monitor.bind(scope:UUID().uuidString)
        monitor.groupAlerts = true
        monitor.noticeObserver = { [weak self] event, mac, group in
            precondition(!event.body.contains("synthetic-") && !event.body.contains("testing-only"))
            self?.notices.append((event, mac, group))
        }
        monitor.log = { [weak self] kind, _ in self?.logs.append(kind) }
        monitor.pause = { [weak self] in self?.pauses += 1 }
        monitor.restart = { [weak self] in
            guard let self else { return }
            self.restarts += 1
            switch self.check {
            case .pending: break
            case .pass: self.monitor.healthy(["ms":44])
            case .fail: self.monitor.lost()
            }
        }
    }

    func begin(switching: Bool = true, host: String = "127.0.0.1") async throws {
        monitor.autoSwitch = switching
        monitor.begin(route:Route(kind:"socks5",host:host,port:17890),
                      webhook:"https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=testing-only")
        if host == "127.0.0.1" {
            try await wait("initial node lookup") { self.monitor.nodeName == self.proxy.selected }
        }
        monitor.healthy(["ms":37])
    }
    func tick(_ seconds: TimeInterval) {
        clock.seconds += seconds
        monitor.tick()
    }
    func disconnect() {
        // This event already schedules an engine retry. Isolate proxy verification
        // from the separate watchdog for a completely unresponsive engine.
        monitor.retry(reason:"network",seconds:120)
    }
    func wait(_ operation: String, until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds:10_000_000)
        }
        throw NSError(domain:"OfflineGuardTests",code:1,
                      userInfo:[NSLocalizedDescriptionKey:"Timed out waiting for " + operation])
    }
}

@MainActor
func testProtection() async throws {
    let suiteName = "MessageBridgeProtectionTest." + UUID().uuidString
    let defaults = UserDefaults(suiteName:suiteName)!
    defer { defaults.removePersistentDomain(forName:suiteName) }
    do {
        let guardState = ConnectionGuard(client:GuardProxyStub(),defaults:defaults,live:false)
        guardState.bind(scope:"first")
        precondition(!guardState.autoSwitch && !guardState.groupAlerts && guardState.macAlerts)
        precondition(guardState.threshold == 30)
        guardState.autoSwitch = true
        guardState.groupAlerts = true
        guardState.macAlerts = false
        guardState.threshold = 60
        guardState.bind(scope:"other")
        precondition(!guardState.autoSwitch && !guardState.groupAlerts && guardState.macAlerts)
        precondition(guardState.threshold == 30)
        guardState.bind(scope:"first")
        precondition(guardState.autoSwitch && guardState.groupAlerts && !guardState.macAlerts)
        precondition(guardState.threshold == 60)
        guardState.forget()
        guardState.bind(scope:"first")
        precondition(!guardState.autoSwitch && !guardState.groupAlerts && guardState.threshold == 30)
        defaults.set(true,forKey:"protection103.localOnce")
        guardState.bind(scope:"local")
        precondition(guardState.autoSwitch && guardState.groupAlerts)
        guardState.bind(scope:"fresh")
        precondition(!guardState.autoSwitch && !guardState.groupAlerts)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin(switching:false)
        defer { s.monitor.stop() }
        s.disconnect()
        s.tick(29)
        precondition(s.monitor.severity == 1 && s.monitor.latencyMS == nil)
        s.monitor.healthy(["ms":31])
        precondition(s.notices.isEmpty && s.monitor.severity == 0 && s.monitor.latencyMS == 31)
        s.disconnect()
        s.tick(29)
        precondition(s.notices.isEmpty)
        s.tick(1)
        s.monitor.lost()
        s.tick(4)
        precondition(s.kinds == [.down] && s.notices[0].event.duration == 30)
        precondition(s.notices[0].mac && s.notices[0].group && !s.notices[0].event.auto)
        s.monitor.healthy(["ms":47])
        s.monitor.healthy(["ms":48])
        precondition(s.kinds == [.down,.up] && s.notices[1].event.duration == 34)
        precondition(s.notices[1].event.ms == 47 && s.proxy.batches.isEmpty)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        s.monitor.network(available:false)
        s.tick(30)
        s.tick(9)
        precondition(s.kinds == [.down] && s.notices[0].mac && !s.notices[0].group)
        precondition(s.proxy.batches.isEmpty && !s.notices[0].event.auto)
        s.monitor.network(available:true)
        s.monitor.healthy(["ms":51])
        s.monitor.healthy(["ms":55])
        precondition(s.restarts == 1 && s.kinds == [.down,.summary])
        precondition(s.notices[1].group && s.notices[1].event.duration == 39)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        s.check = .pass
        s.disconnect()
        s.tick(30)
        s.tick(0)
        try await s.wait("verified node") { s.kinds.contains(.up) }
        precondition(s.proxy.batches.count == 1)
        let batch = s.proxy.batches[0]
        precondition(!batch.isEmpty && batch.count <= 12 && Set(batch).count == batch.count)
        precondition(s.proxy.changes == [batch.last!] && s.pauses == 1 && s.restarts == 1)
        precondition(s.kinds == [.down,.up] && s.notices[1].event.switched)
        precondition(s.notices[0].event.auto && s.notices[1].event.ms == 44)
        s.monitor.healthy(["ms":45])
        s.tick(15)
        precondition(s.monitor.severity == 0 && s.logs.filter { $0 == .switchOK }.count == 1)
        precondition(s.proxy.selected == batch.last! && s.proxy.changes.count == 1)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        let original = s.proxy.selected
        s.check = .fail
        s.disconnect()
        s.tick(30)
        try await s.wait("rollback after three failed checks") { s.logs.contains(.rollback) }
        precondition(s.proxy.changes.count == 4 && s.proxy.selected == original)
        precondition(Set(s.proxy.changes.prefix(3)).count == 3)
        precondition(s.logs.filter { $0 == .switchFailed }.count == 3)
        precondition(s.proxy.batches.count == 1 && !s.logs.contains(.switchOK))
        s.tick(1)
        precondition(s.proxy.batches.count == 1 && s.kinds.filter { $0 == .down }.count == 1)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop(); s.proxy.release() }
        s.proxy.holdBatch = true
        s.disconnect()
        s.tick(30)
        try await s.wait("manual selection during probe") { s.proxy.awaitingRelease }
        s.proxy.selected = "synthetic-manual"
        s.proxy.release()
        s.tick(3)
        try await s.wait("manual selection respected") { s.logs.contains(.switchManual) }
        s.tick(40)
        precondition(s.proxy.selected == "synthetic-manual" && s.proxy.changes.isEmpty)
        precondition(s.proxy.batches.count == 1)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.proxy.release() }
        s.proxy.holdBatch = true
        s.disconnect()
        s.tick(30)
        try await s.wait("in-flight probe") { s.proxy.awaitingRelease }
        s.monitor.stop()
        s.proxy.release()
        s.tick(180)
        s.monitor.healthy(["ms":99])
        s.monitor.lost()
        try await Task.sleep(nanoseconds:20_000_000)
        precondition(s.proxy.changes.isEmpty && s.restarts == 0 && s.kinds == [.down])
        precondition(s.monitor.lastCheck == nil && s.monitor.latencyMS == nil && s.monitor.severity == 0)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        s.monitor.delivery(["ok":false, "reason":"timeout"])
        s.monitor.delivery(["ok":false, "reason":"rate"])
        precondition(s.kinds == [.webhook] && !s.notices[0].group)
        s.monitor.delivery(["ok":true])
        s.monitor.delivery(["ok":false, "reason":"flood"])
        precondition(s.kinds == [.webhook,.flood] && s.notices[1].group)
        s.monitor.healthy(["ms":19])
        s.disconnect()
        s.monitor.retry(reason:"flood",seconds:90)
        s.monitor.retry(reason:"flood",seconds:90)
        s.tick(60)
        precondition(s.kinds == [.webhook,.flood,.flood] && s.monitor.severity == 2)
        s.monitor.retry(reason:"service",seconds:90)
        s.tick(60)
        try await Task.sleep(nanoseconds:20_000_000)
        precondition(s.kinds.last == .service && s.proxy.batches.isEmpty && s.proxy.changes.isEmpty)
        s.monitor.terminal(auth:true)
        precondition(s.kinds.last == .auth && s.notices.last?.group == true)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin(host:"192.0.2.1")
        defer { s.monitor.stop() }
        s.disconnect()
        s.tick(30)
        precondition(s.kinds == [.down] && !s.notices[0].event.auto)
        precondition(s.proxy.snapshots == 0 && s.proxy.batches.isEmpty)
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        s.proxy.noResults = true
        s.disconnect()
        s.tick(30)
        try await s.wait("all probes failed") { s.logs.contains(.noNodes) }
        precondition(s.proxy.batches.map(\.count) == [12,7] && s.monitor.severity == 2)
        s.tick(59)
        precondition(s.proxy.batches.count == 2)
        s.tick(1)
        try await s.wait("second round") { s.logs.filter { $0 == .noNodes }.count == 2 }
        precondition(s.proxy.changes.isEmpty && s.kinds == [.down])
    }
    do {
        let s = GuardScenario(defaults)
        try await s.begin()
        defer { s.monitor.stop() }
        s.proxy.missing = true
        s.disconnect()
        s.tick(30)
        try await s.wait("Clash unavailable") { s.logs.contains(.controllerUnavailable) }
        precondition(s.proxy.changes.isEmpty && s.monitor.severity == 2)
        precondition(s.monitor.status.contains("Clash Verge"))
        precondition(s.notices.filter { $0.group }.map { $0.event.kind } == [.down])
    }
    print("Offline protection checks passed: settings, alerts, recovery, failover, rollback, cancellation and service errors")
}
