import 'package:flutter/material.dart';

/// Google/Facebook profile photo with a safe initials fallback.
///
/// A failed photo URL (for example Google returning HTTP 429) is remembered
/// for this app session, so rebuilds and other avatar widgets do not keep
/// requesting the same broken image.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.photoUrl,
    required this.initial,
    required this.radius,
    required this.backgroundColor,
    required this.foregroundColor,
    this.fontSize,
  });

  final String? photoUrl;
  final String initial;
  final double radius;
  final Color backgroundColor;
  final Color foregroundColor;
  final double? fontSize;

  static final Set<String> _failedPhotoUrls = <String>{};

  @override
  Widget build(BuildContext context) {
    final url = photoUrl?.trim() ?? '';
    final letter = initial.trim().isEmpty ? 'K' : initial.trim()[0].toUpperCase();
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor,
      child: Text(
        letter,
        style: TextStyle(
          color: foregroundColor,
          fontSize: fontSize ?? radius * 0.82,
          fontWeight: FontWeight.w900,
        ),
      ),
    );

    if (url.isEmpty || _failedPhotoUrls.contains(url)) {
      return fallback;
    }

    final diameter = radius * 2;
    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          fallback,
          ClipOval(
            child: Image.network(
              url,
              width: diameter,
              height: diameter,
              fit: BoxFit.cover,
              cacheWidth: 192,
              cacheHeight: 192,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stackTrace) {
                _failedPhotoUrls.add(url);
                return const SizedBox.shrink();
              },
            ),
          ),
        ],
      ),
    );
  }
}
