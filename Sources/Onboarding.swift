import SwiftUI
import AppKit
import ServiceManagement

let blue = Color(red:0.055, green:0.40, blue:0.94)
let jade = Color(red:0.02, green:0.64, blue:0.51)

struct ActionStyle: ButtonStyle {
    var small = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:small ? 13 : 14,weight:.semibold))
            .padding(.horizontal,small ? 15 : 22).frame(height:small ? 34 : 40)
            .foregroundColor(.white).background(blue.gradient,in:RoundedRectangle(cornerRadius:10,style:.continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
            .shadow(color:blue.opacity(enabled ? 0.17 : 0),radius:5,y:2)
            .contentShape(Rectangle())
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium))
            .padding(.horizontal,14).frame(height:34)
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.055),in:RoundedRectangle(cornerRadius:9))
            .opacity(enabled ? 1 : 0.45).contentShape(Rectangle())
    }
}
struct Feedback: View {
    let text: String
    var good = false
    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage:good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size:12)).foregroundColor(good ? jade : .orange)
                .fixedSize(horizontal:false,vertical:true).lineLimit(3)
        }
    }
}

struct BridgeScene: View {
    let bottom = Color(red:0.08,green:0.46,blue:0.94)
    var body: some View {
        Canvas { c,s in
            let w=s.width,h=s.height
            func point(_ x:CGFloat,_ y:CGFloat)->CGPoint { .init(x:x*w,y:y*h) }
            for k in 0..<3 {
                let f = CGFloat(k)*0.10
                var ridge=Path()
                ridge.move(to:point(0,0.62+f))
                ridge.addCurve(to:point(1,0.53+f),control1:point(0.43,0.28+f),control2:point(0.64,1.10-f))
                ridge.addLine(to: point(1,1))
                ridge.addLine(to: point(0,1))
                ridge.closeSubpath()
                c.fill(ridge,with:.linearGradient(Gradient(colors:[Color.cyan.opacity(0.20),bottom.opacity(0.34)]),startPoint:point(0,0),endPoint:point(1,1)))
            }
            let ink = Color.white.opacity(0.88)
            func line(_ a:CGPoint,_ b:CGPoint,_ width:CGFloat) {
                var p=Path(); p.move(to:a);p.addLine(to:b)
                c.stroke(p,with:.color(ink),style:StrokeStyle(lineWidth:width,lineCap:.round))
            }
            for x:CGFloat in [0.21,0.79] {
                line(point(x,0.25),point(x,0.78),4.5)
                let pt = point(x,0.24)
                c.fill(Path(ellipseIn:CGRect(x:pt.x-15,y:pt.y-15,width:30,height:30)),with:.color(.white.opacity(0.24)))
                c.fill(Path(ellipseIn:CGRect(x:pt.x-7,y:pt.y-7,width:14,height:14)),with:.color(.white))
            }
            var cable=Path()
            cable.move(to: point(-0.01,0.51))
            cable.addQuadCurve(to:point(0.21,0.24),control:point(0.14,0.47))
            cable.addQuadCurve(to:point(0.79,0.24),control:point(0.5,0.79))
            cable.addQuadCurve(to:point(1.01,0.51),control:point(0.86,0.47))
            c.stroke(cable,with:.color(ink),lineWidth:3.6)
            for n in 1..<10 {
                let t=CGFloat(n)/10, x=0.21+t*0.58
                line(point(x,0.24+1.1*t*(1-t)),point(x,0.62),1.3)
            }
            line(point(0,0.62),point(1,0.62),4)
            for k in 0..<4 {
                let x=CGFloat([0.11,0.39,0.88,0.62][k]),y=CGFloat([0.12,0.26,0.38,0.11][k])
                let p=point(x,y)
                c.fill(Path(ellipseIn:CGRect(x:p.x,y:p.y,width:4,height:4)),with:.color(.white.opacity(0.6)))
            }
        }.accessibilityHidden(true)
    }
}

