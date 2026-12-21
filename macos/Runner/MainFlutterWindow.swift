import Cocoa
import FlutterMacOS
import firebase_messaging

class MainFlutterWindow: NSWindow {
  private var callAudio: MacCallAudio?
  private var searchChannel: FlutterMethodChannel?

  // AppKit can route Command shortcuts to the current text responder before
  // Flutter sees a key event. Handle just Command-K in this window.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
    guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k",
          let searchChannel else {
      return super.performKeyEquivalent(with: event)
    }
    if !event.isARepeat {
      searchChannel.invokeMethod("focusSearch", arguments: nil)
    }
    return true
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // Keep the local notification delegate in Firebase's forwarding chain.
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    callAudio = MacCallAudio(messenger: flutterViewController.engine.binaryMessenger)

    searchChannel = FlutterMethodChannel(
      name: "hobcrew/search", binaryMessenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
