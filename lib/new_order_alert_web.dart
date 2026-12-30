// Browser new-order chime generated with WebAudio, so no audio asset
// or package is needed. Browsers block audio until the staff member
// interacts with the page, so unlock() is called on the first tap or
// key press and from the explicit Enable sound button; play() only
// sounds when the context is actually running and reports honestly
// when it is still blocked.
// ignore_for_file: deprecated_member_use

import 'dart:web_audio' as html;

class NewOrderAlertSound {
  html.AudioContext? _context;

  bool get unlocked => _context?.state == 'running';

  Future<bool> unlock({bool test = false}) async {
    try {
      _context ??= html.AudioContext();
      if (_context!.state == 'suspended') {
        await _context!.resume();
      }
      if (!unlocked) return false;
      if (test) return play();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> play() async {
    if (!unlocked) {
      final ready = await unlock();
      if (!ready) return false;
    }
    try {
      final context = _context!;
      final start = context.currentTime ?? 0;
      // Three clear chime notes, loud enough for a shop counter but
      // short (under one second) so it never loops or nags.
      _tone(context, 880, start, 0.16);
      _tone(context, 1174.66, start + 0.18, 0.16);
      _tone(context, 880, start + 0.36, 0.24);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _tone(
    html.AudioContext context,
    num frequency,
    num startAt,
    num duration,
  ) {
    final oscillator = context.createOscillator();
    final gain = context.createGain();
    oscillator.type = 'sine';
    oscillator.frequency?.value = frequency;
    gain.gain?.setValueAtTime(0.0001, startAt);
    gain.gain?.exponentialRampToValueAtTime(0.28, startAt + 0.02);
    gain.gain?.exponentialRampToValueAtTime(0.0001, startAt + duration);
    oscillator.connectNode(gain);
    gain.connectNode(context.destination!);
    oscillator.start2(startAt);
    oscillator.stop2(startAt + duration + 0.03);
  }
}
