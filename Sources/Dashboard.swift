import SwiftUI
import ServiceManagement

struct Metric: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color
    var interactive = false
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:7) {
                Image(systemName:icon).foregroundStyle(tint)
                Text(title).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                if interactive {
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            Text(value).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct Tile<Content:View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(.horizontal,21).padding(.vertical,17).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.controlBackgroundColor).opacity(0.90),in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(Color.secondary.opacity(0.13)))
    }
}

struct Dashboard: View {
    @ObservedObject var m: BridgeModel
    var last: String {
        guard let date = m.stats.last else {return "—"}
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "MM/dd HH:mm"
        return f.string(from:date)
    }
    var statusText: String {
        if m.lastDelivery == true { return "最近提醒已送达" }
        if m.lastDelivery == false { return "最近提醒失败" }
        return "已配置"
    }
    var warning: String? {
        [m.issue,m.deliveryNote,m.settingsNote].first(where:{ !$0.isEmpty })
    }
    @ViewBuilder func row(_ symbol: String, _ name: String, _ sub: String, _ action: @escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:11) {
                Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundStyle(blue).frame(width:23)
                Text(name).font(.system(size:13,weight:.medium))
                Spacer()
                Text(sub).lineLimit(1).truncationMode(.middle).font(.system(size:12)).foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
            }.frame(height:39).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func option(_ name: String, _ value: Bool, _ setter: @escaping (Bool)->Void) -> some View {
        HStack {
            Text(name).font(.system(size:13,weight:.medium))
            Spacer()
            Toggle(name,isOn:Binding(get:{value},set:setter)).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }.frame(height:39)
    }
    var body: some View {
        VStack(spacing:13) {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:46,height:46)
                VStack(alignment:.leading,spacing:2) {
                    Text(AppEdition.name).font(.system(size:19,weight:.bold))
                    Text("Telegram  →  企业微信").font(.system(size:12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    m.showLogout = true
                } label: {
                    HStack(spacing:7) {
                        Image(systemName:"person.crop.circle").font(.system(size:15))
                        Text(m.accountName).lineLimit(1).truncationMode(.tail)
                        Image(systemName:"arrow.left.arrow.right").font(.system(size:10))
                    }.foregroundStyle(.secondary).frame(maxWidth:198,alignment:.trailing).contentShape(Rectangle())
                }.buttonStyle(.plain).help("切换或退出登录").disabled(m.loggingOut)
                Divider().frame(height:18)
                Button { m.openFavorites() } label: {
                    Label("特别关注",systemImage:m.favoriteIDs.isEmpty ? "star" : "star.fill")
                }.buttonStyle(QuietButton()).fixedSize().disabled(m.loggingOut)
                    .help("为指定联系人的私聊和群聊消息设置星标提醒")
                Button { m.openLogs() } label: {
                    Label("运行日志",systemImage:"list.bullet.rectangle")
                }.buttonStyle(QuietButton()).fixedSize()
            }
            ConnectionSummary(m:m,guardState:m.protection)
            Tile {
                HStack(spacing:25) {
                    Metric(title:"今日提醒",value:String(m.stats.success),icon:"checkmark.circle.fill",tint:jade)
                    Divider().frame(height:42)
                    Button { m.openLogs(issuesOnly:true) } label: {
                        Metric(title:"今日失败",value:String(m.stats.failure),icon:"exclamationmark.circle.fill",
                               tint:.orange,interactive:true).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth:.infinity,alignment:.leading)
                        .help("查看异常日志").accessibilityHint("显示最近的异常日志")
                    Divider().frame(height:42)
                    Metric(title:"最近送达",value:last,icon:"clock.fill",tint:blue)
                }.padding(.horizontal,5)
            }
            HStack(spacing:16) {
                Tile {
                    VStack(alignment:.leading,spacing:0) {
                        Text("连接").font(.system(size:14,weight:.semibold)).padding(.bottom,5)
                        row("paperplane","Telegram",m.connection == .online ? "已连接" : "已登录") { m.showLogout=true }
                        Divider()
                        row("bubble.left.and.bubble.right","企业微信",statusText) { m.editTarget() }
                        Divider()
                        row("network","代理",m.proxy.label) { m.showProxy=true }
                    }
                }
                Tile {
                    VStack(alignment:.leading,spacing:0) {
                        Text("偏好设置").font(.system(size:14,weight:.semibold)).padding(.bottom,5)
                        option("登录 Mac 后自动启动",m.launchOnLogin,m.setAutostart)
                        Divider()
                        option("提醒期间防止休眠",m.keepAwake,m.setPower)
                        Divider()
                        option("跳过免打扰对话",m.filterMuted,m.setMuted)
                    }
                }
            }
            HStack(spacing:7) {
                if let warning {
                    Button { m.openLogs(issuesOnly:true) } label: {
                        HStack(spacing:6) {
                            Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                            Text(warning).lineLimit(1).foregroundStyle(.primary)
                            Text("查看日志").fixedSize().foregroundColor(.accentColor)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(warning)
                } else if m.loginPermission {
                    Button("请在系统设置中允许登录项 →") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
                } else {
                    Image(systemName:"info.circle")
                    Text(m.running ? (m.filterMuted ? "跳过免打扰对话。" : "包含免打扰对话。") + "🔔 普通消息    ⭐ 特别关注    均不显示姓名或正文。" : "点击「开始提醒」即可恢复监听。")
                        .lineLimit(1)
                        .help(ReminderPrivacy.help)
                }
                Spacer()
                if m.legacyRunning {
                    Label("旧版服务可能仍在转发全文，请停用旧版。",systemImage:"exclamationmark.triangle.fill")
                        .fixedSize().foregroundStyle(.orange)
                }
            }.font(.system(size:12)).foregroundStyle(.secondary).frame(height:26)
        }.padding(.horizontal,29).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(nsColor:.windowBackgroundColor))
    }
}

struct LogsView: View {
    @ObservedObject var m: BridgeModel
    @State private var confirmClear = false

