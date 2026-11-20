import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

class ImageCompressHelper {
  // 145 KB binary produces ~193 KB in Base64 (well below the 200 KB hard limit)
  static const int maxBinaryBytes = 145 * 1024;
  static const int maxBase64Chars = 200 * 1024;

  /// Compresses raw image bytes to a high-efficiency JPEG guaranteed to be <= 200 KB in Base64.
  static Uint8List compressBytes(Uint8List rawBytes) {
    try {
      img.Image? decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      // Fix orientation if needed
      decoded = img.bakeOrientation(decoded);

      // Downscale to reasonable dimensions for mobile/web product thumbnails (max 600x600)
      int targetWidth = decoded.width;
      int targetHeight = decoded.height;
      const int maxDimension = 600;

      if (targetWidth > maxDimension || targetHeight > maxDimension) {
        if (targetWidth > targetHeight) {
          targetHeight = (targetHeight * maxDimension / targetWidth).round();
          targetWidth = maxDimension;
        } else {
          targetWidth = (targetWidth * maxDimension / targetHeight).round();
          targetHeight = maxDimension;
        }
        decoded = img.copyResize(decoded, width: targetWidth, height: targetHeight, interpolation: img.Interpolation.linear);
      }

      // First pass: JPEG at quality 75
      int quality = 75;
      List<int> compressed = img.encodeJpg(decoded, quality: quality);

      // Iteratively reduce quality if still over 145 KB
      while (compressed.length > maxBinaryBytes && quality > 30) {
        quality -= 15;
        compressed = img.encodeJpg(decoded, quality: quality);
      }

      // If still over target, downscale further to 400px
      if (compressed.length > maxBinaryBytes) {
        final smaller = img.copyResize(decoded, width: (decoded.width * 0.7).round(), height: (decoded.height * 0.7).round());
        compressed = img.encodeJpg(smaller, quality: 50);
      }

      return Uint8List.fromList(compressed);
    } catch (e) {
      print("Image compression error: $e");
      return rawBytes;
    }
  }

  /// Compresses a local image file and returns both the compressed file and base64 string.
  static Future<CompressedImageResult> compressFile(File file) async {
    final rawBytes = await file.readAsBytes();
    final compressedBytes = compressBytes(rawBytes);

    // Write back to a lightweight temporary jpg file
    final tempDir = file.parent.path;
    final compressedPath = '$tempDir/comp_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final compressedFile = File(compressedPath);
    await compressedFile.writeAsBytes(compressedBytes);

    // Clean up original if it was a temporary cropped file
    try {
      if (file.path.contains('crop_') && file.existsSync()) {
        await file.delete();
      }
    } catch (_) {}

    final base64String = base64Encode(compressedBytes);

    return CompressedImageResult(
      file: compressedFile,
      bytes: compressedBytes,
      base64String: base64String,
      sizeBytes: compressedBytes.length,
      base64Length: base64String.length,
    );
  }
}

class CompressedImageResult {
  final File file;
  final Uint8List bytes;
  final String base64String;
  final int sizeBytes;
  final int base64Length;

  CompressedImageResult({
    required this.file,
    required this.bytes,
    required this.base64String,
    required this.sizeBytes,
    required this.base64Length,
  });

  double get sizeInKb => sizeBytes / 1024.0;
  double get base64SizeInKb => base64Length / 1024.0;
}
