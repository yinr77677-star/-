import SwiftUI

// Keep the health measurements in this view so each check does not redraw the dashboard.
struct ConnectionSummary: View {
    @ObservedObject var m: BridgeModel
    @ObservedObject var guardState: ConnectionGuard

    private var level: Int { m.running ? guardState.severity : 0 }
    private var tint: Color {
        if level >= 2 { return .red }
        if level == 1 { return .orange }
        return m.connection == .online ? jade : (m.running ? .orange : .secondary)
    }
    private var detail: String {
        if m.running && !guardState.status.isEmpty { return guardState.status }
        if !m.note.isEmpty { return m.note }
        if !m.running { return "已停止检测，等待启动" }
        return m.awake ? "防休眠已生效，屏幕可正常熄灭" : "Mac 睡眠时提醒将暂停"
    }
    private var node: String {
        guard m.running else { return "—" }
        let name = guardState.nodeName.components(separatedBy:.newlines).joined(separator:" ")
        return name.isEmpty ? "未识别" : name
    }
    private var latency: String {
        guard m.running, let ms = guardState.latencyMS else { return "—" }
        return "\(ms) ms"
    }
    private var checked: String {
        guard m.running, let date = guardState.lastCheck else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "MM/dd HH:mm"
        return formatter.string(from:date)
    }
    private var status: some View {
        HStack(spacing:12) {
            Group {
                if level > 0 {
                    Image(systemName:"exclamationmark.triangle.fill").font(.system(size:13)).foregroundStyle(tint)
                } else {
                    Circle().fill(tint).frame(width:10,height:10)
                }
            }.frame(width:24,height:24).background(tint.opacity(0.12),in:Circle()).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:9) {
                    Text(m.connection.title).font(.system(size:19,weight:.semibold))
                    Label(m.running ? "隐私提醒已开启" : "仅发送隐私提醒",systemImage:"lock.shield.fill")
                        .font(.system(size:12,weight:.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal,9).padding(.vertical,3)
                        .background(jade.opacity(0.15),in:Capsule())
                        .help(ReminderPrivacy.help)
                }
                Text(detail).font(.system(size:12)).foregroundColor(level > 0 ? .primary : .secondary)
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true).help(detail)
            }
            Spacer(minLength:6)
            if m.running {
                Button("重新连接") { m.start() }.buttonStyle(QuietButton()).fixedSize()
            }
            Button(m.reminderAction) {
                if m.running { m.stop() } else { m.start() }
            }.buttonStyle(ActionStyle(small:true)).fixedSize().disabled(m.loggingOut)
        }.frame(height:76)
    }
    private var measurements: some View {
        HStack(spacing:15) {
            HStack(spacing:6) {
                Image(systemName:"network").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("节点").foregroundStyle(.secondary).fixedSize()
                Text(node).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    .privacySensitive().help(node)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Divider().frame(height:14)
            HStack(spacing:7) {
                Text("Telegram 延迟").foregroundStyle(.secondary)
                Text(latency).fontWeight(.medium).monospacedDigit()
            }.fixedSize()
            Divider().frame(height:14)
            HStack(spacing:7) {
                Text("最近检查").foregroundStyle(.secondary)
                Text(checked).monospacedDigit()
            }.fixedSize()
            Divider().frame(height:14)
            Button {
                guard !m.showLogs, !m.showTarget, !m.showProxy, !m.showLogout, !m.showFavorites else { return }
                m.showProtection = true
            } label: {
                HStack(spacing:5) {
                    Image(systemName:"checkmark.shield")
                    Text("连接保护")
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                }.font(.system(size:13,weight:.medium)).foregroundColor(.accentColor)
                    .frame(height:32).contentShape(Rectangle())
            }.buttonStyle(.plain).fixedSize().help("设置自动切换节点和断线通知")
        }.font(.system(size:12)).frame(height:41)
    }
    var body: some View {
        VStack(spacing:0) {
            status
            Divider()
            measurements
        }.padding(.horizontal,21)
            .background(LinearGradient(colors:[tint.opacity(0.14),blue.opacity(0.065)],
                                       startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:16))
    }
}

