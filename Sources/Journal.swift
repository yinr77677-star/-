import Foundation
import CryptoKit

// Never serialize a packet, free text, a URL, an account name or an exception.
// Log rows are rendered from fixed event codes and bounded diagnostic numbers.
struct BridgeEntry: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case starting, connected, retry, interrupted, stopped, exit
        case delivered, failure // Historical full-text deliveries, up to version 1.0.3.
        case reminded, reminderFailed, skipped, testOK, testFailed, probeOK, probeFailed
        case serviceError, loginItemFailed, vaultFailed, changedTarget, muteOn, muteOff
        case disconnected, restored, speedTest, switchTrial, switchOK, switchFailed
        case rollback, rollbackFailed, switchManual, noNodes, controllerUnavailable, noticeSent, noticeFailed
    }
    enum Reason: String, Codable {
        case muted, protected, unavailable
        case telegram, notify, lookupTimeout, flood, format, wecom
        case http, timeout, tls, dns, wecomNetwork, response, rate, rejected
        case config, network, proxy, auth, webhook, rpc, other
    }

    let id: UUID
    let date: Date
    let kind: Kind
    let reason: Reason
    let number: Int?
    let sent: Int

    init(_ kind: Kind, _ packet: Packet = [:], date: Date = Date()) {
        id = UUID()
        self.kind = kind
        self.date = date
        let value = packet["reason"] as? String ?? packet["code"] as? String ?? ""
        reason = Reason(rawValue:value) ?? .other
        let delay = kind == .retry || kind == .interrupted || kind == .restored
        let key = delay ? "seconds" : "number"
        let allowed = delay || kind == .speedTest || [.http, .rate, .rejected, .flood].contains(reason)
        if allowed, let n = packet[key] as? Int, (-1...999999).contains(n) {
            number = n
        } else { number = nil }
        if kind == .failure, let parts = packet["sent"] as? Int, (1...999).contains(parts) {
            sent = parts
        } else { sent = 0 }
    }

    var failed: Bool {
        switch kind {
        case .failure, .reminderFailed, .retry, .interrupted, .testFailed, .probeFailed, .serviceError,
             .loginItemFailed, .vaultFailed, .disconnected, .switchFailed, .rollbackFailed,
             .noNodes, .controllerUnavailable, .noticeFailed: return true
        default: return false
        }
    }

    var title: String {
        switch kind {
        case .starting: return "开始连接"
        case .connected: return "已连接"
        case .retry: return reason == .flood ? "请求限流" : "正在重试"
        case .disconnected: return "连接中断"
        case .restored: return "连接恢复"
        case .speedTest: return "节点测速"
        case .switchTrial: return "验证节点"
        case .switchOK: return "切换成功"
        case .switchFailed: return "切换失败"
        case .rollback: return "恢复原节点"
        case .rollbackFailed: return "恢复失败"
        case .switchManual: return "手动切换"
        case .noNodes: return "节点不可用"
        case .controllerUnavailable: return "代理异常"
        case .noticeSent: return "状态通知送达"
        case .noticeFailed: return "状态通知失败"
        case .interrupted: return "服务中断"
        case .stopped: return "已停止"
        case .exit: return "退出应用"
        case .delivered: return "转发成功"
        case .failure: return sent > 0 ? "部分送达" : "转发失败"
        case .reminded: return "提醒成功"
        case .reminderFailed: return "提醒失败"
        case .skipped: return "已跳过"
        case .testOK: return "测试成功"
        case .testFailed: return "测试失败"
        case .probeOK, .probeFailed: return "连接测试"
        case .serviceError: return "服务异常"
        case .loginItemFailed, .vaultFailed: return "设置失败"
        case .changedTarget, .muteOn, .muteOff: return "设置变更"
        }
    }

    var detail: String {
        switch kind {
        case .starting: return "正在连接 Telegram。"
        case .connected: return "已开始监听 Telegram 新消息。"
        case .retry, .interrupted:
            let why: String
            switch reason {
            case .flood: why = "Telegram 限制请求频率"
            case .auth: why = "暂时无法核验登录状态"
            case .rpc: why = "Telegram 服务返回异常"
            default: why = kind == .retry ? "Telegram 连接中断" : "内置提醒服务已中断"
            }
            return why + (number.map { "，\($0) 秒后自动重试。" } ?? "，正在自动重试。")
        case .disconnected: return "暂时无法连接 Telegram，先尝试原节点。"
        case .restored: return "中断 \(number ?? 0) 秒后，Telegram 已恢复连接。"
        case .speedTest: return "本批有 \(number ?? 0) 个候选节点通过初测。"
        case .switchTrial: return "已更换共用代理组节点，正在验证 Telegram 会话。"
        case .switchOK: return "新节点已通过 Telegram 验证，继续使用该节点。"
        case .switchFailed: return "备用节点未能恢复 Telegram 连接。"
        case .rollback: return "已将共用代理组恢复为切换前的选择。"
        case .rollbackFailed: return "无法确认原节点已恢复，请检查 Clash Verge。"
        case .switchManual: return "检测到外部节点变更，已取消本次自动切换。"
        case .noNodes: return "本轮未找到可用节点，60 秒后再次检测。"
        case .controllerUnavailable: return "请打开 Clash Verge 并核对规则模式和本机代理端口。"
        case .noticeSent: return "企业微信已确认接收运行状态通知。"
        case .noticeFailed: return "运行状态通知未确认送达，请检查网络或机器人设置。"
        case .stopped: return "已停止监听 Telegram 新消息。"
        case .exit: return "应用退出，已暂停监听。"
        case .reminded: return "企业微信已确认接收新消息提醒。"
        case .reminderFailed: return explanation
        case .delivered: return "企业微信已确认接收。"
        case .failure: return (sent > 0 ? "已送达 \(sent) 段。" : "") + explanation
        case .skipped:
            switch reason {
            case .muted: return "对话已静音，按当前设置跳过。"
            case .protected: return "已按保护规则跳过系统通知、受保护或限时消息。"
            default: return "无法访问该对话或对话限制转发。"
            }
        case .testOK: return "企业微信已接收测试消息。"
        case .testFailed: return "企业微信测试未完成。" + explanation
        case .probeOK: return "成功连接 Telegram。"
        case .probeFailed: return "无法连接 Telegram，请检查代理与网络。"
        case .serviceError: return explanation
        case .loginItemFailed: return "无法更新登录项，请检查系统设置。"
        case .vaultFailed: return "无法写入钥匙串，请解锁后重试。"
        case .changedTarget: return "已更新目标群机器人。"
        case .muteOn: return "已启用「跳过免打扰对话」。"
        case .muteOff: return "已将免打扰对话纳入提醒范围。"
        }
    }

    private var explanation: String {
        let code = number.map { "（错误码 \($0)）" } ?? ""
        switch reason {
        case .telegram: return "无法读取 Telegram 对话或发送者状态，本条未发送。"
        case .notify: return "无法确认免打扰设置，为保护隐私，本条未发送。"
        case .lookupTimeout: return "读取 Telegram 消息状态超时，本条未发送。"
        case .flood: return "Telegram 限制请求频率。" + (number.map { "请等待 \($0) 秒。" } ?? "")
        case .format: return "无法生成符合企业微信长度要求的消息。"
        case .http: return "企业微信请求失败" + (number.map { "（HTTP \($0)）" } ?? "") + "，请检查网络和机器人地址。"
        case .timeout: return "企业微信响应超时，送达情况未知。请先核对群内消息，避免重复发送。"
        case .tls: return "企业微信证书验证失败，请检查网络和系统时间。"
        case .dns: return "无法解析企业微信域名，请检查网络或 DNS 设置。"
        case .wecomNetwork: return "无法连接企业微信，请检查本机网络。"
        case .response: return "企业微信返回的响应格式异常，无法确认是否送达。"
        case .rate: return "企业微信限制发送频率\(code)，请稍后再试。"
        case .rejected: return "企业微信未接受消息\(code)，请核对 Webhook 和机器人权限。"
        case .wecom, .webhook: return "企业微信投递未完成，请检查机器人地址和网络。"
        case .proxy, .network: return "无法连接 Telegram，请检查代理和网络。"
        case .config: return "无法使用当前应用或账号配置，请检查设置。"
        case .auth: return "Telegram 登录已失效，请重新扫码。"
        default: return "操作未完成，请检查连接后重试。"
        }
    }
}

struct BridgeJournal {
    static let limit = 200
    private let defaults: UserDefaults
    private let key: String
    var scope: String { String(key.dropFirst("history.v1.".count)) }

    init(profile: Profile, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let scope = Data("\(profile.application):\(profile.userId)".utf8)
        key = "history.v1." + Data(SHA256.hash(data:scope)).base64EncodedString()
    }
    func read() -> [BridgeEntry] {
        guard let bytes = defaults.data(forKey:key),
              let entries = try? JSONDecoder().decode([BridgeEntry].self, from:bytes) else { return [] }
        return Array(entries.prefix(Self.limit))
    }
    func write(_ entries: [BridgeEntry]) {
        guard !entries.isEmpty else { defaults.removeObject(forKey:key); return }
        if let data = try? JSONEncoder().encode(Array(entries.prefix(Self.limit))) {
            defaults.set(data, forKey:key)
        }
    }
}
