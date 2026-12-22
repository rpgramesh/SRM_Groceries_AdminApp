// Real EAN-13 barcode graphic, drawn module by module (no package,
// no fake bars). Identical in Customer and Admin apps. Codes that are
// not EAN-13/UPC-A show as text only.

import 'package:flutter/material.dart';

import 'models.dart';

class Ean13Barcode extends StatelessWidget {
  const Ean13Barcode({
    super.key,
    required this.code,
    this.height = 44,
    this.showText = true,
    this.textSize = 11,
  });

  final String? code;
  final double height;
  final bool showText;
  final double textSize;

  @override
  Widget build(BuildContext context) {
    final ean = toEan13(code);
    if (ean == null) {
      return Container(
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFD8CDB4)),
          borderRadius: BorderRadius.circular(6),
          color: Colors.white,
        ),
        child: Text(
          normalizeBarcodeCode(code).isEmpty
              ? 'No barcode yet'
              : normalizeBarcodeCode(code),
          style: TextStyle(fontSize: textSize, fontWeight: FontWeight.w800),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _Ean13Painter(ean)),
        ),
        if (showText)
          Text(
            ean,
            style: TextStyle(
              fontSize: textSize,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }
}

class _Ean13Painter extends CustomPainter {
  _Ean13Painter(this.code);

  final String code;

  static const List<String> _l = <String>[
    '0001101', '0011001', '0010011', '0111101', '0100011',
    '0110001', '0101111', '0111011', '0110111', '0001011',
  ];
  static const List<String> _g = <String>[
    '0100111', '0110011', '0011011', '0100001', '0011101',
    '0111001', '0000101', '0010001', '0001001', '0010111',
  ];
  static const List<String> _r = <String>[
    '1110010', '1100110', '1101100', '1000010', '1011100',
    '1001110', '1010000', '1000100', '1001000', '1110100',
  ];
  static const List<String> _parity = <String>[
    'LLLLLL', 'LLGLGG', 'LLGGLG', 'LLGGGL', 'LGLLGG',
    'LGGLLG', 'LGGGLL', 'LGLGLG', 'LGLGGL', 'LGGLGL',
  ];

  String get _modules {
    final digits = code.split('').map(int.parse).toList();
    final parity = _parity[digits[0]];
    final buffer = StringBuffer('101');
    for (var i = 0; i < 6; i++) {
      buffer.write(parity[i] == 'L' ? _l[digits[i + 1]] : _g[digits[i + 1]]);
    }
    buffer.write('01010');
    for (var i = 0; i < 6; i++) {
      buffer.write(_r[digits[i + 7]]);
    }
    buffer.write('101');
    return buffer.toString();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final modules = _modules;
    // Quiet zones: 11 modules left, 7 right, so scanners can read it.
    const quietLeft = 11;
    const quietRight = 7;
    final total = quietLeft + modules.length + quietRight;
    final unit = size.width / total;
    final paint = Paint()..color = Colors.black;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    for (var i = 0; i < modules.length; i++) {
      if (modules[i] == '1') {
        canvas.drawRect(
          Rect.fromLTWH((quietLeft + i) * unit, 0, unit, size.height),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Ean13Painter oldDelegate) => oldDelegate.code != code;
}
