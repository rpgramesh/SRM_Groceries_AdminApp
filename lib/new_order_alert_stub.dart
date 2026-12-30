/// Fallback new-order sound for platforms without web audio or IO.
class NewOrderAlertSound {
  bool get unlocked => false;

  Future<bool> unlock({bool test = false}) async => false;

  Future<bool> play() async => false;
}
