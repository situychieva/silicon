import Flutter
import UIKit
import Vision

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
    let messenger = engineBridge.applicationRegistrar.messenger()
    let receiptChannel = FlutterMethodChannel(
      name: "packcheck/receipt_ocr", binaryMessenger: messenger,
      codec: FlutterStandardMethodCodec.sharedInstance(),
      taskQueue: messenger.makeBackgroundTaskQueue?())
    receiptChannel.setMethodCallHandler { call, result in
      guard call.method == "recognize" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let bytes = call.arguments as? FlutterStandardTypedData,
        let image = CIImage(data: bytes.data, options: [.applyOrientationProperty: true])
      else {
        result(FlutterError(code: "image", message: nil, details: nil))
        return
      }

      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.automaticallyDetectsLanguage = true
      request.usesLanguageCorrection = false
      do {
        try VNImageRequestHandler(ciImage: image).perform([request])
        result((request.results ?? []).map { observation -> [String: Any] in
          let candidate = observation.topCandidates(1).first
          let box = observation.boundingBox
          // Both platforms return normalized bounds from the top left.
          return [
            "text": candidate?.string ?? "", "confidence": candidate?.confidence ?? 0,
            "left": box.minX, "top": 1 - box.maxY, "right": box.maxX, "bottom": 1 - box.minY,
          ]
        })
      } catch {
        result(FlutterError(code: "recognition", message: nil, details: nil))
      }
    }

    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ScreenOrientation")
    else { return }
    // Packing locks camera capture to the side the screen is shown in.
    // Flutter does not expose which side that is.
    let channel = FlutterMethodChannel(
      name: "packcheck/screen_orientation", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "get" else { return result(FlutterMethodNotImplemented) }
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene =
        scenes.first { $0.activationState == .foregroundActive }
        ?? scenes.first { $0.activationState == .foregroundInactive }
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
