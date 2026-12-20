import AppKit
import UserNotifications

struct GuardNotice {
    enum Kind: String { case down, up, summary, flood, auth, service, webhook }
    let kind: Kind
    var duration = 0
    var ms: Int?
    var switched = false
    var auto = false
    var missingController = false

    var title: String {
        switch kind {
        case .down: return "消息桥连接中断"
        case .up, .summary: return "消息桥已恢复"
        case .auth: return "Telegram 登录已失效"
        case .flood: return "Telegram 请求受限"
        case .webhook: return "企业微信提醒异常"
        case .service: return "消息桥服务异常"
        }
    }
    var body: String {
        switch kind {
        case .down:
            let action = missingController ? "请打开 Clash Verge，检查规则模式及本机端口。" :
                (auto ? "正在尝试切换节点。" : "正在尝试重新连接。")
            return "Telegram 已断开 \(duration) 秒。" + action
        case .up, .summary:
            let delay = ms.map { "延迟 \($0) ms。" } ?? ""
            return (switched ? "已自动切换节点。" : "") + "中断 \(duration) 秒后已恢复提醒。"+delay
        case .auth: return "请打开消息桥重新扫码登录。"
        case .flood: return "Telegram 要求稍后重试，已暂停切换节点。"
        case .service: return "提醒服务暂时不可用，请打开运行日志查看。"
        case .webhook: return "请在运行日志中核对企业微信的响应和机器人地址。"
        }
    }

    func packet(to hook: String) -> Packet {
        var result: Packet = ["cmd":"alert","kind":kind.rawValue,"webhook":hook,
                              "duration":duration,"switched":switched,"auto":auto]
        if let ms { result["ms"] = ms }
        return result
    }
}

// The notification sender never gets a Telegram session. Use a separate pipe so
// alert failures cannot start another reconnect or affect delivery counters.
final class GuardAlerts: NSObject, UNUserNotificationCenterDelegate {
    var denied: ((Bool) -> Void)?
    var result: ((Bool) -> Void)?
    var openApp: (() -> Void)?
    private var sender: Engine?
    private var queue: [(GuardNotice, String)] = []
    private var asking = false
    private var enabled = false

    func configure(_ on: Bool, request: Bool = true) {
        enabled = on
        guard on, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self, self.enabled else { return }
                if settings.authorizationStatus == .notDetermined && request && !self.asking {
                    self.asking = true
                    center.requestAuthorization(options:[.alert,.sound]) { [weak self] granted, _ in
                        DispatchQueue.main.async {
                            self?.asking = false
                            self?.denied?(!granted)
                        }
                    }
                } else {
                    self.denied?(settings.authorizationStatus == .denied)
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list,.sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in self?.openApp?(); completionHandler() }
    }
    func send(_ notice: GuardNotice, mac: Bool, webhook: String?) {
        if mac && enabled {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.sound = .default
            let request = UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil)
            UNUserNotificationCenter.current().add(request) { [weak self] error in
                if error != nil { DispatchQueue.main.async { self?.denied?(true) } }
            }
        }
        guard let webhook, validWebhook(webhook), notice.kind != .webhook else { return }
        queue.append((notice,webhook))
        sendNext()
    }
    private func sendNext() {
        guard sender == nil, !queue.isEmpty else { return }
        let (notice,address) = queue.removeFirst()
        let engine = Engine()
        sender = engine
        var sent = false
        let finish: () -> Void = { [weak self, weak engine] in
            guard let self, let engine, self.sender === engine else { return }
            self.sender = nil
            self.result?(sent)
            self.sendNext()
        }
        do {
            try engine.start(notice.packet(to:address), event:{ packet in
                sent = packet["event"] as? String == "alerted"
            }, ended: finish)
        } catch {
            engine.stop()
            finish()
        }
    }
    func cancel() {
        queue.removeAll()
        sender?.stop()
        sender = nil
    }
}
