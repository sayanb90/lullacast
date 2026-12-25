import AVFoundation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var background: BackgroundChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // So that the Silence button on a notice reaches us.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LullacastBackground") {
      background = BackgroundChannel(messenger: registrar.messenger())
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == BackgroundChannel.silenceAction {
      background?.silence()
    }
    completionHandler()
  }
}

/// What the Dart side can ask of iOS. The other half is lib/link/background.dart.
final class BackgroundChannel {
  static let silenceAction = "silence"
  /// The live status and "Lullacast has stopped" share one identifier, so if iOS ends the app,
  /// the second replaces a "Listening" that is no longer true.
  private static let status = "status"
  private static let alert = "alert"

  private let channel: FlutterMethodChannel
  private let center = UNUserNotificationCenter.current()
  private var latest: (title: String, text: String)?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "lullacast/background", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.onCall(call, result) }
    NotificationCenter.default.addObserver(
      self, selector: #selector(leftScreen),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(cameBack),
      name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  func silence() {
    channel.invokeMethod("silence", arguments: nil)
  }

  private func onCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]
    let title = arguments["title"] as? String ?? ""
    let text = arguments["text"] as? String ?? ""
    switch call.method {
    case "start":
      // iOS allows no camera in the background, so a Station has to stay on screen.
      guard arguments["role"] as? String == "caregiver" else { return result(false) }
      latest = (title, text)
      center.requestAuthorization(options: [.alert, .sound]) { _, _ in
        // Sound carries on either way; this only decides whether notices can be seen.
        DispatchQueue.main.async { result(true) }
      }
      return
    case "update":
      latest = (title, text)
      showStatus()
    case "stop":
      latest = nil
      center.removePendingNotificationRequests(withIdentifiers: [Self.status])
      center.removeDeliveredNotifications(withIdentifiers: [Self.status])
    case "alert":
      showAlert(title: title, text: text, silence: arguments["silence"] as? String)
    case "clearAlert":
      center.removeDeliveredNotifications(withIdentifiers: [Self.alert])
    case "renew":
      renew(title: title, text: text, seconds: arguments["seconds"] as? Int ?? 120)
    case "forget":
      center.removePendingNotificationRequests(withIdentifiers: [Self.status])
    case "alarmVolume":
      return result(Double(AVAudioSession.sharedInstance().outputVolume))
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  @objc private func leftScreen() { showStatus() }

  @objc private func cameBack() {
    center.removeDeliveredNotifications(withIdentifiers: [Self.status])
  }

  private func showStatus() {
    guard let latest, UIApplication.shared.applicationState == .background else { return }
    let content = Self.content(latest.title, latest.text)
    content.interruptionLevel = .passive
    // Adding this replaces the pending "stopped" notice, which the next renewal puts back.
    center.add(UNNotificationRequest(identifier: Self.status, content: content, trigger: nil))
    channel.invokeMethod("renewNow", arguments: nil)
  }

  private func showAlert(title: String, text: String, silence: String?) {
    let content = Self.content(title, text)
    content.interruptionLevel = .timeSensitive
    if let silence {
      let action = UNNotificationAction(identifier: Self.silenceAction, title: silence)
      center.setNotificationCategories([
        UNNotificationCategory(identifier: Self.alert, actions: [action], intentIdentifiers: [])
      ])
      content.categoryIdentifier = Self.alert
    }
    center.add(UNNotificationRequest(identifier: Self.alert, content: content, trigger: nil))
  }

  /// Leaves a notice with iOS that goes off unless it is renewed first. An app cannot report its
  /// own death, and swiping an iPhone app away ends it.
  private func renew(title: String, text: String, seconds: Int) {
    let content = Self.content(title, text)
    content.sound = .default
    content.interruptionLevel = .timeSensitive
    let trigger = UNTimeIntervalNotificationTrigger(
      timeInterval: TimeInterval(max(seconds, 1)), repeats: false)
    center.add(UNNotificationRequest(identifier: Self.status, content: content, trigger: trigger))
  }

  private static func content(_ title: String, _ text: String) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    return content
  }
}
