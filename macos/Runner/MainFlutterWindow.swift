import Cocoa
import FlutterMacOS
import firebase_messaging

class MainFlutterWindow: NSWindow {
  private var callAudio: MacCallAudio?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // Keep the local notification delegate in Firebase's forwarding chain.
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    callAudio = MacCallAudio(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
