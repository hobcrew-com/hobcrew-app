import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var callAudio: MacCallAudio?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    callAudio = MacCallAudio(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
