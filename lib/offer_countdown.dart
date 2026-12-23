import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'models.dart';

/// Live offer countdown line. Updates every second without refresh.
/// Customer passes showExactEndTime false, so only the remaining time
/// is shown. Admin keeps the exact end date/time. Start time is
/// intentionally never shown here.
class OfferCountdown extends StatefulWidget {
  const OfferCountdown({
    super.key,
    required this.offer,
    this.onBoundary,
    this.compact = false,
    this.showExactEndTime = true,
  });

  final Offer offer;
  final VoidCallback? onBoundary;
  final bool compact;
  final bool showExactEndTime;

  @override
  State<OfferCountdown> createState() => _OfferCountdownState();
}

class _OfferCountdownState extends State<OfferCountdown> {
  Timer? _timer;
  DateTime _now = DateTime.now();
  String _lastStatus = '';

  @override
  void initState() {
    super.initState();
    _lastStatus = widget.offer.scheduleStatusLabelAt(_now);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      final status = widget.offer.scheduleStatusLabelAt(now);
      setState(() => _now = now);
      if (status != _lastStatus) {
        _lastStatus = status;
        widget.onBoundary?.call();
      }
    });
  }

  @override
  void didUpdateWidget(OfferCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _lastStatus = widget.offer.scheduleStatusLabelAt(_now);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final status = offer.scheduleStatusLabelAt(_now);
    final ended = status == 'Ended' || status == 'Off';
    final when = offer.endLabel;
    final color = ended ? const Color(0xFFB3261E) : kGreen;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 7 : 9,
        vertical: widget.compact ? 3 : 7,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.timer_outlined,
              size: widget.compact ? 14 : 17, color: color),
          SizedBox(width: widget.compact ? 4 : 6),
          Flexible(
            child: Text(
              !widget.showExactEndTime
                  ? offer.countdownLabelAt(_now)
                  : widget.compact
                      ? '$when\n${offer.countdownLabelAt(_now)}'
                      : '$when  |  ${offer.countdownLabelAt(_now)}',
              maxLines: widget.showExactEndTime && widget.compact ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: widget.compact ? 10.5 : 12.5,
                height: 1.05,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
