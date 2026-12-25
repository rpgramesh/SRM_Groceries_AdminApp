import 'package:flutter/material.dart';

/// Colourful 3D-style Admin navigation artwork.
///
/// The emoji glyph is rendered by the device/browser, while the local
/// gradient tile, highlight, border and shadow give every tab a consistent
/// premium image-like finish without internet photos or extra binary assets.
class AdminColorIcon extends StatelessWidget {
  const AdminColorIcon({
    super.key,
    required this.emoji,
    required this.colors,
    this.selected = false,
    this.compact = false,
  });

  final String emoji;
  final List<Color> colors;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final width = compact ? 34.0 : (selected ? 38.0 : 34.0);
    final height = compact ? 30.0 : (selected ? 30.0 : 27.0);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(compact ? 10 : 11),
        border: Border.all(
          color: selected
              ? const Color(0xFFC9A227)
              : Colors.white.withValues(alpha: 0.72),
          width: selected ? 1.4 : 1,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.last.withValues(alpha: selected ? 0.38 : 0.24),
            blurRadius: selected ? 7 : 5,
            offset: const Offset(0, 2.5),
          ),
          const BoxShadow(
            color: Color(0x22FFFFFF),
            blurRadius: 1,
            offset: Offset(0, -1),
          ),
        ],
      ),
      child: Text(
        emoji,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: compact ? 18 : (selected ? 19 : 17),
          height: 1,
          shadows: const <Shadow>[
            Shadow(
              color: Color(0x33000000),
              blurRadius: 1.5,
              offset: Offset(0, 1),
            ),
          ],
        ),
      ),
    );
  }
}
