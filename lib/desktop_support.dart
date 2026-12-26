// Desktop POS support (v8): Windows + macOS terminals, same Admin
// codebase as web/mobile. No extra packages: native runner code sets
// window title/size, this file only answers platform questions so
// mobile-only features degrade honestly instead of crashing.
//
// - USB/Bluetooth barcode scanners act as keyboards (HID wedge):
//   they type the code + Enter into the focused barcode field on
//   every platform, including Windows/Mac. That is the main POS
//   scanning path on desktop.
// - Camera scanning (mobile_scanner) supports Android, iOS, macOS
//   and web. It does NOT support Windows, so the camera button is
//   hidden there and the USB scanner field is used instead.
// - Bill-photo OCR (ML Kit) is Android/iOS only; desktop pastes
//   bill text or picks a photo file for reference.
// - Google sign-in plugin supports Android/iOS/macOS/web, not
//   Windows; Windows POS uses Firebase Email/Password staff sign-in
//   with the registered Admin web app config for real Firestore data.

import 'package:flutter/foundation.dart';

bool get isDesktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

bool get isWindows =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

bool get isMacOS =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Camera barcode scanning via mobile_scanner.
bool get cameraScannerSupported =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// Bill-photo OCR via ML Kit (Android/iOS only).
bool get billOcrSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// google_sign_in plugin platform support.
bool get googleSignInSupported =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

String get platformLabel {
  if (kIsWeb) return 'Web / Chrome';
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
      return 'Windows terminal';
    case TargetPlatform.macOS:
      return 'Mac terminal';
    case TargetPlatform.android:
      return 'Android';
    case TargetPlatform.iOS:
      return 'iPhone / iPad';
    case TargetPlatform.linux:
      return 'Linux terminal';
    case TargetPlatform.fuchsia:
      return 'Fuchsia';
  }
}

/// Shown on the POS page so counter staff learn the keys once.
/// F-keys and Ctrl/Cmd combos work while typing in fields.
const String kPosShortcutsHelp =
    'Keyboard: F2 barcode field (USB scanner), F3 search, '
    'F4 hold sale, F8 weighed item, F9 manual item, '
    'Ctrl/Cmd+Enter complete sale, Ctrl/Cmd+P last receipt.';
