import 'dart:typed_data';

/// Native/desktop: still-photo decoding is handled by
/// mobile_scanner analyzeImage plus OCR in the Import page.
Future<List<String>> detectBarcodesInPhotoBytes(
  Uint8List bytes,
  String mimeType,
) async =>
    const <String>[];
