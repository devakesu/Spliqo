import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let paymentAssistChannelName = "com.devakesu.apps.spliqo/payment_assist"
  private var paymentAssistChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: paymentAssistChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handlePaymentAssistCall(call: call, result: result)
    }
    paymentAssistChannel = channel
  }

  private func handlePaymentAssistCall(
    call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "getInstalledUpiApps":
      result(detectInstalledUpiApps())

    case "launchUpiApp":
      guard
        let args = call.arguments as? [String: Any],
        let scheme = args["id"] as? String,
        !scheme.isEmpty,
        let url = URL(string: "\(scheme)://")
      else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      }

    case "showPaymentNotification":
      guard
        let args = call.arguments as? [String: Any],
        let sessionId = args["sessionId"] as? String,
        let headerLabel = args["headerLabel"] as? String,
        let formattedAmount = args["formattedAmount"] as? String,
        let subtitle = args["subtitle"] as? String,
        !sessionId.isEmpty,
        !formattedAmount.isEmpty
      else {
        result(false)
        return
      }
      showPaymentNotification(
        sessionId: sessionId,
        headerLabel: headerLabel,
        formattedAmount: formattedAmount,
        subtitle: subtitle,
        result: result
      )

    case "cancelPaymentNotification":
      if
        let args = call.arguments as? [String: Any],
        let sessionId = args["sessionId"] as? String,
        !sessionId.isEmpty
      {
        let identifier = "spliqo_pay_\(sessionId)"
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
      }
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func detectInstalledUpiApps() -> [[String: Any]] {
    let candidates: [(scheme: String, name: String, group: String)] = [
      ("tez", "Google Pay", "gpay"),
      ("gpay", "Google Pay", "gpay"),
      ("phonepe", "PhonePe", "phonepe"),
      ("paytmmp", "Paytm", "paytm"),
      ("bhim", "BHIM", "bhim"),
      ("credpay", "CRED", "cred"),
      ("amazonpay", "Amazon Pay", "amazonpay"),
    ]

    var seenGroups = Set<String>()
    var apps: [[String: Any]] = []

    for candidate in candidates {
      guard !seenGroups.contains(candidate.group) else { continue }
      guard let url = URL(string: "\(candidate.scheme)://") else { continue }
      if UIApplication.shared.canOpenURL(url) {
        seenGroups.insert(candidate.group)
        apps.append([
          "id": candidate.scheme,
          "name": candidate.name,
        ])
      }
    }

    return apps
  }

  // SECURITY: Never include raw UPI IDs or phone numbers in notification content.
  private func showPaymentNotification(
    sessionId: String,
    headerLabel: String,
    formattedAmount: String,
    subtitle: String,
    result: @escaping FlutterResult
  ) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else {
        DispatchQueue.main.async { result(false) }
        return
      }

      let content = UNMutableNotificationContent()
      content.title = "Pay \(formattedAmount) • \(headerLabel)"
      content.body = subtitle
      content.sound = .default
      if #available(iOS 15.0, *) {
        content.interruptionLevel = .timeSensitive
      }

      let identifier = "spliqo_pay_\(sessionId)"
      let request = UNNotificationRequest(
        identifier: identifier,
        content: content,
        trigger: nil
      )
      center.add(request) { error in
        DispatchQueue.main.async {
          result(error == nil)
        }
      }
    }
  }
}
