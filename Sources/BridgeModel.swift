import AppKit
import SwiftUI
import ServiceManagement
import CoreImage.CIFilterBuiltins

enum Phase { case setup, login, target, scope, panel }
enum Connection: Equatable {
    case stopped, connecting, online, retry
    var title: String {
        switch self { case .stopped: return "已停止"
        case .connecting: return "连接中"
        case .online: return "提醒中"
        case .retry: return "正在重连" }
    }
}

final class BridgeModel: ObservableObject {
    static let incorrectPassword = "密码不正确。点右侧眼睛，检查大小写和前后空格。"
    @Published var phase: Phase = .setup
    @Published var connection = Connection.stopped
    @Published var qr: NSImage?
    @Published var needsPassword = false
    @Published var accountName = ""
    @Published var note = ""
    @Published var issue = ""
    @Published var hookDraft = "" { didSet { if hookDraft != oldValue { testStatus = ""; testOK = false } } }
    @Published var testStatus = ""
    @Published var testOK = false
    @Published var testing = false
    @Published var probing = false
    @Published var probeResult = ""
    @Published var probeOK = false
    @Published var proxy = ProxySettings.load()
    @Published var stats = Stats.load()
    @Published var filterMuted = UserDefaults.standard.object(forKey:"mute") as? Bool ?? true
    @Published var keepAwake = UserDefaults.standard.object(forKey:"awake") as? Bool ?? true
    @Published var awake = false
    @Published var launchOnLogin = false
    @Published var loginPermission = false
    @Published var loggingOut = false
    @Published var lastDelivery: Bool?
    @Published var deliveryNote = ""
    @Published var showProxy = false
    @Published var showTarget = false
    @Published var showLogout = false
    @Published var showLogs = false
    @Published var showProtection = false
    @Published var showFavorites = false
    @Published private(set) var contacts: [FavoriteContact] = []
    @Published private(set) var contactsLoading = false
    @Published private(set) var contactsError = ""
    @Published private(set) var favoriteSaveError = ""
    static let favoriteLimit = Profile.favoriteLimit
    var favoriteIDs: Set<Int64> { profile?.selectedIDs ?? [] }
    private var contactRequest: ContactRequest?
    private var contactToken = 0
    private var contactTimer: DispatchWorkItem?
    private weak var contactWorker: Engine?
    let protection: ConnectionGuard
    init(protection: ConnectionGuard = ConnectionGuard()) { self.protection = protection }
    @Published var onlyIssues = false
    @Published var logs: [BridgeEntry] = []
    @Published var settingsNote = ""
    @Published var qrPending = false
    @Published var legacyRunning = false
    var menuUpdated: (() -> Void)?
    private var client: ClientID?
    private var profile: Profile?
    private var journal: BridgeJournal?
    private let guardPower = PowerGuard()
    private var current: Engine?
    private var tester: Engine?
    private var prober: Engine?
    private var pending: (() -> Void)?
    private var retryJob: DispatchWorkItem?
    private var desired = false
    private var failures = 0
    private var lastProxy = ""
    private var clock: Timer?
    private var launchService: SMAppService { .mainApp }

