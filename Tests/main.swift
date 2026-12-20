// Build with Sources except main.swift. No real account or network is used.
import AppKit
import SwiftUI

struct PreviewProxy: ProxyControl {
    func snapshot(port:Int) async throws -> NodeSnapshot {
        NodeSnapshot(group:"示例",selected:"示例节点 01",candidates:[])
    }
    func testBatch(_ names:[String]) async -> [NodeCandidate] { [] }
    func select(_ name:String, replacing snapshot:NodeSnapshot) async throws { throw MihomoError.unsupported }
}

let url = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=testing-only"
let demoContacts: [FavoriteContact] = [
    .init(id:1001783,name:"示例联系人 A"), .init(id:1002762,name:"示例联系人 B"),
    .init(id:1003152,name:"示例联系人 C"), .init(id:1004012,name:"示例联系人 C"),
    .init(id:1005412,name:"示例联系人 D")
]
let untrusted = "discard-this-test-value"
let packet: Packet = ["reason":"rejected", "message":untrusted, "number":93000, "sent":1,
                      "name":untrusted, "webhook":url, "session":untrusted]
let reminderFailure = BridgeEntry(.reminderFailed, packet)

func testOtherSettings() throws {
    let proxy = ProxySettings()
    let fake: Packet = ["SOCKSEnable":1,"SOCKSProxy":"127.0.0.1","SOCKSPort":1080,
                        "HTTPEnable":1,"HTTPProxy":"localhost","HTTPPort":8080]
    let auto = try proxy.resolve(fake)
    precondition(auto?.kind == "socks5" && auto?.port == 1080)
    let h = try proxy.resolve(["HTTPEnable":1,"HTTPProxy":"localhost","HTTPPort":7890])
    precondition(h?.kind == "http" && h?.port == 7890)
    let direct = try proxy.resolve([:])
    precondition(direct == nil)
    do { _ = try proxy.resolve(["ProxyAutoConfigEnable":1]); fatalError("PAC unsupported") } catch {}
    for s in ["-1","0","65536","invalid"] {
        do { _ = try ProxySettings(mode:.socks5,port:s).resolve(); fatalError("Should reject invalid port") } catch {}
    }
    precondition(validWebhook(url))
    for s in [url+"&url=x",url+"#bad",url.replacingOccurrences(of:"https:",with:"http:"),
              url.replacingOccurrences(of:".com/",with:".com.example/"),""] {
        precondition(!validWebhook(s))
    }
    var metrics = Stats()
    metrics.add(true); metrics.add(false)
    precondition(metrics.success == 1 && metrics.failure == 1)
    metrics.rollover(Date().addingTimeInterval(86400*2))
    precondition(metrics.success == 0 && metrics.failure == 0 && metrics.last != nil)
    print("Network routes, URL allowlist and counters OK")

    let sample = "  Demo-混合Case!42  "
    var draft = PasswordDraft(text:sample)
    precondition(!draft.visible && draft.toggleTitle == "显示密码")
    draft.toggle()
    precondition(draft.visible && draft.toggleTitle == "隐藏密码" && draft.text == sample)
    draft.toggle()
    precondition(!draft.visible && draft.text == sample)
    draft.toggle()
    draft.mask()
    precondition(!draft.visible && draft.text == sample)
    print("Password visibility, automatic masking and unchanged input OK")
}

func testFavoriteSelection() {
    precondition(ReminderPrivacy.regular == "🔔 你有一条新消息")
    precondition(ReminderPrivacy.favorite == "⭐ 你有一条新消息")
    precondition(ReminderPrivacy.help.contains("免打扰") && ReminderPrivacy.help.contains("频道更新"))
    precondition(ReminderPrivacy.help.contains("特别关注") && ReminderPrivacy.help.contains("不显示昵称"))
    precondition(GuardNotice(kind:.auth).title.contains("Telegram"))
    var choices = FavoritesDraft([1001783,2006007])
    let pickerRows = choices.rows(demoContacts + [demoContacts[0]])
    precondition(!choices.changed && pickerRows.count == demoContacts.count + 1)
    precondition(pickerRows[0].missing && pickerRows[0].suffix == "6007")
    precondition(pickerRows[1].suffix == nil && pickerRows[3].suffix == "3152" && pickerRows[4].suffix == "4012")
    choices.query = "  联系人 c "
    precondition(choices.rows(demoContacts).map(\.id) == [1003152,1004012])
    choices.query = "4012"
    precondition(choices.rows(demoContacts).map(\.id) == [1004012])
    choices.set(1004012,on:true)
    choices.set(2006007,on:false)
    choices.query = ""
    choices.selectedOnly = true
    precondition(choices.changed && choices.rows(demoContacts).map(\.id) == [1001783,1004012])
    precondition(choices.hasUnavailableAdditions([]) && !choices.hasUnavailableAdditions(demoContacts))
    choices.set(1004012,on:false)
    precondition(!choices.hasUnavailableAdditions([]) && choices.selected == [1001783])
    choices.clear()
    precondition(choices.selected.isEmpty && choices.changed && choices.original == [1001783,2006007])
    var fullDraft = FavoritesDraft(Set((1...BridgeModel.favoriteLimit).map(Int64.init)))
    fullDraft.set(1001783,on:true)
    precondition(fullDraft.atLimit && !fullDraft.changed)
    fullDraft.set(1,on:false)
    fullDraft.set(1001783,on:true)
    precondition(fullDraft.changed && fullDraft.atLimit && fullDraft.selected.contains(1001783))
    print("Anonymous reminder examples, favorite filtering, draft persistence and selection limits OK")
}

