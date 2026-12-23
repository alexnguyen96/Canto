import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1120, height: 780))
    self.contentMinSize = NSSize(width: 380, height: 560)
    self.center()
    // Opens where it was closed.
    self.setFrameAutosaveName("Canto")

    RegisterGeneratedPlugins(registry: flutterViewController)
    CantoSystem.shared.attach(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
