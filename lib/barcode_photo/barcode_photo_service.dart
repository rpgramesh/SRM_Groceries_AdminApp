// Still-photo barcode reading for the Admin Import page.
//
// Web uses the browser BarcodeDetector API when the browser provides
// it (unrestricted formats). Native/desktop return no codes here;
// the Import page then tries mobile_scanner analyzeImage and ML Kit
// OCR of the number printed under the bars. Nothing is faked when a
// platform cannot read the photo.

import 'dart:typed_data';

import 'barcode_photo_stub.dart'
    if (dart.library.js_interop) 'barcode_photo_web.dart' as impl;

/// Barcode values decoded from photo [bytes], or an empty list when
/// this platform/browser cannot decode a still photo.
Future<List<String>> detectBarcodesInPhotoBytes(
  Uint8List bytes,
  String mimeType,
) =>
    impl.detectBarcodesInPhotoBytes(bytes, mimeType);
