import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
// `image` is a transitive dependency (via camera/image_picker); pubspec is frozen.
import 'package:image/image.dart' as img;

import 'contracts.dart';

const int _maxSide = 1024;
const int _jpegQuality = 85;

/// Decodes [bytes], scales so the longest side is <= 1024 px, re-encodes JPEG.
/// Top-level so it can run in an isolate. Returns [bytes] if decoding fails.
Uint8List _downscale(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  final img.Image sized;
  if (decoded.width >= decoded.height) {
    sized = decoded.width > _maxSide
        ? img.copyResize(decoded, width: _maxSide)
        : decoded;
  } else {
    sized = decoded.height > _maxSide
        ? img.copyResize(decoded, height: _maxSide)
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
    return compute(_downscale, bytes);
  }
}
