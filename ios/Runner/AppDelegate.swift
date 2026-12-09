import AVFoundation
import Flutter
import NaturalLanguage
import UIKit
import UserNotifications
import firebase_messaging

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // flutter_local_notifications: show banners in the foreground and report taps.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    // UIScene registers Flutter plugins after this callback returns.
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HobsBackgroundTime") {
      BackgroundTime.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HobsCallAudio") {
      let channel = FlutterMethodChannel(
        name: "hobcrew/call_audio", binaryMessenger: registrar.messenger())
      var callTone: AVAudioPlayer?
      channel.setMethodCallHandler { call, result in
        let session = AVAudioSession.sharedInstance()
        switch call.method {
        case "microphonePermission":
          let complete: (Bool) -> Void = { granted in
            DispatchQueue.main.async { result(granted) }
          }
          if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: complete)
          } else {
            session.requestRecordPermission(complete)
          }
        case "outputStatus":
          if session.currentRoute.outputs.isEmpty {
            result("unavailable")
          } else {
            result(session.outputVolume > 0 ? "ready" : "muted")
          }
        case "identifySpeechLanguages":
          let phrases = call.arguments as? [String] ?? []
          result(phrases.map { phrase -> Any in
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(phrase.prefix(600)))
            if let match = recognizer.languageHypotheses(withMaximum: 1).first,
              match.value >= 0.75
            {
              return match.key.rawValue
            }
            return NSNull()
          })
        case "startCallTone":
          callTone?.stop()
          callTone = nil
          guard let args = call.arguments as? [String: Any],
            let data = args["data"] as? FlutterStandardTypedData,
            let player = try? AVAudioPlayer(data: data.data), player.play()
          else {
            result(nil)
            return
          }
          callTone = player
          result(Int(ceil(player.duration * 1000)))
        case "stopCallTone":
          callTone?.stop()
          callTone = nil
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}

/// `hobs/background`: asks iOS for a little more time after the app leaves the
/// screen, so a Hob reply that is still streaming can finish and notify.
/// iOS ends it after roughly 30 seconds; this is not a keep-alive.
final class BackgroundTime: NSObject {
  private var task: UIBackgroundTaskIdentifier = .invalid

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "hobs/background", binaryMessenger: registrar.messenger())
    let instance = BackgroundTime()
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "begin":
        instance.begin()
        result(nil)
      case "end":
        instance.end()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func begin() {
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "hob-reply") { [weak self] in
      self?.end()
    }
  }

  private func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
