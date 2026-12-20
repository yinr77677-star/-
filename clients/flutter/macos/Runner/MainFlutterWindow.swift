import Cocoa
import FlutterMacOS
import IOKit.pwr_mgt
import ServiceManagement
import UserNotifications

class MainFlutterWindow: NSWindow, UNUserNotificationCenterDelegate {
  private var powerAssertion: IOPMAssertionID = 0

  override func awakeFromNib() {
    let controller = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = controller
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: controller)
    let channel = FlutterMethodChannel(
      name: "app.messagebridge.desktop/services",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "closed", message: nil, details: nil))
        return
      }
      self.handle(call, result: result)
    }
    UNUserNotificationCenter.current().delegate = self
    super.awakeFromNib()
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getAutoStart", "setAutoStart":
      guard #available(macOS 13.0, *) else {
        result(FlutterError(code: "unsupported", message: nil, details: nil))
        return
      }
      let service = SMAppService.mainApp
      if call.method == "getAutoStart" {
        result(service.status == .enabled)
        return
      }
      do {
        if call.arguments as? Bool == true {
          if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
          } else if service.status != .enabled {
            try service.register()
          }
        } else if service.status == .enabled || service.status == .requiresApproval {
          try service.unregister()
        }
        result(nil)
      } catch {
        result(FlutterError(code: "login-item", message: nil, details: nil))
      }
    case "setAwake":
      let enabled = call.arguments as? Bool == true
      var code = kIOReturnSuccess
      if enabled && powerAssertion == 0 {
        code = IOPMAssertionCreateWithName(
          "PreventUserIdleSystemSleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
          "MessageBridge reminders" as CFString, &powerAssertion
        )
      } else if !enabled && powerAssertion != 0 {
        code = IOPMAssertionRelease(powerAssertion)
        powerAssertion = 0
      }
      if code == kIOReturnSuccess {
        result(nil)
      } else {
        result(FlutterError(code: "sleep-policy", message: nil, details: nil))
      }
    case "requestNotificationPermission":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "notify":
      guard let values = call.arguments as? [String: String],
            let title = values["title"], let body = values["body"] else {
        result(FlutterError(code: "invalid-notice", message: nil, details: nil))
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      let request = UNNotificationRequest(
        identifier: UUID().uuidString, content: content, trigger: nil
      )
      UNUserNotificationCenter.current().add(request) { error in
        DispatchQueue.main.async {
          if error != nil {
            result(FlutterError(code: "notification", message: nil, details: nil))
          } else {
            result(nil)
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      self?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      completionHandler()
    }
  }
}
