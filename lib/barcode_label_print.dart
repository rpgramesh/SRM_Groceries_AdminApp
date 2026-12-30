// Barcode label printing (v13): builds a real PDF of the selected
// shelf labels and opens the system print preview (browser print
// window on Chrome, native print dialog on Mac/Windows desktop).
// 38x25 / 50x30 mm = one label per page for a label-printer roll;
// A4 = 3-across sheet for a normal printer. Share PDF is the desktop
// fallback when a printer is not available. EAN-13 bars are drawn
// module by module as SVG, same encoding as barcode_widget.dart;
// non-EAN codes print as text only, never fake bars.

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'models.dart';

class BarcodeLabelPrintItem {
  const BarcodeLabelPrintItem({required this.product, required this.quantity});

  final Product product;
  final int quantity;
}

String barcodeLabelsFileName(String branchName, String size) {
  final branch = branchName.toLowerCase().replaceAll(' ', '-');
  final labelSize = size == 'a4' ? 'a4-sheet' : '${size}mm';
  return 'kisaan-barcode-labels-$branch-$labelSize.pdf';
}

Future<bool> printBarcodeLabels({
  required List<BarcodeLabelPrintItem> items,
  required String branchName,
  String branchId = kDefaultBranchId,
  bool showLocation = true,
  bool showOldPrice = true,
  required String size,
}) async {
  final bytes = await buildBarcodeLabelsPdf(
    items: items,
    branchName: branchName,
    branchId: branchId,
    showLocation: showLocation,
    showOldPrice: showOldPrice,
    size: size,
  );
  return Printing.layoutPdf(
    onLayout: (_) async => bytes,
    name: barcodeLabelsFileName(branchName, size),
  );
}

Future<bool> shareBarcodeLabelsPdf({
  required List<BarcodeLabelPrintItem> items,
  required String branchName,
  String branchId = kDefaultBranchId,
  bool showLocation = true,
  bool showOldPrice = true,
  required String size,
}) async {
  final bytes = await buildBarcodeLabelsPdf(
    items: items,
    branchName: branchName,
    branchId: branchId,
    showLocation: showLocation,
    showOldPrice: showOldPrice,
    size: size,
  );
  return Printing.sharePdf(
    bytes: bytes,
    filename: barcodeLabelsFileName(branchName, size),
  );
}

Future<Uint8List> buildBarcodeLabelsPdf({
  required List<BarcodeLabelPrintItem> items,
  required String branchName,
  String branchId = kDefaultBranchId,
  bool showLocation = true,
  bool showOldPrice = true,
  required String size,
}) async {
  final labels = <Product>[
    for (final item in items)
      for (var i = 0; i < item.quantity; i++) item.product,
  ];
  final doc = pw.Document(
    title: 'Kisaan Foods barcode labels - $branchName',
    author: 'Kisaan Foods Admin',
  );

  if (size == 'a4') {
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
        build: (_) => <pw.Widget>[
          pw.Wrap(
            spacing: 2 * PdfPageFormat.mm,
            runSpacing: 2 * PdfPageFormat.mm,
            children: <pw.Widget>[
              for (final product in labels)
                _pdfLabel(
                  product,
                  branchName: branchName,
                  branchId: branchId,
                  showLocation: showLocation,
                  showOldPrice: showOldPrice,
                  widthMm: 62,
                  heightMm: 36,
                  nameSize: 10,
                  priceSize: 30,
                  detailSize: 7,
                  barcodeHeightMm: 10,
                  codeSize: 7,
                ),
            ],
          ),
        ],
      ),
    );
  } else {
    final widthMm = size == '38x25' ? 38.0 : 50.0;
    final heightMm = size == '38x25' ? 25.0 : 30.0;
    final format = PdfPageFormat(
      widthMm * PdfPageFormat.mm,
      heightMm * PdfPageFormat.mm,
      marginAll: 1.2 * PdfPageFormat.mm,
    );
    for (final product in labels) {
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) => _pdfLabel(
            product,
            branchName: branchName,
            branchId: branchId,
            showLocation: showLocation,
            showOldPrice: showOldPrice,
            widthMm: widthMm - 2.4,
            heightMm: heightMm - 2.4,
            nameSize: size == '38x25' ? 7.5 : 9,
            priceSize: size == '38x25' ? 20 : 26,
            detailSize: size == '38x25' ? 5.5 : 6.5,
            barcodeHeightMm: size == '38x25' ? 6.5 : 8,
            codeSize: size == '38x25' ? 6 : 7,
            border: false,
          ),
        ),
      );
    }
  }
  return doc.save();
}