func testHistory() throws {
    let failure = BridgeEntry(.failure, packet)
    precondition(failure.failed && failure.title == "部分送达")
    precondition(failure.detail.contains("93000") && failure.detail.contains("1 段"))
    let reminder = BridgeEntry(.reminded, packet)
    precondition(!reminder.failed && reminder.title == "提醒成功")
    precondition(reminderFailure.failed && reminderFailure.title == "提醒失败")
    precondition(reminderFailure.sent == 0 && reminderFailure.detail.contains("93000"))
    precondition(!reminderFailure.detail.contains(untrusted) && !reminderFailure.detail.contains("段"))
    precondition(BridgeEntry(.noticeSent).title == "状态通知送达")
    precondition(BridgeEntry(.noticeFailed).title == "状态通知失败")
    precondition(GuardNotice(kind:.up).body.contains("恢复提醒"))
    let skipped = BridgeEntry(.skipped, ["reason":"muted"])
    precondition(!skipped.failed && skipped.detail.contains("静音"))
    let unknown = BridgeEntry(.failure, ["reason":untrusted, "number":1234])
    let encoded = String(decoding:try JSONEncoder().encode([failure,unknown,reminder,reminderFailure]),as:UTF8.self)
    precondition(unknown.number == nil && !encoded.contains(untrusted) && !encoded.contains("testing-only"))
    let suiteName = "MessageBridgeOfflineTest." + UUID().uuidString
    let suite = UserDefaults(suiteName:suiteName)!
    defer { suite.removePersistentDomain(forName:suiteName) }
    let p1 = Profile(application:1,userId:11,name:untrusted,session:untrusted)
    let p2 = Profile(application:1,userId:12,name:untrusted,session:untrusted)
    let store = BridgeJournal(profile:p1,defaults:suite)
    let mixed = [reminder,reminderFailure,BridgeEntry(.delivered),failure]
    store.write(mixed)
    precondition(store.read().map(\.title) == ["提醒成功","提醒失败","转发成功","部分送达"])
    let fixtures = (0..<205).map { _ in BridgeEntry(.delivered) }
    store.write(fixtures)
    precondition(BridgeJournal(profile:p1,defaults:suite).read() == Array(fixtures.prefix(200)))
    precondition(BridgeJournal(profile:p2,defaults:suite).read().isEmpty)
    store.write([])
    precondition(store.read().isEmpty)
    print("Sanitized event mapping, log capacity, reload, clearing and account isolation OK")
}

try testFavoriteData()
try testOtherSettings()
testFavoriteSelection()
try testHistory()

