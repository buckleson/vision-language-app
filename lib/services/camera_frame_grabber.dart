import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'contracts.dart';

/// Longest image side sent to the VLM. llamadart 0.27 has no image-token cap,
/// so we bound vision-encoder cost here (LFM3-VL is benchmarked at 512x512).
const int maxImageSide = 512;
const int _jpegQuality = 85;

/// Decodes [bytes], scales so the longest side is <= [maxImageSide] px and
/// re-encodes as JPEG. Never upscales. Returns [bytes] unchanged if they can't
/// be decoded. Top-level so it can run in an isolate via `compute`; use it for
/// gallery attachments too.
Uint8List downscaleImage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  final img.Image sized;
  if (decoded.width >= decoded.height) {
    sized = decoded.width > maxImageSide
        ? img.copyResize(decoded, width: maxImageSide)
        : decoded;
  } else {
    sized = decoded.height > maxImageSide
        ? img.copyResize(decoded, height: maxImageSide)
        : decoded;
  }
  return Uint8List.fromList(img.encodeJpg(sized, quality: _jpegQuality));
}

/// [FrameGrabber] that takes a still picture from a [CameraController].
/// Concurrent calls are serialized.
class CameraFrameGrabber implements FrameGrabber {
  CameraFrameGrabber(this._controller);

  final CameraController _controller;
  Future<void> _tail = Future<void>.value();

  @override
  Future<Uint8List> captureFrame() {
    final result = _tail.then((_) => _capture());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Uint8List> _capture() async {
    final file = await _controller.takePicture();
    final bytes = await file.readAsBytes();
    return compute(downscaleImage, bytes);
  }
}
