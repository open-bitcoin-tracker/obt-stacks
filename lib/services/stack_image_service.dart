import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

import 'platform_device.dart';

/// Thrown when the picked image can't be decoded or processed.
class StackImagePickFailure implements Exception {
  StackImagePickFailure(this.message);
  final String message;
  @override
  String toString() => 'StackImagePickFailure: $message';
}

/// Normalized crop rectangle in `0..1` coordinates relative to the oriented
/// source image dimensions.
class NormalizedCropRect {
  const NormalizedCropRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;
}

// Reject files larger than this before passing to the decoder to guard against
// accidental huge gallery picks.
const int _maxSourceBytes = 25 * 1024 * 1024;
const double _maxPickDimension = 2048;

// Output dimensions: square, ~14-34 KB base64 at JPEG quality 85.
const int _outputSize = 256;
const int _jpegQuality = 85;

/// Open the system gallery and return the picked file's raw bytes, or null
/// if the user cancelled. Throws [StackImagePickFailure] if the file is over
/// [_maxSourceBytes].
Future<Uint8List?> pickStackImageBytes({ImagePicker? picker}) async {
  final p = picker ?? ImagePicker();
  final XFile? picked = await p.pickImage(
    source: ImageSource.gallery,
    maxWidth: _maxPickDimension,
    maxHeight: _maxPickDimension,
  );
  if (picked == null) return null;
  final Uint8List bytes = await picked.readAsBytes();
  if (bytes.length > _maxSourceBytes) {
    throw StackImagePickFailure('source image too large');
  }
  return bytes;
}

/// Crop [sourceBytes] to [cropRect], resize to [_outputSize] square,
/// JPEG-encode at [_jpegQuality] off the UI thread on Android, and return
/// base64.
Future<String> cropAndEncodeStackImage(
  Uint8List sourceBytes,
  NormalizedCropRect cropRect,
) async {
  final jpeg = await PlatformDevice.processStackImage(
    bytes: sourceBytes,
    cropLeft: cropRect.left,
    cropTop: cropRect.top,
    cropWidth: cropRect.width,
    cropHeight: cropRect.height,
    outputSize: _outputSize,
    quality: _jpegQuality,
  );
  if (jpeg == null || jpeg.isEmpty) {
    throw StackImagePickFailure('could not decode image');
  }
  return base64Encode(jpeg);
}