    var running: Bool { connection != .stopped }
    var reminderAction: String { running ? "停止提醒" : "开始提醒" }
    var hook: String { hookDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { validWebhook(hook) }
    var profileAvailable: Bool { profile != nil }
    func openLogs(issuesOnly: Bool = false) {
        guard !showProtection, !showFavorites else { return }
        onlyIssues = issuesOnly
        showLogs = true
    }
    func clearLogs() {
        logs = []
        journal?.write([])
    }
    private func useJournal(_ p: Profile) {
        let store = BridgeJournal(profile:p)
        journal = store
        logs = store.read()
        protection.bind(scope:store.scope)
    }
    private func record(_ kind: BridgeEntry.Kind, _ packet: Packet = [:]) {
        guard let journal else { return }
        var next = logs
        next.insert(BridgeEntry(kind,packet), at:0)
        if next.count > BridgeJournal.limit { next.removeLast() }
        logs = next
        journal.write(next)
    }
    var oldServiceActive: Bool {
        // Only check for the old service. Never read its profiles or session files.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["print","gui/\(getuid())/local.telegram-forwarder"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        if p.processIdentifier == 0 { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
    func open() {
        protection.menuChanged = { [weak self] in self?.menuUpdated?() }
        protection.log = { [weak self] kind, packet in self?.record(kind,packet) }
        protection.offlineState = { [weak self] in
            guard let self, self.desired else { return }
            self.setState(.retry)
        }
        protection.pause = { [weak self] in self?.replace(nil) }
        protection.restart = { [weak self] in self?.restartEngine() }
        refreshAutostart()
        legacyRunning = oldServiceActive
        lastProxy = proxy.label
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !Calendar.current.isDateInToday(self.stats.day) { self.stats.rollover(); self.stats.save() }
            if self.proxy.mode == .automatic && self.lastProxy != self.proxy.label { self.useProxy(self.proxy) }
        }
        loadAccount()
    }
    func loadAccount() {
        issue = ""
        do {
            guard let id = try ClientID.load(), id.valid else {
                phase = .setup
                issue = AppEdition.trial ? "此副本缺少有效的应用配置，请重新安装完整的试用版。" :
                    "你打开的是本机开发版。请退出后，从「应用程序」打开「消息桥试用版」。"
                return
            }
            client = id
            let saved = try Vault.get("profile-\(id.api_id)", as: Profile.self)
            if let p = saved, p.application == id.api_id {
                profile = p
                useJournal(p)
                accountName = p.name
                hookDraft = p.hook
                if p.consent && validWebhook(p.hook) {
                    phase = .panel
                    if UserDefaults.standard.object(forKey:"enabled") as? Bool ?? true { start() }
                } else { phase = .target }
            } else {
                phase = .login
                login()
            }
        } catch {
            phase = .setup
            issue = "无法读取本机钥匙串。请解锁钥匙串并允许消息桥访问，再试一次。"
        }
        menuUpdated?()
    }
    func refreshAutostart() {
        let state = launchService.status
        launchOnLogin = state == .enabled
        loginPermission = state == .requiresApproval
    }
    func setAutostart(_ value: Bool) {
        settingsNote = ""
        do {
            if value && !launchOnLogin { try launchService.register() }
            if !value && launchOnLogin { try launchService.unregister() }
        } catch { record(.loginItemFailed); settingsNote = "登录项设置失败。请将 App 放入“应用程序”文件夹后重试。" }
        refreshAutostart()
    }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    func openFavorites() {
        guard phase == .panel, profile != nil, !loggingOut, !showTarget, !showProxy,
              !showProtection, !showLogs, !showLogout, !showFavorites else { return }
        favoriteSaveError = ""
        showFavorites = true
        reloadContacts()
    }
    func closeFavorites() {
        if showFavorites { showFavorites = false }
        finishContacts()
        favoriteSaveError = ""
    }
    private func finishContacts(_ list: [FavoriteContact] = [], error: String = "") {
        contactTimer?.cancel()
        contactTimer = nil
        contactRequest = nil
        // Only the independent, paused-mode lookup may be stopped here.
        contactWorker?.stop()
        contactWorker = nil
        contacts = list
        contactsError = error
        contactsLoading = false
    }
    private func contactsFailed() {
        guard contactRequest != nil else { return }
        finishContacts(error:"未能加载联系人，请检查连接后重试。已保存的特别关注不受影响。")
    }
    func reloadContacts() {
        guard showFavorites, !contactsLoading, let p = profile, !loggingOut else { return }
        contactToken += 1
        let token = contactToken
        contactRequest = ContactRequest(token:token,account:p.userId)
        contactsLoading = true
        contactsError = ""
        let timeout = DispatchWorkItem { [weak self] in
            guard self?.contactRequest?.token == token else { return }
            self?.contactsFailed()
        }
        contactTimer = timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+30, execute:timeout)
        if desired {
            guard connection == .online, let current, !current.stopped, pending == nil else {
                contactsFailed(); return
            }
            do { try current.send(["cmd":"contacts","request_id":token]) }
            catch { contactsFailed() }
        } else {
            // Serialize access to the login session with the listener. Fetching
            // contacts while paused must neither subscribe nor send a webhook.
            replace { [weak self] in
                guard let self, self.contactRequest?.token == token, !self.desired else { return }
                self.launch("contacts")
            }
        }
    }
    func saveFavorites(_ ids: Set<Int64>) {
        guard showFavorites, var p = profile, !loggingOut else { return }
        guard ids.count <= Self.favoriteLimit, !ids.contains(p.userId),
              ids.allSatisfy({ $0 > 0 }),
              ids.subtracting(p.selectedIDs).isSubset(of:Set(contacts.map(\.id))) else {
            favoriteSaveError = "请从当前联系人中选择，最多可关注 \(Self.favoriteLimit) 人。"
            return
        }
        if ids == p.selectedIDs { closeFavorites(); return }
        let selected = ids.sorted()
        p.favoriteIDs = selected
        guard save(p) else { favoriteSaveError = issue; return }
        closeFavorites()
        // A worker starting after a pending replacement reads the updated
        // profile. Existing listeners update without interrupting Telegram.
        if desired, let current, !current.stopped, pending == nil {
            do { try current.send(["cmd":"set_favorites", "favorite_ids":selected]) }
            catch { restartEngine() }
        }
    }