    private var issues: [BridgeEntry] { m.logs.filter(\.failed) }
    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "MM/dd HH:mm:ss"
        return formatter
    }()
    private let timeWidth: CGFloat = 114
    private let typeWidth: CGFloat = 112

    private var header: some View {
        HStack(spacing:11) {
            Image(systemName:"list.bullet.rectangle")
                .font(.system(size:19,weight:.medium)).foregroundColor(.accentColor)
                .frame(width:38,height:38).background(Color.accentColor.opacity(0.11),in:RoundedRectangle(cornerRadius:11))
                .accessibilityHidden(true)
            Text("运行日志").font(.system(size:20,weight:.bold))
            Spacer()
            Picker("筛选日志",selection:$m.onlyIssues) {
                Text("全部 \(m.logs.count)").tag(false)
                Text("仅异常 \(issues.count)").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:210)
        }
    }

    private var empty: some View {
        let noIssues = m.onlyIssues && !m.logs.isEmpty
        return VStack(spacing:9) {
            Image(systemName:noIssues ? "checkmark.circle" : "list.bullet.rectangle")
                .font(.system(size:29,weight:.regular))
                .foregroundColor(noIssues ? jade : .secondary)
                .accessibilityHidden(true)
            Text(noIssues ? "最近的日志中没有异常" : "暂无运行日志")
                .font(.system(size:15,weight:.semibold))
            Text(m.onlyIssues && m.stats.failure > 0 ? "今日统计会保留旧版、已清空和超出 200 条的失败次数。" :
                (noIssues ? "切换到「全部」查看其他记录。" : "连接和发送提醒时，新的记录会显示在这里。"))
                .font(.system(size:12)).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private func row(_ entry: BridgeEntry) -> some View {
        let good = [.reminded, .delivered, .noticeSent, .testOK, .probeOK, .connected].contains(entry.kind)
        let icon = entry.failed ? "exclamationmark.circle.fill" : (good ? "checkmark.circle.fill" :
                    entry.kind == .skipped ? "arrow.right.circle.fill" : "info.circle.fill")
        let accent: Color = entry.failed ? .orange : (good ? jade : entry.kind == .skipped ? .secondary : .accentColor)
        return HStack(alignment:.firstTextBaseline,spacing:12) {
            Text(Self.timestamp.string(from:entry.date))
                .font(.system(size:12,design:.monospaced)).foregroundStyle(.secondary)
                .lineLimit(1).frame(width:timeWidth,alignment:.leading)
                .help(entry.date.formatted(date:.long,time:.standard))
            HStack(alignment:.firstTextBaseline,spacing:6) {
                Image(systemName:icon)
                    .foregroundColor(accent)
                    .accessibilityHidden(true)
                Text(entry.title).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
            }.frame(width:typeWidth,alignment:.leading)
            Text(entry.detail).textSelection(.enabled).lineSpacing(3)
                .frame(maxWidth:.infinity,alignment:.leading)
                .fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:13)).padding(.horizontal,16).padding(.vertical,12)
            .background(entry.failed ? Color.orange.opacity(0.065) : Color.clear)
            .accessibilityElement(children:.combine)
    }

    private var table: some View {
        let entries = m.onlyIssues ? issues : m.logs
        return VStack(spacing:0) {
            HStack(spacing:12) {
                HStack(spacing:4) {
                    Text("时间")
                    Image(systemName:"arrow.down").font(.system(size:10,weight:.semibold))
                }.frame(width:timeWidth,alignment:.leading).accessibilityLabel("时间，最新在前")
                Text("类型").frame(width:typeWidth,alignment:.leading)
                Text("详情").frame(maxWidth:.infinity,alignment:.leading)
            }.font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                .padding(.horizontal,16).frame(height:34).background(Color.primary.opacity(0.035))
            Divider()
            if entries.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(entries) { entry in
                            row(entry)
                            if entry.id != entries.last?.id { Divider().padding(.horizontal,16) }
                        }
                    }
                }.id(m.onlyIssues)
            }
        }
        .background(Color(nsColor:.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.secondary.opacity(0.19)).allowsHitTesting(false))
    }

    var body: some View {
        VStack(spacing:16) {
            header
            table
            HStack(spacing:13) {
                Label("本机保留最近 200 条，不记录昵称、正文或凭据。",systemImage:"lock.shield")
                    .font(.system(size:12)).foregroundStyle(.secondary)
                Spacer()
                Button { confirmClear = true } label: {
                    Label("清空日志",systemImage:"trash")
                }.buttonStyle(QuietButton()).disabled(m.logs.isEmpty)
                Button("关闭") { m.showLogs = false }
                    .buttonStyle(ActionStyle(small:true)).keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:680,height:458)
            .background(Color(nsColor:.windowBackgroundColor))
            .alert("清空全部运行日志？",isPresented:$confirmClear) {
                Button("取消",role:.cancel) {}
                Button("清空全部",role:.destructive) { m.clearLogs() }
            } message: {
                Text("将删除这台 Mac 上的全部日志，包括筛选后隐藏的记录。今日统计会保留，提醒不受影响。")
            }
    }
}