struct StepRail: View {
    let phase: Phase
    var index:Int { phase == .target ? 1 : (phase == .scope ? 2 : 0) }
    @Environment(\.colorScheme) var mode
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:44,height:44)
                VStack(alignment:.leading,spacing:2) {
                    Text(AppEdition.name).font(.system(size:20,weight:.bold))
                    Text("MessageBridge").font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                }
            }.padding(.top,29).padding(.leading,27)
            VStack(alignment:.leading,spacing:0) {
                ForEach(0..<3,id:\.self) { i in
                    HStack(spacing:14) {
                        ZStack {
                            Circle().fill(i == index ? blue : (i < index ? jade : Color.primary.opacity(0.075)))
                            if i < index { Image(systemName:"checkmark").foregroundStyle(.white).fontWeight(.bold) }
                            else { Text(String(i+1)).font(.system(size:14,weight:.semibold,design:.rounded)).foregroundStyle(i == index ? Color.white : Color.secondary) }
                        }.frame(width:30,height:30)
                        Text(["登录 Telegram","连接企业微信","确认提醒范围"][i])
                            .foregroundStyle(i == index ? Color.primary : Color.secondary)
                            .font(.system(size:14,weight:i == index ? .semibold : .regular))
                    }
                    if i < 2 { Rectangle().fill(Color.secondary.opacity(0.22)).frame(width:1.5,height:26).padding(.vertical,5).padding(.leading,14) }
                }
            }.padding(.leading,38).padding(.top,48)
            Spacer()
            BridgeScene().frame(height:193)
        }.frame(width:264)
        .background(LinearGradient(colors:mode == .light ? [Color(red:0.94,green:0.97,blue:1),Color(red:0.85,green:0.94,blue:1),Color(red:0.52,green:0.87,blue:0.98)] : [Color(red:0.095,green:0.14,blue:0.23),Color(red:0.08,green:0.22,blue:0.32),Color(red:0.06,green:0.4,blue:0.53)],startPoint:.topLeading,endPoint:.bottomTrailing))
    }
}

// Keep this draft local to the password step. Only the login request gets its value.
struct PasswordDraft {
    var text = ""
    var visible = false
    var toggleTitle: String { visible ? "隐藏密码" : "显示密码" }
    mutating func toggle() { visible.toggle() }
    mutating func mask() { visible = false }
}

struct TwoStepLogin: View {
    @ObservedObject var m: BridgeModel
    @State var draft = PasswordDraft()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing:15) {
            Image(systemName:"lock.shield.fill").font(.system(size:44)).foregroundStyle(blue)
            Text("两步验证").font(.system(size:24,weight:.bold))
            Text("请输入 Telegram 两步验证密码（云密码）。消息桥不会保存密码。")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing:4) {
                Group {
                    if draft.visible {
                        TextField("两步验证密码",text:$draft.text)
                    } else {
                        SecureField("两步验证密码",text:$draft.text)
                    }
                }
                .textFieldStyle(.plain).font(.system(size:15))
                .disableAutocorrection(true).privacySensitive()
                .focused($focused).onSubmit { submitPassword() }
                .onChange(of:draft.text) { _ in
                    if m.issue == BridgeModel.incorrectPassword { m.issue = "" }
                }
                Button {
                    draft.toggle()
                    DispatchQueue.main.async { focused = true }
                } label: {
                    Image(systemName:draft.visible ? "eye.slash" : "eye")
                        .font(.system(size:16)).frame(width:38,height:38).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(draft.visible ? blue : Color.secondary)
                .help(draft.toggleTitle).accessibilityLabel(draft.toggleTitle)
            }
            .padding(.leading,13).padding(.trailing,3).frame(width:306,height:44)
            .background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(focused ? blue : Color.secondary.opacity(0.3))
                .allowsHitTesting(false))
            .disabled(m.qrPending)
            Feedback(text:m.issue)
            Button(m.qrPending ? "验证中…" : "确认登录") { submitPassword() }
                .buttonStyle(ActionStyle()).disabled(draft.text.isEmpty || m.qrPending)
            Button("返回扫码登录") { draft = PasswordDraft(); m.login() }.buttonStyle(.link)
        }
        .onAppear { focused = true }
        .onChange(of:m.qrPending) { pending in if !pending { focused = true } }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { _ in
            draft.mask()
        }
        .onDisappear { draft = PasswordDraft() }
    }
    private func submitPassword() {
        guard !draft.text.isEmpty, !m.qrPending else { return }
        draft.mask()
        m.submit(draft.text)
    }
}

