// Kisaan Foods Firebase configuration PLACEHOLDER.
//
// Kisaan Foods must use its OWN new Firebase project (client-owned ideally).
// Do NOT copy the other restaurant project Firebase values into this file.
//
// Until real values are pasted here and kFirebaseConfigured is set to true,
// the app runs in sample/local mode with labelled sample products and prices.
//
// Steps (see README.md at the package root):
// 1. Create a new Firebase project for Kisaan Foods.
// 2. Register Web, Android (com.kisaanfoods.admin / com.kisaanfoods.admin)
//    and iOS apps in that one project.
// 3. Paste the generated values below (or run: flutterfire configure).
// 4. Set kFirebaseConfigured = true.
// 5. Enable Authentication > Google, Facebook and Email/Password,
//    create Firestore, publish firestore.rules. Facebook needs a
//    Meta app: redirect URI https://<project>.firebaseapp.com/__/auth/handler
//    and the Meta App Secret goes only in Firebase Console.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Set to true only after real Kisaan Foods Firebase values are pasted below.
const bool kFirebaseConfigured = false;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      default:
        return web;
    }
  }

  // TODO(client Firebase): replace every REPLACE_WITH value.
  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'REPLACE_WITH_WEB_API_KEY',
    appId: 'REPLACE_WITH_WEB_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    authDomain: 'REPLACE_WITH_PROJECT_ID.firebaseapp.com',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'REPLACE_WITH_ANDROID_API_KEY',
    appId: 'REPLACE_WITH_ANDROID_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'REPLACE_WITH_IOS_API_KEY',
    appId: 'REPLACE_WITH_IOS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
    iosBundleId: 'com.kisaanfoods.admin',
  );

  // Desktop POS terminals (v8). Register macOS/Windows apps in the
  // same Kisaan Firebase project (or reuse the web app values) and
  // paste real values here before setting kFirebaseConfigured true.
  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'REPLACE_WITH_API_KEY',
    appId: 'REPLACE_WITH_MACOS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
    iosBundleId: 'com.kisaanfoods.admin',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'REPLACE_WITH_API_KEY',
    appId: 'REPLACE_WITH_WINDOWS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    authDomain: 'REPLACE_WITH_PROJECT_ID.firebaseapp.com',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
  );
}
