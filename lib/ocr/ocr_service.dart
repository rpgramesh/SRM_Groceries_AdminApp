// Bill photo OCR, isolated behind conditional imports so the
// Flutter Web / Chrome build never pulls in ML Kit (Android/iOS only).
//
// Mobile (dart:io): google_mlkit_text_recognition reads the photo.
// Web/other: ocrSupported is false and Admin pastes bill text instead.
// OCR results are never faked: unsupported means an honest message.

export 'ocr_stub.dart' if (dart.library.io) 'ocr_mobile.dart';