struct Root: View {
    @ObservedObject var m: BridgeModel
    var body: some View {
        Group {
            if m.phase == .panel { Dashboard(m:m) }
            else {
                HStack(spacing:0) {
                    StepRail(phase:m.phase)
                    Group {
                        switch m.phase {
                        case .target: TargetView(m:m)
                        case .scope: ScopeView(m:m)
                        default: LoginView(m:m)
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(Color(nsColor:.controlBackgroundColor))
                }
            }
        }.frame(width:800,height:548)
        .sheet(isPresented:$m.showProtection) { ProtectionView(m:m) }
        .onChange(of:m.phase) { phase in
            if phase != .panel {
                m.showProtection = false
                if m.showFavorites { m.closeFavorites() }
            }
        }
        .sheet(isPresented:$m.showFavorites) { FavoritesSheet(m:m) }
        .sheet(isPresented:$m.showLogs) { LogsView(m:m) }
        .sheet(isPresented:$m.showProxy){ ProxySheet(m:m,draft:m.proxy) }
        .sheet(isPresented:$m.showTarget) {
            VStack(alignment:.leading,spacing:17) {
                Text("企业微信机器人").font(.system(size:20,weight:.bold))
                HookForm(m:m)
                Text("请先核对地址。" + ReminderPrivacy.audience + ReminderPrivacy.hidden)
                    .font(.system(size:12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .help(ReminderPrivacy.help)
                HStack {
                    Spacer()
                    Button("取消"){ m.showTarget=false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                    Button("保存并应用"){ m.updateTarget() }.buttonStyle(ActionStyle(small:true)).disabled(!m.valid || m.testing)
                }
            }.padding(27).frame(width:456).onDisappear { m.cancelTest() }
        }
        .alert("退出当前 Telegram 账号？",isPresented:$m.showLogout) {
            Button("取消",role:.cancel) {}
            Button("退出登录",role:.destructive) { m.logout() }
        } message: {
            Text("将停止提醒，结束消息桥在此 Mac 上的 Telegram 会话，移除登录信息、机器人地址、特别关注名单、日志和统计。随后可扫码切换账号。")
        }
    }
}