@MainActor
func renderPreviews() async {
    let app = NSApplication.shared
    app.applicationIconImage = NSImage(contentsOfFile:CommandLine.arguments[1])
    let folder = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
    let model = BridgeModel(protection:ConnectionGuard(client:PreviewProxy(),live:false))
    model.proxy = .init(mode:.socks5,host:"127.0.0.1",port:"7890")
    model.stats = Stats()
    model.accountName = "测试账号"
    model.qr = BridgeModel.makeQR("https://example.invalid/not-a-login/no-live-data/1234567890")
    model.phase = .login
    func capture(_ name: String, _ dark: Bool = false, journal: Bool = false, protection: Bool = false,
                 favorites: FavoritesView? = nil) {
        let view = Group {
            if let favorites { favorites }
            else if protection { ProtectionView(m:model) }
            else if journal { LogsView(m:model) } else { Root(m:model) }
        }.environment(\.colorScheme,dark ? .dark : .light)
        let hosting = NSHostingView(rootView:view)
        hosting.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        let size = favorites != nil ? FavoritesView.size :
            CGSize(width:protection ? 664 : journal ? 680 : 800,height:protection ? 504 : journal ? 458 : 548)
        hosting.frame = NSRect(origin:.zero,size:size)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
        hosting.cacheDisplay(in:hosting.bounds,to:bitmap)
        try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
    }
    capture("login")
    model.needsPassword = true
    model.qr = nil
    capture("password")
    model.issue = BridgeModel.incorrectPassword
    capture("password-retry",true)
    model.issue = ""
    model.needsPassword = false
    model.phase = .target
    capture("target")
    model.phase = .scope
    capture("scope")
    model.legacyRunning = true
    model.issue = "无法写入钥匙串，请允许访问后再试。"
    capture("scope-warning",true)
    model.issue = ""
    model.phase = .panel
    precondition(model.reminderAction == "开始提醒")
    capture("stopped")
    model.connection = .online
    precondition(model.reminderAction == "停止提醒" && model.connection.title == "提醒中")
    model.launchOnLogin = true
    model.awake = true
    model.stats.success = 28
    model.stats.last = Date().addingTimeInterval(-10)
    model.lastDelivery = true
    model.legacyRunning = false
    model.protection.autoSwitch = true
    model.protection.groupAlerts = true
    model.protection.begin(route:Route(kind:"socks5",host:"127.0.0.1",port:7890),webhook:url)
    for _ in 0..<10 where model.protection.nodeName == "未识别" { await Task.yield() }
    model.protection.healthy(["ms":86])
    capture("panel")
    capture("night",true)
    func picker(_ ids:Set<Int64> = [], contacts:[FavoriteContact] = [], loading:Bool = false,
                error:String = "", saveError:String = "") -> FavoritesView {
        FavoritesView(savedIDs:ids, contacts:contacts, loading:loading, loadError:error, saveError:saveError,
                      reload:{}, cancel:{}, save:{ _ in })
    }
    capture("favorites",favorites:picker([1001783,1003152],contacts:demoContacts))
    capture("favorites-night",true,favorites:picker([1001783,2006007],contacts:demoContacts))
    capture("favorites-loading",favorites:picker([1001783],loading:true))
    capture("favorites-empty",favorites:picker())
    capture("favorites-error",favorites:picker([1001783],error:"未能加载联系人，请检查连接后重试。已保存的特别关注不受影响。"))
    capture("favorites-save-error",true,favorites:picker([1003152],contacts:demoContacts,saveError:"无法写入钥匙串，请允许访问后再试。"))
    model.filterMuted = false
    capture("include-muted")
    model.filterMuted = true
    capture("protection",protection:true)
    model.protection.alerts.denied?(true)
    capture("protection-night",true,protection:true)
    model.stats.failure = 1
    model.deliveryNote = reminderFailure.detail
    model.lastDelivery = false
    model.legacyRunning = true
    capture("warning")
    model.legacyRunning = false
    func captureHistory() {
        let stamp = model.stats.last!
        model.logs = [.init(.reminded,date:stamp),
                      .init(.noticeSent,date:stamp.addingTimeInterval(-11)),
                      .init(.skipped,["reason":"muted"],date:stamp.addingTimeInterval(-19)),
                      .init(.reminderFailed,packet,date:stamp.addingTimeInterval(-73)),
                      .init(.connected,date:stamp.addingTimeInterval(-110)),
                      .init(.retry,["seconds":3],date:stamp.addingTimeInterval(-114)),
                      .init(.starting,date:stamp.addingTimeInterval(-190))]
        capture("history",journal:true)
        // Exercise sheet routing without presenting a real sheet on an offscreen
        // AppKit preview host. The host may still be retained by SwiftUI.
        let routing = BridgeModel(protection:ConnectionGuard(client:PreviewProxy(),live:false))
        routing.showFavorites = true
        routing.openLogs(issuesOnly:true)
        precondition(!routing.showLogs)
        routing.closeFavorites()
        routing.openLogs(issuesOnly:true)
        precondition(routing.onlyIssues && routing.showLogs)
        let issueCount = model.logs.filter { $0.failed }.count
        precondition(issueCount == 2)
        model.onlyIssues = true
        capture("issues",true,journal:true)
        model.clearLogs()
        precondition(model.logs.isEmpty && model.stats.failure == 1)
        capture("empty",journal:true)
    }
    captureHistory()
    print("Rendered offline previews with fictitious data.")
}
if CommandLine.arguments.count == 3 { await renderPreviews() }
try await testMihomo()
try await testProtection()
print("Clash controller and connection guard checks passed.")
