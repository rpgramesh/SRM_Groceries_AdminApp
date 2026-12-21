// Web/desktop stub: ML Kit OCR is Android/iOS only.

bool get ocrSupported => false;

/// Always null on web. Admin pastes the bill text or loads the
/// sample bill instead; the review/import flow is identical.
Future<String?> recognizeBillText(String imagePath) async => null;
