import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// How many clicks of the present series main.dart had no use for. The first
  /// click may have moved a button away from under the second one.
  private var freeClicks = 0

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    // The app's own color goes up to the edge. The title bar still moves the
    // window, and main.dart keeps its 28 points free.
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.setContentSize(NSSize(width: 1080, height: 760))
    self.contentMinSize = NSSize(width: 380, height: 560)
    self.center()
    // Opens where it was closed.
    self.setFrameAutosaveName("Canto")

    RegisterGeneratedPlugins(registry: flutterViewController)

    // main.dart reports clicks on the empty parts of the bar below the title bar.
    FlutterMethodChannel(
      name: "canto/window", binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "barClicked" else { return result(FlutterMethodNotImplemented) }
      if let window = self {
        window.freeClicks += 1
        if window.freeClicks == 2 { window.titleBarDoubleClicked() }
      }
      result(nil)
    }

    super.awakeFromNib()
  }

  /// Flutter's view fills the title bar and takes every click there, so macOS
  /// does not notice a double click on it by itself.
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown || event.type == .leftMouseUp {
      if event.type == .leftMouseDown && event.clickCount == 1 { freeClicks = 0 }
      if event.clickCount == 2 && isOnTitleBar(event.locationInWindow) {
        if event.type == .leftMouseUp { titleBarDoubleClicked() }
        return
      }
    }
    super.sendEvent(event)
  }

  private func isOnTitleBar(_ point: NSPoint) -> Bool {
    guard point.y >= contentLayoutRect.maxY else { return false }
    let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    return !buttons.contains { type in
      guard let button = standardWindowButton(type) else { return false }
      return button.convert(button.bounds, to: nil).insetBy(dx: -4, dy: -4).contains(point)
    }
  }

  /// Does what is chosen under System Settings, Desktop & Dock.
  private func titleBarDoubleClicked() {
    if styleMask.contains(.fullScreen) { return }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize": performMiniaturize(nil)
    case "None": break
    default: performZoom(nil)
    }
  }
}