struct LoginView: View {
    @ObservedObject var m: BridgeModel
    var body: some View {
        VStack(spacing:15) {
            if m.needsPassword {
                TwoStepLogin(m:m)
            } else if m.phase == .setup {
                Image(systemName:"lock.square.stack").font(.system(size:43)).foregroundStyle(blue)
                Text(AppEdition.trial ? "请检查试用版安装" : "等待应用配置").font(.system(size:23,weight:.bold))
                Text(m.issue).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .lineSpacing(4).frame(maxWidth:328).fixedSize(horizontal:false,vertical:true)
                Button("重新检查") { m.loadAccount() }.buttonStyle(ActionStyle())
            } else {
                Text("扫码登录 Telegram").font(.system(size:25,weight:.bold))
                Text("在手机 Telegram 中打开「设置 → 设备 → 连接桌面设备」")
                    .font(.system(size:13)).foregroundStyle(.secondary)
                ZStack {
                    RoundedRectangle(cornerRadius:20).fill(Color.white)
                        .shadow(color:Color.black.opacity(0.08),radius:14,y:4)
                        .overlay(RoundedRectangle(cornerRadius:20).stroke(Color.black.opacity(0.07)))
                    if let qr = m.qr {
                        Image(nsImage:qr).resizable().interpolation(.none).frame(width:180,height:180)
                            .accessibilityLabel("Telegram 登录二维码")
                    } else if m.qrPending {
                        VStack(spacing:12) { ProgressView().controlSize(.small)
                            Text("正在获取二维码…").font(.system(size:12)).foregroundStyle(Color.gray) }
                    } else {
                        VStack(spacing:15) {
                            Image(systemName:"qrcode").font(.system(size:44)).foregroundStyle(.gray)
                            Button("重新加载") { m.login() }.buttonStyle(ActionStyle(small:true))
                        }
                    }
                }.frame(width:218,height:218).padding(.top,7)
                if m.issue.isEmpty {
                    Label("二维码过期后自动刷新",systemImage:"arrow.triangle.2.circlepath")
                        .font(.system(size:12)).foregroundStyle(.secondary)
                } else { Feedback(text:m.issue).frame(maxWidth:360) }
                Button { m.showProxy = true } label: {
                    HStack(spacing:10) {
                        Image(systemName:"network").font(.system(size:17)).foregroundStyle(blue)
                        Text("代理").fontWeight(.medium)
                        Spacer()
                        Text(m.proxy.label).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                    }.padding(.horizontal,14).frame(width:354,height:42)
                        .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.top,7)
            }
            Text("本应用使用 Telegram API，登录会话只保存在此 Mac。")
                .font(.system(size:11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(.horizontal,26)
    }
}

enum ReminderPrivacy {
    static let regular = "🔔 你有一条新消息"
    static let favorite = "⭐ 你有一条新消息"
    static let audience = "群成员只会看到铃铛或星标新消息提醒。"
    static let rule = "特别关注的人在私聊或群聊中发言时显示星标。其他消息都显示铃铛，包括频道更新和你自己发出的消息。"
    static let hidden = "不显示昵称、正文、附件、群名、频道名或账号 ID。"
    static let priority = "特别关注也遵守免打扰设置和消息保护规则。"
    static let help = [rule, hidden, priority].joined(separator:"\n")
}

struct HookForm: View {
    @ObservedObject var m: BridgeModel
    @State private var reveal = false
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Text("群机器人 Webhook").font(.system(size:13,weight:.semibold))
            HStack {
                Group {
                    if reveal { TextField("https://qyapi.weixin.qq.com/…",text:$m.hookDraft) }
                    else { SecureField("粘贴企业微信群机器人地址",text:$m.hookDraft) }
                }.textFieldStyle(.plain).font(.system(size:14)).disabled(m.testing)
                Button { reveal.toggle() } label:{ Image(systemName:reveal ? "eye.slash" : "eye") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("显示或隐藏机器人地址")
            }.padding(.horizontal,13).frame(height:44).background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(.secondary.opacity(0.21)))
            if !m.hook.isEmpty && !m.valid { Feedback(text:"请填写完整的企业微信群机器人 Webhook 地址。") }
            HStack(spacing:11) {
                Button(m.testing ? "正在发送…" : "发送测试消息") { m.testHook() }.buttonStyle(QuietButton()).disabled(!m.valid || m.testing)
                Feedback(text:m.testStatus,good:m.testOK)
            }
            Text("目标群会收到「✅ 消息桥连接成功」和「消息提醒服务已就绪。」两行测试文字。")
                .font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
struct TargetView: View {
    @ObservedObject var m: BridgeModel
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack { Label(m.accountName,systemImage:"checkmark.circle.fill").lineLimit(1).foregroundStyle(jade)
                Spacer(); Button("切换账号") { m.showLogout=true }.buttonStyle(.link) }
            Text("连接企业微信").font(.system(size:25,weight:.bold))
            Text("在企业微信群中打开群设置，添加消息推送机器人，复制它的 Webhook 地址。")
                .foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
            HookForm(m:m).padding(.vertical,4)
            Feedback(text:m.issue)
            Button { m.phase = .scope } label:{
                Text("下一步").frame(maxWidth:.infinity)
            }.buttonStyle(ActionStyle()).disabled(!m.valid || m.testing || m.loggingOut)
            Label("链接会保存在这台 Mac 的钥匙串中。",systemImage:"lock.fill")
                .font(.system(size:12)).foregroundStyle(.secondary)
        }.padding(.horizontal,47)
    }
}

struct ScopeView: View {
    @ObservedObject var m: BridgeModel
    @State private var consent = false
    @State private var autostart = true
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Text("确认提醒范围").font(.system(size:24,weight:.bold))
            VStack(alignment:.leading,spacing:8) {
                Label("企业微信群成员可见的提醒示例",systemImage:"person.2.fill").fontWeight(.semibold)
                HStack(spacing:24) {
                    Text(ReminderPrivacy.regular)
                    Text(ReminderPrivacy.favorite)
                }
                .fontWeight(.medium)
                Text(ReminderPrivacy.rule).lineSpacing(3)
                Text("开始提醒后，可在主面板的「特别关注」中选择联系人。" + ReminderPrivacy.priority).lineSpacing(3)
                Label(ReminderPrivacy.hidden,systemImage:"lock.shield.fill").fontWeight(.medium)
            }.font(.system(size:13)).padding(15).frame(maxWidth:.infinity,alignment:.leading)
                .fixedSize(horizontal:false,vertical:true)
                .background(jade.opacity(0.105),in:RoundedRectangle(cornerRadius:13))
            if m.legacyRunning { Feedback(text:"检测到旧版服务，可能仍在转发全文。请停用旧版。") }
            Group {
                HStack { Text("跳过免打扰对话"); Spacer(); Toggle("免打扰过滤",isOn:$m.filterMuted).labelsHidden() }
                HStack { Text("提醒期间防止休眠，允许熄屏"); Spacer(); Toggle("防止休眠",isOn:$m.keepAwake).labelsHidden() }
                HStack { Text("登录 Mac 后自动启动"); Spacer(); Toggle("登录时启动",isOn:$autostart).labelsHidden() }
            }.toggleStyle(.switch).controlSize(.small).font(.system(size:13))
            Divider()
            Toggle("我已核对目标群，同意按以上范围发送提醒",isOn:$consent).toggleStyle(.checkbox)
            if !m.issue.isEmpty { Feedback(text:m.issue) }
            HStack {
                Button("上一步"){ m.phase = .target }.buttonStyle(QuietButton())
                Spacer()
                Button("开始提醒"){ m.confirm(autostart) }.buttonStyle(ActionStyle()).disabled(!consent)
            }
        }.padding(.horizontal,43)
    }
}

