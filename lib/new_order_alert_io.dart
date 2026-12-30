import 'package:flutter/services.dart';

/// Native/desktop new-order sound. No audio asset or package needed:
/// the platform alert sound plus a haptic pulse on mobile.
class NewOrderAlertSound {
  bool _unlocked = false;

  bool get unlocked => _unlocked;

  Future<bool> unlock({bool test = false}) async {
    _unlocked = true;
    if (test) return play();
    return true;
  }

  Future<bool> play() async {
    _unlocked = true;
    try {
      await SystemSound.play(SystemSoundType.alert);
      await HapticFeedback.heavyImpact();
      return true;
    } catch (_) {
      return false;
    }
  }
}
