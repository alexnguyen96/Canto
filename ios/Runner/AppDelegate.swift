import AVKit
import BackgroundTasks
import Flutter
import MediaPlayer
import UIKit
import UserNotifications
import background_downloader
import connectivity_plus
import flutter_secure_storage_darwin

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    CantoSystem.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // The run without a screen makes room for the one with it.
    CantoSystem.shared.stopLooking()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CantoViews") else {
      return
    }
    registrar.register(InkViews(airplay), withId: "canto/airplay")
    registrar.register(InkViews(volume), withId: "canto/volume")
    CantoSystem.shared.attach(registrar.messenger())
  }
}

/// Notices of new episodes, and looking for them while the app is closed. See
/// lib/device/device.dart.
private final class CantoSystem: NSObject, UNUserNotificationCenterDelegate {
  static let shared = CantoSystem()
  private static let look = "dev.canto.canto.look"

  /// To the app with its screens, once it runs.
  private var channel: FlutterMethodChannel?

  /// A notice was tapped before the app was there to hear of it.
  private var tapped: String?

  /// Runs without a screen, and what to do once it is through.
  private var engine: FlutterEngine?
  private var finish: ((Bool) -> Void)?

  func start() {
    UNUserNotificationCenter.current().delegate = self
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.look, using: .main) {
      [weak self] task in
      self?.look(task)
    }
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "canto/system", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.answer(call, result) }
    self.channel = channel
    if let tapped {
      channel.invokeMethod("open", arguments: tapped)
      self.tapped = nil
    }
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "watch":
      schedule()
      result(nil)
    case "ask":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
        allowed, _ in
        DispatchQueue.main.async { result(allowed) }
      }
    case "notify":
      for notice in call.arguments as? [[String: String]] ?? [] { show(notice) }
      result(nil)
    case "done":
      result(nil)
      finish?(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func show(_ notice: [String: String]) {
    let content = UNMutableNotificationContent()
    content.title = notice["title"] ?? ""
    content.body = notice["text"] ?? ""
    content.sound = .default
    content.userInfo = ["open": notice["open"] ?? ""]
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: notice["id"] ?? "", content: content, trigger: nil))
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let open = response.notification.request.content.userInfo["open"] as? String {
      if let channel { channel.invokeMethod("open", arguments: open) } else { tapped = open }
    }
    completionHandler()
  }

  // Looking for new episodes. The system decides when; this only asks.

  private func schedule() {
    let request = BGAppRefreshTaskRequest(identifier: Self.look)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 45 * 60)
    try? BGTaskScheduler.shared.submit(request)
  }

  private func look(_ task: BGTask) {
    schedule()
    finish = { [weak self] good in
      self?.finish = nil
      self?.engine?.destroyContext()
      self?.engine = nil
      task.setTaskCompleted(success: good)
    }
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.finish?(false) }
    }
    if let channel {
      // The app only sleeps.
      channel.invokeMethod("refresh", arguments: nil) { [weak self] _ in self?.finish?(true) }
      return
    }
    let engine = FlutterEngine(name: "look", project: nil, allowHeadlessExecution: true)
    guard
      engine.run(withEntrypoint: "lookForEpisodes", libraryURI: "package:canto/main.dart")
    else {
      finish?(false)
      return
    }
    self.engine = engine
    // Only what it needs: the player's plugins expect to be the only ones.
    if let r = engine.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") {
      FlutterSecureStorageDarwinPlugin.register(with: r)
    }
    if let r = engine.registrar(forPlugin: "BackgroundDownloaderPlugin") {
      BackgroundDownloaderPlugin.register(with: r)
    }
    if let r = engine.registrar(forPlugin: "ConnectivityPlusPlugin") {
      ConnectivityPlusPlugin.register(with: r)
    }
    FlutterMethodChannel(name: "canto/system", binaryMessenger: engine.binaryMessenger)
      .setMethodCallHandler { [weak self] call, result in self?.answer(call, result) }
  }

  func stopLooking() {
    finish?(false)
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