struct ProtectionView: View {
    @ObservedObject var m: BridgeModel
    @ObservedObject private var guardState: ConnectionGuard

    init(m: BridgeModel) {
        self.m = m
        self.guardState = m.protection
    }

    private var stateText: String {
        if !m.running { return "已暂停检测。开始提醒后，消息桥会检查 Telegram 连接。" }
        if !guardState.status.isEmpty { return guardState.status }
        return "正在检查 Telegram 连接。停止提醒时会暂停检测。"
    }
    private var highlight: Color {
        guard m.running, guardState.severity > 0 else { return .accentColor }
        return guardState.severity >= 2 ? .red : .orange
    }
    private var header: some View {
        HStack(spacing:12) {
            Image(systemName:m.running && guardState.severity > 0 ? "exclamationmark.shield" : "checkmark.shield")
                .font(.system(size:22,weight:.medium)).foregroundStyle(highlight)
                .frame(width:42,height:42).background(highlight.opacity(0.11),in:RoundedRectangle(cornerRadius:12))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text("连接保护").font(.system(size:20,weight:.bold))
                Text(stateText).font(.system(size:12)).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true).help(stateText)
            }
            Spacer(minLength:0)
        }
    }
    private func control(_ title: String, value: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size:14,weight:.medium))
            Spacer()
            Toggle(title,isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height:26)
    }
    private func note(_ value: String) -> some View {
        Text(value).font(.system(size:12)).lineSpacing(3).foregroundStyle(.secondary)
            .fixedSize(horizontal:false,vertical:true)
    }

    private var switching: some View {
        Tile {
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text("断线持续时间").font(.system(size:14,weight:.medium))
                    Spacer()
                    Picker("断线持续时间",selection:$guardState.threshold) {
                        ForEach([15,30,60,120],id:\.self) { seconds in
                            Text("\(seconds) 秒").tag(seconds)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:285)
                }
                note("断线达到所选时长后，消息桥会执行下方已开启的操作。")
                Divider()
                control("自动切换节点",value:$guardState.autoSwitch)
                note("请在本机运行 Clash Verge。消息桥会在当前 MATCH 策略组内选择可用节点，不限制地区。手动选择优先，恢复后不会自动切回。")
                HStack(spacing:6) {
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("切换会影响共用该策略组的浏览器等其他应用。")
                }.font(.system(size:12,weight:.medium))
            }
        }
    }
    private var notifications: some View {
        Tile {
            VStack(alignment:.leading,spacing:6) {
                control("Mac 运行状态通知",value:$guardState.macAlerts)
                if guardState.notificationDenied {
                    HStack(spacing:6) {
                        Image(systemName:"bell.slash.fill").foregroundStyle(.orange)
                        Text("Mac 尚未允许消息桥发送通知。")
                        Button("前往系统设置") { guardState.openNotificationSettings() }.buttonStyle(.link)
                    }.font(.system(size:12))
                }
                Divider()
                control("企业微信群运行状态通知",value:$guardState.groupAlerts)
                note("关闭此项不影响新消息提醒。群内状态通知不含平台名、账号、聊天内容、节点、IP 或错误详情。可在 Mac 上查看诊断信息。")
                note("断线和恢复各通知一次，断网时等联网后汇总。也会通知登录失效、请求限流和服务异常。")
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            header
            ScrollView {
                VStack(spacing:12) {
                    switching
                    notifications
                }.padding(1)
            }
            HStack {
                Label("更改立即生效。节点名称仅在本机显示。",systemImage:"lock.shield")
                    .font(.system(size:12)).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { m.showProtection = false }
                    .buttonStyle(ActionStyle(small:true)).keyboardShortcut(.defaultAction)
            }
        }.padding(.horizontal,24).padding(.vertical,20).frame(width:664,height:504)
            .background(Color(nsColor:.windowBackgroundColor))
            .onExitCommand { m.showProtection = false }
    }
}
