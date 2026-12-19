package uz.packcheck.packcheck

import android.graphics.BitmapFactory
import android.media.ExifInterface
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayInputStream

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(
            messenger, "packcheck/receipt_ocr", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "recognize") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                result.success(recognizeReceipt(call.arguments as ByteArray))
            } catch (_: Exception) {
                result.error("recognition", null, null)
            }
        }
    }

    // Runs on the serial background queue, including JPEG decode and inference.
    private fun recognizeReceipt(bytes: ByteArray): List<Map<String, Any>> {
        val exif = ExifInterface(ByteArrayInputStream(bytes))
        val rotation = when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270 -> 270
            else -> 0
        }
        val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size))
        try {
            val width = (if (rotation % 180 == 0) bitmap.width else bitmap.height).toDouble()
            val height = (if (rotation % 180 == 0) bitmap.height else bitmap.width).toDouble()
            val image = InputImage.fromBitmap(bitmap, rotation)
            val text = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).use {
                Tasks.await(it.process(image))
            }
            return text.textBlocks.flatMap { it.lines }.map { line ->
                val box = requireNotNull(line.boundingBox)
                mapOf(
                    "text" to line.text, "confidence" to line.confidence,
                    "left" to box.left / width, "top" to box.top / height,
                    "right" to box.right / width, "bottom" to box.bottom / height
                )
            }
        } finally {
            bitmap.recycle()
        }
    }
}