    private func base(_ command: String, via network: ProxySettings) throws -> Packet {
        guard let id = client else { throw CocoaError(.fileReadUnknown) }
        var packet: Packet = ["cmd":command,"api_id":id.api_id,"api_hash":id.api_hash]
        if let route = try network.resolve() { packet["proxy"] = route.packet }
        return packet
    }
    func useProxy(_ value: ProxySettings) {
        proxy = value; proxy.save(); lastProxy = value.label
        cancelProbe()
        if running { start() }
        else if phase == .login && !needsPassword { login() }
    }
    func cancelProbe() {
        prober?.stop(); prober = nil; probing = false; probeResult = ""; probeOK = false
    }
    func probe(_ value: ProxySettings) {
        cancelProbe()
        let e = Engine()
        prober = e; probing = true
        do {
            try e.start(try base("probe",via: value), event: { [weak self, weak e] data in
                guard let self, let e, self.prober === e else { return }
                self.probeOK = data["event"] as? String == "probed"
                self.probeResult = self.probeOK ? "已成功连接 Telegram" : (data["message"] as? String ?? "连接失败")
                self.record(self.probeOK ? .probeOK : .probeFailed)
            }, ended: { [weak self, weak e] in
                guard let self, let e, self.prober === e else { return }
                self.prober = nil; self.probing = false
                if self.probeResult.isEmpty { self.record(.probeFailed); self.probeResult = "未能连接 Telegram，请检查代理。" }
            })
        } catch { cancelProbe(); record(.probeFailed); probeResult = "请检查代理地址和端口或手动配置代理。" }
    }
    func cancelTest() {
        tester?.stop(); tester = nil; testing = false
        testStatus = ""; testOK = false
    }
    func testHook() {
        guard valid && !testing else { return }
        cancelTest()
        let e = Engine(), address = hook
        tester = e; testing = true
        do {
            try e.start(["cmd":"test","webhook":address], event: { [weak self, weak e] data in
                guard let self, let e, self.tester === e, self.hook == address else { return }
                self.testOK = data["event"] as? String == "tested"
                self.testStatus = self.testOK ? "测试消息已送达企业微信" : (data["message"] as? String ?? "测试失败")
                self.record(self.testOK ? .testOK : .testFailed, data)
            }, ended: { [weak self, weak e] in
                guard let self, let e, self.tester === e else { return }
                self.testing = false; self.tester = nil
                if self.testStatus.isEmpty && self.hook == address { self.record(.testFailed); self.testStatus = "测试未完成，请重试。" }
            })
        } catch { cancelTest(); record(.testFailed); testStatus = "无法启动测试，请重新安装完整应用。" }
    }

