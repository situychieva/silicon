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

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    let channel = FlutterMethodChannel(
      name: "packcheck/receipt_ocr", binaryMessenger: messenger,
      codec: FlutterStandardMethodCodec.sharedInstance(),
      taskQueue: messenger.makeBackgroundTaskQueue?())
    channel.setMethodCallHandler { call, result in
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
  }
}
