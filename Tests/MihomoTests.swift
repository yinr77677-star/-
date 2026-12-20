import Foundation

// This actor has no socket. All controller responses, delays and writes are local fixtures.
private actor MockVerge {
    let selector = "组 A/1"
    let nested = "自动选择"
    var selected = "自动选择"
    var mode = "rule"
    var ruleType = "Match"
    var selectorType = "Selector"
    var target = "组 A/1"
    var writes: [String] = []
    var paths: [String] = []
    var active = 0
    var peak = 0

    func edit(mode: String = "rule", rule: String = "Match", group: String = "组 A/1",
              type: String = "Selector", selected: String = "自动选择") {
        self.mode = mode
        self.ruleType = rule
        self.target = group
        self.selectorType = type
        self.selected = selected
    }

    func summary() -> ([String], [String], Int, Int) { (writes, paths, peak, active) }

    func respond(_ path: String, _ body: Data?) async throws -> Data {
        if let body {
            precondition(path == "/proxies/%E7%BB%84%20A%2F1")
            let object = try JSONDecoder().decode([String:String].self, from:body)
            selected = object["name"]!
            writes.append(selected)
            return Data()
        }
        switch path {
        case "/configs":
            return try JSONSerialization.data(withJSONObject:["mode":mode, "mixed-port":54321])
        case "/rules":
            return try JSONSerialization.data(withJSONObject:["rules":[["type":"Domain","proxy":"DIRECT"],
                                                                        ["type":ruleType, "proxy":target]]])
        case "/proxies":
            let all = ["慢", "快", "direct", "reject", "drop", "快", "失效", "失败", "未知", nested,
                       "分组", "missing", "空历史", "bad\r\nname"]
            let entries: [String:Any] = [
                selector: ["type":selectorType,"now":selected,"all":all], nested:["type":"URLTest","all":["快"]],
                "分组":["type":"Other","all":["慢"]], "direct":["type":"Direct"], "reject":["type":"Reject"],
                "drop":["type":"RejectDrop"], "失效":["type":"Vmess","alive":false],
                "失败":["type":"Vless", "history":[["delay":0]]],
                "快":["type":"Trojan", "alive":true, "history":[["delay":500],["delay":32]]],
                "慢":["type":"Vmess", "history":[["delay":80]]], "未知":["type":"Shadowsocks"],
                "空历史":["type":"Hysteria2", "alive":true, "history":[]], "bad\r\nname":["type":"Trojan"]]
            return try JSONSerialization.data(withJSONObject:["proxies":entries])
        default:
            precondition(path.hasSuffix("/delay?url=https%3A%2F%2Ftelegram.org%2F&timeout=4000"))
            active += 1
            defer { active -= 1 }
            peak = max(peak,active)
            paths.append(path)
            let index = paths.count
            try await Task.sleep(nanoseconds: 20_000_000)
            if index == 3 { throw MihomoError.unavailable }
            return try JSONSerialization.data(withJSONObject:["delay":index == 4 ? 0 : 300 - index])
        }
    }
}

func testMihomo() async throws {
    let fake = MockVerge()
    let client = Mihomo { try await fake.respond($0,$1) }
    let initial = try await client.snapshot(port:54321)
    precondition(initial.candidates == ["快","慢","未知","空历史"] && initial.selected == "自动选择")
    try await client.select("快",replacing:initial)
    let next = initial.replacingSelection("快")
    try await client.select("慢",replacing:next)
    try await client.select(initial.selected,replacing:next.replacingSelection("慢"))

    func rejected(_ error: MihomoError, _ action: () async throws -> Void) async throws {
        do { try await action(); preconditionFailure("Unsafe selection") }
        catch let actual as MihomoError { precondition(actual == error) }
    }
    try await rejected(.unsupported) { _ = try await client.snapshot(port:54322) }
    try await rejected(.changed) { try await client.select("分组",replacing:initial) }
    await fake.edit(selected:"未知")
    try await rejected(.changed) { try await client.select("快",replacing:initial) }
    await fake.edit(group:"另一个组")
    try await rejected(.changed) { try await client.select("快",replacing:initial) }
    await fake.edit(mode:"global")
    try await rejected(.unsupported) { try await client.select("快",replacing:initial) }
    await fake.edit(rule:"IPCIDR")
    try await rejected(.unsupported) { try await client.select("快",replacing:initial) }
    await fake.edit(type:"URLTest")
    try await rejected(.unsupported) { try await client.select("快",replacing:initial) }
    await fake.edit()
    let abort = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await client.select("快",replacing:initial)
    }
    do { try await abort.value; preconditionFailure("Cancelled selection wrote to the controller") }
    catch is CancellationError {}

    let samples = ["A /+#","A /+#"] + (1...20).map(String.init)
    let tested = await client.testBatch(samples)
    let (writes, paths, peak, active) = await fake.summary()
    precondition(writes == ["快","慢",initial.selected])
    precondition(paths.count == 12 && Set(paths).count == 12 && peak == 4 && active == 0)
    precondition(paths.contains { $0.hasPrefix("/proxies/A%20%2F%2B%23/") })
    precondition(tested.count == 10 && tested.map(\.ms) == tested.map(\.ms).sorted())
    precondition(tested.allSatisfy { samples.prefix(13).contains($0.name) })
    let task = Task { await client.testBatch(samples) }
    try await Task.sleep(nanoseconds: 1_000_000)
    task.cancel()
    let stopped = await task.value
    let final = await fake.summary()
    precondition(stopped.isEmpty && final.1.count <= 16 && final.3 == 0)
    print("Offline controller, node ranking, guarded selection, restore, timing and cancellation OK")
}
