// Bill-photo OCR via Google ML Kit (Android/iOS only).
// This file is compiled wherever dart:io exists, which includes
// Windows/macOS desktop, so support is decided at runtime by
// platform: desktop returns false/null and Admin pastes bill text.

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

bool get ocrSupported =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Read all text from a bill photo (Android/iOS). Returns null on
/// desktop/web or when nothing could be read.
Future<String?> recognizeBillText(String imagePath) async {
  if (!ocrSupported) return null;
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final input = InputImage.fromFilePath(imagePath);
    final result = await recognizer.processImage(input);
    final text = result.text.trim();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  } finally {
    await recognizer.close();
  }
}
