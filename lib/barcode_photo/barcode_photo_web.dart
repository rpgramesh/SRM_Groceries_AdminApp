import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// Browser BarcodeDetector still-photo decoding, unrestricted
/// formats. Returns an empty list when the browser does not provide
/// BarcodeDetector (the Import page then asks staff to type the
/// printed number instead of pretending the photo was read).
Future<List<String>> detectBarcodesInPhotoBytes(
  Uint8List bytes,
  String mimeType,
) async {
  try {
    if (!globalContext.has('BarcodeDetector')) {
      return const <String>[];
    }
    final detectorConstructor =
        globalContext.getProperty<JSFunction?>('BarcodeDetector'.toJS);
    final blobConstructor =
        globalContext.getProperty<JSFunction?>('Blob'.toJS);
    if (detectorConstructor == null || blobConstructor == null) {
      return const <String>[];
    }

    final parts = <JSAny>[bytes.toJS].toJS;
    final options = <String, String>{
      'type': mimeType.isEmpty ? 'image/jpeg' : mimeType,
    }.jsify();
    final blob =
        blobConstructor.callAsConstructor<JSObject>(parts, options);
    final detector = detectorConstructor.callAsConstructor<JSObject>();
    final detected =
        detector.callMethod<JSAny?>('detect'.toJS, blob);
    if (detected == null) return const <String>[];
    final results = await (detected as JSPromise<JSAny?>).toDart;
    if (results == null) return const <String>[];

    final codes = <String>[];
    for (final item in (results as JSArray<JSAny?>).toDart) {
      if (item == null) continue;
      final raw =
          (item as JSObject).getProperty<JSString?>('rawValue'.toJS);
      final value = raw?.toDart.trim() ?? '';
      if (value.isNotEmpty && !codes.contains(value)) codes.add(value);
    }
    return codes;
  } catch (_) {
    // Unsupported browser, undecodable photo, or a detector error:
    // the caller falls through to OCR/manual entry honestly.
    return const <String>[];
  }
}
