import AVKit
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CantoViews") else {
      return
    }
    registrar.register(InkViews(airplay), withId: "canto/airplay")
    registrar.register(InkViews(volume), withId: "canto/volume")
  }
}

/// The button that sends the sound to a speaker or a television.
private func airplay(_ ink: UIColor) -> UIView {
  let view = AVRoutePickerView()
  view.tintColor = ink
  view.activeTintColor = ink
  view.prioritizesVideoDevices = false
  return view
}

/// The iPhone's own volume, which its buttons change too.
private func volume(_ ink: UIColor) -> UIView {
  let view = MPVolumeView()
  view.showsRouteButton = false
  view.tintColor = ink
  let knob = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { context in
    ink.setFill()
    context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 12, height: 12))
  }
  view.setVolumeThumbImage(knob, for: .normal)
  for case let slider as UISlider in view.subviews {
    slider.minimumTrackTintColor = ink
    slider.maximumTrackTintColor = ink.withAlphaComponent(0.25)
  }
  return view
}

/// Makes system controls in the player's one colour, which Dart sends along.
private final class InkViews: NSObject, FlutterPlatformViewFactory {
  private let make: (UIColor) -> UIView

  init(_ make: @escaping (UIColor) -> UIView) {
    self.make = make
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    let argb = (args as? NSNumber)?.int64Value ?? 0xFF00_0000
    func part(_ shift: Int64) -> CGFloat { CGFloat((argb >> shift) & 0xFF) / 255 }
    let view = make(UIColor(red: part(16), green: part(8), blue: part(0), alpha: part(24)))
    view.frame = frame
    view.backgroundColor = .clear
    return InkView(view)
  }
}

private final class InkView: NSObject, FlutterPlatformView {
  private let content: UIView

  init(_ content: UIView) {
    self.content = content
  }

  func view() -> UIView { content }
}
