// Kisaan Foods Admin Firebase configuration.
//
// Web and Windows are configured for the GroceriesApps Firebase project
// (projectId: groceriesapps) from the registered Kisaan Admin Web app.
// Firebase Console has no separate Windows app type: FlutterFire uses a
// web app registration for Windows, so Windows intentionally reuses the
// same public FirebaseOptions (apiKey/appId are identifiers, not secrets).
// Android, iOS and macOS are still placeholders until those apps are
// registered in the same project.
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

/// True on web and Windows (both use the registered Admin web app).
/// False on Android/iOS/macOS until their real Firebase apps are
/// registered and placeholders replaced.
bool get kFirebaseConfigured =>
    kIsWeb || defaultTargetPlatform == TargetPlatform.windows;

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

  // macOS POS terminal: register a macOS app in groceriesapps and
  // replace placeholders; until then macOS stays sample/local.
  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'REPLACE_WITH_API_KEY',
    appId: 'REPLACE_WITH_MACOS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_PROJECT_ID.appspot.com',
    iosBundleId: 'com.kisaanfoods.admin',
  );

  // Windows POS uses the same registered web app as FlutterFire's
  // --windows-app-id option. Staff sign in with Email/Password on
  // Windows; Google/Facebook plugins are not used there.
  static const FirebaseOptions windows = web;
}
