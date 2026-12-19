import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private var screenOrientation: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ScreenOrientation")
    else { return }
    // Packing locks camera capture to the side the screen is shown in.
    // Flutter does not expose which landscape side that is.
    let channel = FlutterMethodChannel(
      name: "packcheck/screen_orientation", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "get" else { return result(FlutterMethodNotImplemented) }
      let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
      switch scene?.interfaceOrientation {
      case .landscapeLeft?: result("landscapeLeft")
      case .landscapeRight?: result("landscapeRight")
      case .portrait?: result("portrait")
      case .portraitUpsideDown?: result("portraitUpsideDown")
      default: result(nil)
      }
    }
    screenOrientation = channel
  }
}