struct ProxySheet: View {
    @ObservedObject var m: BridgeModel
    @State var draft: ProxySettings
    private var valid: Bool {
        do { _ = try draft.resolve(); return true } catch { return false }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Text("Telegram 代理").font(.system(size:20,weight:.bold))
            Picker("代理类型",selection:$draft.mode) {
                ForEach(ProxyMode.allCases,id:\.self){ Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if draft.mode == .http || draft.mode == .socks5 {
                HStack {
                    TextField("主机",text:$draft.host).textFieldStyle(.roundedBorder)
                    TextField("端口",text:$draft.port).textFieldStyle(.roundedBorder).frame(width:105)
                }.controlSize(.large)
                Text("填写代理软件显示的地址和端口。仅支持免认证代理。").foregroundStyle(.secondary)
            } else {
                Label(draft.label,systemImage:"network").fontWeight(.medium).lineLimit(2)
                Text("自动读取系统 SOCKS 或 HTTP 代理。使用 VPN 或 TUN 时可选直连。PAC 脚本请改用手动端口。").foregroundStyle(.secondary).lineSpacing(3)
            }
            Text("仅用于连接 Telegram，企业微信提醒使用系统网络。").font(.system(size:12)).foregroundStyle(.secondary)
            if !valid { Feedback(text:"请检查主机地址和端口，或改用手动代理。") }
            Feedback(text:m.probeResult,good:m.probeOK)
            HStack {
                Button(m.probing ? "正在测试…" : "测试连接") { m.probe(draft) }.buttonStyle(QuietButton()).disabled(m.probing || !valid)
                Spacer()
                Button("取消"){ m.showProxy = false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("保存"){ m.useProxy(draft); m.showProxy = false }.buttonStyle(ActionStyle(small:true)).disabled(!valid)
            }
        }.frame(width:399,alignment:.leading).padding(28)
        .onChange(of:draft){ _ in m.cancelProbe() }.onDisappear { m.cancelProbe() }
    }
}