    // Serialize session owners. The old process must finish before we launch another.
    private func replace(_ next: (() -> Void)?) {
        if desired && contactRequest != nil { contactsFailed() }
        retryJob?.cancel(); retryJob = nil
        pending = next
        if let current { current.stop() }
        else { pending = nil; next?() }
    }
    private func launch(_ command: String) {
        let e = Engine()
        var terminal = false
        var packet: Packet
        do { packet = try base(command, via: proxy) }
        catch {
            if command == "contacts" { contactsFailed(); return }
            issue = "请手动填写代理地址和端口。自动模式暂不支持 PAC 脚本。"
            record(.serviceError, ["reason":"proxy"])
            qrPending = false; loggingOut = false
            if desired { reconnect() }
            return
        }
        if command == "run" || command == "logout" || command == "contacts" {
            guard let profile else { return }
            packet["session"] = profile.session
            packet["expected_user_id"] = profile.userId
            if command == "run" {
                packet["webhook"] = profile.hook
                packet["filter_muted"] = filterMuted
                packet["favorite_ids"] = profile.selectedIDs.sorted()
            } else if command == "contacts" {
                guard let request = contactRequest, request.account == profile.userId else { return }
                packet["request_id"] = request.token
                contactWorker = e
            }
        }
        current = e
        do {
            try e.start(packet, event: { [weak self, weak e] data in
                guard let self, let e, self.current === e, !e.stopped, self.pending == nil, !terminal else { return }
                let kind = data["event"] as? String ?? ""
                terminal = ["error","authorized","logged_out"].contains(kind)
                self.receive(data, kind: kind, command: command)
            }, ended: { [weak self, weak e] in
                guard let self, let e, self.current === e else { return }
                self.current = nil
                if let next = self.pending { self.pending = nil; next(); return }
                if command == "contacts" {
                    if !e.stopped { self.contactsFailed() }
                    return
                }
                if command == "run", !e.stopped { self.contactsFailed() }
                if self.desired && !e.stopped { self.reconnect() }
                else if !terminal && command == "login" && self.phase == .login && !e.stopped {
                    self.qrPending = false; self.qr = nil; self.needsPassword = false
                    self.issue = "登录连接已关闭，请重新加载二维码。"
                } else if !terminal && command == "logout" {
                    self.loggingOut = false; self.issue = "暂时无法退出登录，请稍后重试。"
                }
            })
        } catch {
            e.stop(); current = nil
            if command == "contacts" { contactsFailed(); return }
            desired = false; qrPending = false; loggingOut = false
            if command == "run" { protection.terminal(auth:false) }
            setState(.stopped); issue = "无法启动内置服务，请重新安装完整应用。"
            record(.serviceError)
        }
    }
    private func receive(_ data: Packet, kind: String, command: String) {
        switch kind {
        case "contacts", "contacts_error":
            guard showFavorites, contactRequest != nil, contactRequest?.account == profile?.userId else { return }
            let result = contactRequest?.receive(data)
            switch result {
            case .ready(let rows): finishContacts(rows)
            case .failed: contactsFailed()
            case .waiting, .none: break
            }
        case "qr":
            guard let url = data["url"] as? String, url.hasPrefix("tg://login?token=") else { return }
            qr = Self.makeQR(url)
            qrPending = false; needsPassword = false
            issue = qr == nil ? "此 Mac 无法渲染二维码，请重新加载。" : ""
        case "password":
            qr = nil; needsPassword = true; qrPending = false
            issue = data["invalid"] as? Bool == true ? Self.incorrectPassword : ""
        case "authorized":
            guard let app = client, let session = data["session"] as? String, !session.isEmpty,
                  let uid = (data["user_id"] as? NSNumber)?.int64Value else { return }
            let p = Profile(application: app.api_id, userId: uid, name: data["name"] as? String ?? "已登录", session: session)
            qr = nil; qrPending = false; needsPassword = false
            guard save(p) else {
                issue = "保存登录失败。请先在 Telegram 的「设备」中结束本次会话，解锁钥匙串后再登录。"
                return
            }
            useJournal(p); clearLogs()
            clearCounters(); accountName = p.name; hookDraft = ""
            phase = .target; issue = ""; menuUpdated?()
        case "online":
            guard desired else { return }
            guard (data["user_id"] as? NSNumber)?.int64Value == profile?.userId else {
                stop(); record(.serviceError, ["reason":"config"]); issue = "登录账号已变更，请退出后重新登录。"; return
            }
            failures = 0; note = ""; issue = ""; setState(.online)
            protection.healthy(data)
            record(.connected)
        case "heartbeat":
            guard desired, command == "run" else { return }
            if connection != .online { note = ""; setState(.online) }
            protection.healthy(data)
        case "skipped":
            guard desired else { return }
            record(.skipped, data)
        case "delivery":
            guard desired else { return }
            let ok = data["ok"] as? Bool == true
            stats.add(ok); stats.save()
            record(ok ? .reminded : .reminderFailed, data)
            protection.delivery(data)
            lastDelivery = ok
            deliveryNote = ok ? "" : BridgeEntry(.reminderFailed, data).detail
        case "retry":
            guard desired else { return }
            contactsFailed()
            record(.retry, data)
            let seconds = data["seconds"] as? Int ?? 3
            note = "连接中断，\(seconds) 秒后重试。"; setState(.retry)
            protection.retry(reason:data["reason"] as? String ?? "network", seconds:seconds)
        case "logged_out":
            forget()
        case "error":
            if command == "contacts" { contactsFailed(); return }
            if command == "run" { contactsFailed() }
            qr = nil; qrPending = false; needsPassword = false; loggingOut = false
            let code = data["code"] as? String ?? ""
            if code == "auth" && command != "login" {
                if command == "run" { protection.terminal(auth:true) }
                forget(preserveAlert:command == "run")
                if command == "run" { issue = "Telegram 登录已失效，请重新扫码。" }
                return
            }
            record(.serviceError, data)
            if command == "run", ["config","webhook","proxy"].contains(code) {
                protection.terminal(auth:false)
                desired = false; setState(.stopped)
            }
            issue = data["message"] as? String ?? "操作未完成，请重试。"
        default: break
        }
    }
    func login() {
        guard profile == nil && client != nil else { return }
        qr = nil; needsPassword = false; qrPending = true; issue = ""
        replace { [weak self] in self?.launch("login") }
    }
    func cancelLogin() {
        replace(nil); qr = nil; qrPending = false; needsPassword = false
    }
    func submit(_ value: String) {
        guard needsPassword && !value.isEmpty && !qrPending else { return }
        do {
            guard let current else { login(); return }
            qrPending = true; issue = ""
            try current.send(["cmd":"password","password":value])
        } catch { login() }
    }
    private func save(_ value: Profile) -> Bool {
        do {
            try Vault.put(value, account:"profile-\(value.application)")
            profile = value; return true
        } catch { record(.vaultFailed); issue = "无法写入钥匙串，请允许访问后再试。"; return false }
    }
    func confirm(_ loginItem: Bool) {
        guard var p = profile, valid else { return }
        p.hook = hook; p.consent = true
        guard save(p) else { return }
        persistOptions()
        if launchOnLogin != loginItem { setAutostart(loginItem) }
        cancelTest(); phase = .panel; start()
    }
    func editTarget() {
        cancelTest(); hookDraft = profile?.hook ?? ""; showTarget = true
    }
    func updateTarget() {
        guard var p = profile, valid else { return }
        let changed = p.hook != hook
        p.hook = hook
        guard save(p) else { testStatus = issue; testOK = false; return }
        if changed { lastDelivery = nil; deliveryNote = ""; record(.changedTarget) }
        cancelTest(); showTarget = false
        if changed && running { start() }
    }
    func setPower(_ enabled: Bool) {
        keepAwake = enabled; persistOptions()
        guardPower.set(desired && keepAwake)
        awake = guardPower.active
    }
    func setMuted(_ enabled: Bool) {
        filterMuted = enabled; persistOptions()
        record(enabled ? .muteOn : .muteOff)
        if running { start() }
    }
    private func persistOptions() {
        UserDefaults.standard.set(keepAwake, forKey:"awake")
        UserDefaults.standard.set(filterMuted, forKey:"mute")
    }
    private func setState(_ state: Connection) {
        connection = state
        guardPower.set(desired && keepAwake)
        awake = guardPower.active
        menuUpdated?()
    }
    private func reconnect() {
        guard desired else { return }
        failures = min(5,failures+1)
        let delay = min(60, 2 << failures)
        record(.interrupted, ["seconds":delay])
        protection.retry(reason:"service",seconds:delay)
        note = "服务中断，\(delay) 秒后自动恢复。"
        setState(.retry)
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.desired else { return }
            self.restartEngine()
        }
        retryJob = job
        DispatchQueue.main.asyncAfter(deadline: .now()+Double(delay), execute:job)
    }
    private func restartEngine() {
        guard desired, !loggingOut else { return }
        note = ""; issue = ""
        setState(.connecting)
        replace { [weak self] in self?.launch("run") }
    }
    func start() {
        guard let profile, profile.consent, validWebhook(profile.hook), !loggingOut else { return }
        if desired { protection.stop() }
        desired = true; note = ""; issue = ""
        protection.begin(route:try? proxy.resolve(),webhook:profile.hook)
        record(.starting)
        UserDefaults.standard.set(true, forKey:"enabled")
        setState(.connecting)
        replace { [weak self] in self?.launch("run") }
    }
    func stop() {
        if contactsLoading { contactsFailed() }
        protection.stop()
        if desired { record(.stopped) }
        desired = false; note = ""; issue = ""
        UserDefaults.standard.set(false, forKey:"enabled")
        setState(.stopped)
        replace(nil)
    }
    func logout() {
        stop(); cancelTest(); loggingOut = true
        replace { [weak self] in self?.launch("logout") }
    }
    func clearCounters() {
        stats = Stats(); stats.save(); deliveryNote = ""; lastDelivery = nil
    }
    func forget(preserveAlert:Bool = false) {
        closeFavorites()
        if preserveAlert {
            desired = false; setState(.stopped); replace(nil)
            UserDefaults.standard.set(false, forKey:"enabled")
        } else { stop() }
        cancelTest(); loggingOut = false
        guard let id = client?.api_id else { return }
        do { try Vault.delete("profile-\(id)") }
        catch { issue = "移除登录信息失败，请解锁钥匙串后重试。"; return }
        protection.forget(); showProtection = false
        clearLogs(); journal = nil; showLogs = false; onlyIssues = false
        clearCounters(); profile = nil; accountName = ""; hookDraft = ""
        showTarget = false; phase = .login; login()
    }
    func shutdown() {
        closeFavorites()
        protection.stop()
        if desired { record(.exit) }
        desired = false; pending = nil; retryJob?.cancel(); clock?.invalidate()
        current?.stop(); tester?.stop(); prober?.stop(); guardPower.set(false)
    }

    static func makeQR(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let ci = f.outputImage?.transformed(by:CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(ci, from: ci.extent) ??
                CIContext(options:[.useSoftwareRenderer:true]).createCGImage(ci, from:ci.extent) else { return nil }
        return NSImage(cgImage:cg, size: NSSize(width:cg.width,height:cg.height))
    }
}
