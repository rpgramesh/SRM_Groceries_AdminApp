// Kisaan Foods Admin Firebase configuration.
//
// Web is configured for the GroceriesApps Firebase project
// (projectId: groceriesapps) from the registered Kisaan Admin Web app.
// Android, iOS, macOS and Windows are still placeholders until those apps
// are registered in the same project; kFirebaseConfigured is true on web
// only, so native/desktop builds stay in sample/local mode and never
// initialise Firebase with placeholder values.
//
// Still required in Firebase Console before sign-in works:
// Authentication > enable Google, Facebook and Email/Password,
// create Firestore, publish firestore.rules, create staff/{uid} docs.
// Facebook needs a Meta app: redirect URI
// https://groceriesapps.firebaseapp.com/__/auth/handler
// and the Meta App Secret goes only in Firebase Console, never in the app.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// True on web (configured). False on Android/iOS/macOS/Windows until
/// their real Firebase apps are registered and placeholders replaced.
const bool kFirebaseConfigured = kIsWeb;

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

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAlly9ZNFyHJjpLTpnCAYsL8lFBkeWsKaE',
    appId: '1:260599259499:web:13ff1036c127491a66ac2e',
    messagingSenderId: '260599259499',
    projectId: 'groceriesapps',
    authDomain: 'groceriesapps.firebaseapp.com',
    storageBucket: 'groceriesapps.firebasestorage.app',
    measurementId: 'G-QBXFCWHLWC',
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
  // groceriesapps project and replace placeholders; until then
  // kFirebaseConfigured is false on desktop (sample/local mode).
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
