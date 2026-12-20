import Cocoa
import SwiftUI
import ServiceManagement

// A publisher can provision this Mac for development without distributing
// any credentials. No command-line argument or log contains the API pair.
signal(SIGPIPE, SIG_IGN)
if CommandLine.arguments.count == 2 {
    let action = CommandLine.arguments[1]
    if action == "--check-trial" {
        guard AppEdition.trial, Vault.service == "app.messagebridge.mac.trial.v1",
              Bundle.main.url(forResource:"Application", withExtension:"json") != nil,
              (try? ClientID.load())?.valid == true else { exit(3) }
        print("Trial configuration verified.")
        exit(0)
    } else if action == "--install-local-api" {
        do {
            guard !AppEdition.trial, Bundle.main.url(forResource:"Application", withExtension:"json") == nil else { exit(2) }
            let bytes = FileHandle.standardInput.readDataToEndOfFile()
            let value = try JSONDecoder().decode(ClientID.self, from:bytes)
            guard value.valid else { exit(3) }
            try Vault.put(value,account:"local-development")
            let check = try ClientID.load()
            guard check?.api_id == value.api_id && check?.api_hash == value.api_hash else { exit(4) }
            print("Local app credential verified in Keychain.")
            exit(0)
        } catch { fputs("Keychain provisioning failed.\n",stderr); exit(5) }
    } else if action == "--check-local-api" {
        guard (try? ClientID.load())?.valid == true else { exit(3) }
        print("Application credential found."); exit(0)
    } else if action == "--check-engine" {
        let p = Process()
        p.executableURL = Engine.binary; p.arguments = ["--self-test"]
        do { try p.run(); p.waitUntilExit(); exit(p.terminationStatus) }
        catch { exit(7) }
    } else if action == "--check-qr" {
        // Local integration check. No account login, screenshot or QR data is returned.
        guard let id = try? ClientID.load(), id.valid else { exit(3) }
        var cfg: Packet = ["cmd":"login","api_id":id.api_id,"api_hash":id.api_hash]
        do { if let route = try ProxySettings.load().resolve() { cfg["proxy"] = route.packet } }
        catch { exit(6) }
        let e = Engine()
        var result: Int32 = 8
        do {
            try e.start(cfg, event: { event in
                guard let k = event["event"] as? String else {return}
                if k == "qr", let u = event["url"] as? String, u.hasPrefix("tg://login?token="), BridgeModel.makeQR(u) != nil {
                    print("Login QR received and rendered. No login was performed.")
                    result = 0
                } else { print("Login probe: " + (event["code"] as? String ?? "unavailable")) }
                e.stop()
            }, ended:{ exit(result) })
        } catch { exit(9) }
        DispatchQueue.main.asyncAfter(deadline:.now()+70) { e.stop(); exit(10) }
        RunLoop.main.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var window: NSWindow!
    private var item: NSStatusItem!
    private var model = BridgeModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let root = NSMenuItem()
            menu.addItem(root)
            let sm = NSMenu(title:title)
            root.submenu = sm
            return sm
        }
        let app = submenu("消息桥")
        app.addItem(withTitle:"关于消息桥",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"退出消息桥",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = submenu("编辑")
        for (title, selector, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:title,action:Selector(selector),keyEquivalent:key)
        }
        NSApp.mainMenu = menu
        let size = NSSize(width:800,height:548)
        window = NSWindow(contentRect:NSRect(origin:.zero,size:size), styleMask:[.titled,.closable,.miniaturizable], backing:.buffered, defer:false)
        window.isReleasedWhenClosed = false
        window.title = AppEdition.name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.delegate = self
        window.contentView = NSHostingView(rootView:Root(m:model))
        window.setContentSize(size)
        window.center()
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        model.menuUpdated = { [weak self] in self?.updateIcon() }
        model.protection.alerts.openApp = { [weak self] in self?.showJournal() }
        model.open()
        updateIcon()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if login && model.phase == .panel {
            NSApp.setActivationPolicy(.accessory)
        } else { present() }
    }
    func updateIcon() {
        let level = model.protection.severity
        let healthy = model.connection == .online && level == 0
        let name = level >= 2 ? "exclamationmark.triangle.fill" :
            (healthy ? "arrow.left.arrow.right.circle.fill" :
                (model.running ? "arrow.triangle.2.circlepath" : "arrow.left.arrow.right.circle"))
        let tint: NSColor = level >= 2 ? .systemRed : (healthy ? .systemGreen : .systemOrange)
        var image = NSImage(systemSymbolName:name,accessibilityDescription:"消息桥")
        if model.running { image = image?.withSymbolConfiguration(.init(paletteColors:[tint])) }
        image?.isTemplate = !model.running
        item.button?.image = image
        item.button?.toolTip = "消息桥 · " + model.connection.title
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        func entry(_ title:String, _ action:Selector?) {
            let entry = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            entry.target = self
        }
        entry("消息桥 · " + (model.phase == .panel ? model.connection.title : "等待设置"),nil)
        entry("打开消息桥",#selector(present))
        if model.phase == .panel {
            entry("特别关注",#selector(showFavorites))
            entry("运行日志",#selector(showJournal))
            entry("连接保护",#selector(showProtection))
            entry(model.reminderAction,#selector(toggle))
            if model.running { entry("重新连接",#selector(restart)) }
        }
        menu.addItem(.separator())
        entry("退出消息桥",#selector(quit))
    }
    @objc func present() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        model.refreshAutostart()
        if model.phase == .login && !model.needsPassword && model.qr == nil && !model.qrPending && model.issue.isEmpty {
            model.login()
        }
    }
    @objc func showJournal() {
        present()
        guard model.phase == .panel, !model.showTarget, !model.showProxy, !model.showLogout, !model.showProtection, !model.showFavorites else { return }
        model.openLogs()
    }
    @objc func showFavorites() {
        present()
        model.openFavorites()
    }
    @objc func showProtection() {
        present()
        guard model.phase == .panel, !model.showTarget, !model.showProxy, !model.showLogout, !model.showLogs, !model.showFavorites else { return }
        model.showProtection = true
    }
    @objc func toggle() { if model.running { model.stop() } else { model.start() } }
    @objc func restart() { model.start() }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { present(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func windowWillClose(_ notification: Notification) {
        if model.showFavorites { model.closeFavorites() }
        if model.phase == .login || model.phase == .setup {
            model.cancelLogin()
        }
        NSApp.setActivationPolicy(.accessory)
    }
    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
        NSStatusBar.system.removeStatusItem(item)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshAutostart()
        model.legacyRunning = model.oldServiceActive
        model.protection.refreshNotifications()
    }
}
if let identifier = Bundle.main.bundleIdentifier,
   let other = NSRunningApplication.runningApplications(withBundleIdentifier:identifier)
        .first(where:{ $0.processIdentifier != getpid() && !$0.isTerminated }) {
    NSWorkspace.shared.open(other.bundleURL ?? Bundle.main.bundleURL)
    exit(0)
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