pw.Widget _pdfLabel(
  Product product, {
  required String branchName,
  required String branchId,
  required bool showLocation,
  bool showOldPrice = true,
  required double widthMm,
  required double heightMm,
  required double nameSize,
  required double priceSize,
  required double detailSize,
  required double barcodeHeightMm,
  required double codeSize,
  bool border = true,
}) {
  // Shelf ticket: price left; full product name, unit and branch
  // top-right; unit-price strip bottom-left; barcode + KF code
  // bottom-right (no label-size text on the ticket).
  final ean = toEan13(product.labelBarcode);
  final unitPrice =
      unitPriceLabel(product.price, product.unit, name: product.name);
  final barcodeWidthMm = widthMm * 0.38;
  final priceWidthMm = widthMm * 0.34;
  final detailsWidthMm = widthMm - priceWidthMm - 3.4;
  const ink = PdfColor.fromInt(0xFF344054);
  return pw.Container(
    width: widthMm * PdfPageFormat.mm,
    height: heightMm * PdfPageFormat.mm,
    padding: const pw.EdgeInsets.all(1.2 * PdfPageFormat.mm),
    decoration: border
        ? pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey400, width: 0.4),
            borderRadius: pw.BorderRadius.circular(1 * PdfPageFormat.mm),
          )
        : null,
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: <pw.Widget>[
        pw.Expanded(
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              pw.SizedBox(
                width: priceWidthMm * PdfPageFormat.mm,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  mainAxisSize: pw.MainAxisSize.min,
                  children: <pw.Widget>[
                    pw.FittedBox(
                      fit: pw.BoxFit.scaleDown,
                      alignment: pw.Alignment.topLeft,
                      child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      pw.Padding(
                        padding: pw.EdgeInsets.only(top: priceSize * 0.28),
                        child: pw.Text(
                          '\$',
                          style: pw.TextStyle(
                            fontSize: priceSize * 0.42,
                            fontWeight: pw.FontWeight.bold,
                            color: ink,
                          ),
                        ),
                      ),
                      pw.Text(
                        shelfPriceDollars(product.price),
                        style: pw.TextStyle(
                          fontSize: priceSize,
                          fontWeight: pw.FontWeight.bold,
                          color: ink,
                        ),
                      ),
                      pw.Padding(
                        padding: pw.EdgeInsets.only(top: priceSize * 0.10),
                        child: pw.Text(
                          shelfPriceCents(product.price),
                          style: pw.TextStyle(
                            fontSize: priceSize * 0.48,
                            fontWeight: pw.FontWeight.bold,
                            color: ink,
                          ),
                        ),
                      ),
                      ],
                      ),
                    ),
                    if (showOldPrice && product.hasOldPrice) ...<pw.Widget>[
                      pw.Text(
                        money(product.oldPrice!),
                        style: pw.TextStyle(
                          fontSize: detailSize + 2,
                          color: PdfColors.grey700,
                          fontWeight: pw.FontWeight.bold,
                          decoration: pw.TextDecoration.lineThrough,
                        ),
                      ),
                      pw.Text(
                        product.saveLabel,
                        style: pw.TextStyle(
                          fontSize: detailSize + 1.5,
                          color: PdfColor.fromInt(0xFFB3261E),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              pw.SizedBox(width: 1 * PdfPageFormat.mm),
              pw.Expanded(
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: pw.Alignment.topLeft,
                  child: pw.SizedBox(
                    width: detailsWidthMm * PdfPageFormat.mm,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      mainAxisSize: pw.MainAxisSize.min,
                      children: <pw.Widget>[
                        pw.Text(
                          _pdfText(product.name),
                          style: pw.TextStyle(
                            fontSize: nameSize,
                            fontWeight: pw.FontWeight.bold,
                            color: ink,
                            lineSpacing: 0.5,
                          ),
                        ),
                        pw.Text(
                          _pdfText(product.unit),
                          style: pw.TextStyle(fontSize: nameSize, color: ink),
                        ),
                        pw.Text(
                          _pdfText(
                            '$branchName - Kisaan Foods'
                            '${showLocation && product.hasLocationAt(branchId) ? ' - ${product.locationLabelAt(branchId)}' : ''}',
                          ),
                          style: pw.TextStyle(
                            fontSize: detailSize,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 0.6 * PdfPageFormat.mm),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: <pw.Widget>[
            if (unitPrice.isNotEmpty)
              pw.Flexible(
                child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 1.5 * PdfPageFormat.mm,
                    vertical: 0.6 * PdfPageFormat.mm,
                  ),
                  color: ink,
                  // Scale the whole strip text down to fit the space
                  // left of the barcode; never clip "$2.15 per 100g"
                  // and never overlap the barcode.
                  child: pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    alignment: pw.Alignment.centerLeft,
                    child: pw.Text(
                      _pdfText(unitPrice),
                      maxLines: 1,
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: detailSize + 1.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            pw.SizedBox(width: 1.5 * PdfPageFormat.mm),
            pw.SizedBox(
              width: barcodeWidthMm * PdfPageFormat.mm,
              child: pw.Column(
                mainAxisSize: pw.MainAxisSize.min,
                children: <pw.Widget>[
                  if (ean != null)
                    pw.SvgImage(
                      svg: _ean13Svg(ean),
                      fit: pw.BoxFit.fill,
                      width: barcodeWidthMm * PdfPageFormat.mm,
                      height: barcodeHeightMm * PdfPageFormat.mm,
                    )
                  else
                    pw.Container(
                      height: barcodeHeightMm * PdfPageFormat.mm,
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(
                            color: PdfColors.grey400, width: 0.4),
                      ),
                      child: pw.Text(
                        _pdfText(
                          normalizeBarcodeCode(product.labelBarcode).isEmpty
                              ? 'No barcode yet'
                              : normalizeBarcodeCode(product.labelBarcode),
                        ),
                        style: pw.TextStyle(
                          fontSize: codeSize,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  if (ean != null)
                    pw.Text(
                      ean,
                      textAlign: pw.TextAlign.center,
                      maxLines: 1,
                      overflow: pw.TextOverflow.clip,
                      style: pw.TextStyle(fontSize: codeSize),
                    ),
                  pw.Text(
                    _pdfText(
                      product.hasInternalBarcode
                          ? internalBarcodeLabel(product.effectiveInternalBarcode)
                          : (ean ?? ''),
                    ),
                    textAlign: pw.TextAlign.center,
                    maxLines: 1,
                    overflow: pw.TextOverflow.clip,
                    style: pw.TextStyle(fontSize: codeSize),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// PDF base fonts cover Latin text; drop symbols/emoji that would
/// otherwise render as blanks on the printed label.
String _pdfText(String value) => value
    .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

const List<String> _l = <String>[
  '0001101', '0011001', '0010011', '0111101', '0100011',
  '0110001', '0101111', '0111011', '0110111', '0001011',
];
const List<String> _g = <String>[
  '0100111', '0110011', '0011011', '0100001', '0011101',
  '0111001', '0000101', '0010001', '0001001', '0010111',
];
const List<String> _r = <String>[
  '1110010', '1100110', '1101100', '1000010', '1011100',
  '1001110', '1010000', '1000100', '1001000', '1110100',
];
const List<String> _parity = <String>[
  'LLLLLL', 'LLGLGG', 'LLGGLG', 'LLGGGL', 'LGLLGG',
  'LGGLLG', 'LGGGLL', 'LGLGLG', 'LGLGGL', 'LGGLGL',
];

String _ean13Modules(String code) {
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

String _ean13Svg(String code) {
  final modules = _ean13Modules(code);
  // Quiet zones: 11 modules left, 7 right, so scanners can read it.
  const quietLeft = 11;
  const quietRight = 7;
  final total = quietLeft + modules.length + quietRight;
  final buffer = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" '
    'viewBox="0 0 $total 30" preserveAspectRatio="none">'
    '<rect x="0" y="0" width="$total" height="30" fill="#ffffff"/>',
  );
  for (var i = 0; i < modules.length; i++) {
    if (modules[i] == '1') {
      buffer.write(
        '<rect x="${quietLeft + i}" y="0" width="1" height="30" '
        'fill="#000000"/>',
      );
    }
  }
  buffer.write('</svg>');
  return buffer.toString();
}
