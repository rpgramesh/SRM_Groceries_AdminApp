// Supplier bill text parser for Admin bill import.
//
// Input is plain text: OCR output from a bill photo on Android/iOS,
// or text pasted by Admin (the web fallback). Output is a review list;
// nothing is imported until Admin checks every row and taps Import.
//
// Common supplier line shapes handled:
//   24 x Maggi 2-Minute Noodles 70g @ 0.85 20.40
//   Aashirvaad Atta 10kg 12 18.50 222.00
//   MDH Kitchen King 100g Qty 36 Rate 2.10 Amount 75.60
//   Tata Salt 1kg x 20 @ $1.20
// Totals, GST, subtotal, header and address lines are ignored.

import 'models.dart';

class ParsedBillLine {
  ParsedBillLine({
    required this.name,
    required this.qty,
    required this.costPrice,
    this.lineTotal,
    this.barcode,
    required this.rawLine,
  });

  String name;
  int qty;
  double costPrice;
  double? lineTotal;
  String? barcode;
  final String rawLine;

  double get total => lineTotal ?? qty * costPrice;
}

/// Sample bill for testing the import without a real supplier bill.
/// Clearly labelled sample; prices are made up for the demo.
const String kSampleBillText = '''
KISAAN FOODS SUPPLIER INVOICE (SAMPLE)
Invoice No: SAMPLE-1001  Date: 21/12/2026
Description Qty Rate Amount
24 x Maggi 2-Minute Noodles @ 0.85 20.40
Aashirvaad Atta 10kg 12 15.40 184.80
MDH Kitchen King Masala 100g Qty 36 Rate 2.10 Amount 75.60
Haldiram's Aloo Bhujia 200g x 48 @ 1.95 93.60
Fresh Curry Leaves Bunch 20 0.60 12.00
Subtotal 386.40
GST 38.64
Total 425.04
''';

final RegExp _skipLine = RegExp(
  r'^(sub\s*total|total|gst|tax|invoice|bill|date|supplier|'
  r'abn|address|phone|description|item|qty|quantity|rate|amount|'
  r'page|thank|balance|paid|due|discount|freight|delivery charge)',
  caseSensitive: false,
);

final RegExp _moneyToken = RegExp(r'\$?\s*(\d+(?:\.\d{1,2})?)');

double? _toDouble(String? value) {
  if (value == null) return null;
  return double.tryParse(value.replaceAll(RegExp(r'[^0-9.]'), ''));
}

String _cleanName(String value) {
  var name = value
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\-\*\#\.\s]+'), '')
      .replaceAll(RegExp(r'[\-\s]+$'), '')
      .trim();
  // Drop a leading item code like "SKU123 - " or "1042 ".
  name = name.replaceFirst(RegExp(r'^[A-Z]{2,}\d+\s*-\s*'), '');
  return name;
}

/// Guess a category from the product name. Admin can change it in the
/// review list; this only saves typing.
String guessCategory(String name) {
  final lower = name.toLowerCase();
  bool has(List<String> words) => words.any(lower.contains);
  if (has(['atta', 'rice', 'flour', 'dal', 'lentil', 'besan', 'rava',
      'semolina', 'quinoa'])) {
    return 'Atta & Rice';
  }
  if (has(['masala', 'spice', 'chilli', 'turmeric', 'cumin', 'coriander',
      'salt', 'pepper', 'garam', 'curry powder', 'mustard seed'])) {
    return 'Spices & Masala';
  }
  if (has(['milk', 'curd', 'yogurt', 'yoghurt', 'paneer', 'cheese',
      'butter', 'ghee', 'cream'])) {
    return 'Dairy & Fresh';
  }
  if (has(['frozen', 'samosa', 'paratha', 'kulfi'])) return 'Frozen';
  if (has(['fresh', 'leaves', 'vegetable', 'onion', 'potato', 'tomato',
      'chilli fresh', 'ginger', 'garlic', 'lemon', 'coriander bunch'])) {
    return 'Fresh Vegetables';
  }
  if (has(['tea', 'coffee', 'juice', 'drink', 'cola', 'soda'])) {
    return 'Tea/Coffee & Drinks';
  }
  if (has(['detergent', 'soap', 'shampoo', 'cleaner', 'tide', 'dish'])) {
    return 'Household';
  }
  return 'Snacks & Biscuits';
}

/// Parse bill text into review lines. Lines that cannot be understood
/// are skipped; Admin sees exactly what was understood before import.
List<ParsedBillLine> parseBillText(String text) {
  final lines = <ParsedBillLine>[];
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.length < 4) continue;
    if (_skipLine.hasMatch(line)) continue;
    if (!RegExp(r'[A-Za-z]{3,}').hasMatch(line)) continue;
    // Header/footer lines with no price at all are not items.
    if (!_moneyToken.hasMatch(line)) continue;

    final parsed = _parseLine(line);
    if (parsed != null && parsed.name.length >= 3 && parsed.qty > 0) {
      lines.add(parsed);
    }
  }
  return lines;
}

ParsedBillLine? _parseLine(String line) {
  // Shape 3: Name ... Qty 36 Rate 2.10 Amount 75.60
  final qtyRate = RegExp(
    r'^(.*?)\bqty\.?\s*:?\s*(\d+)\b.*?\brate\s*:?\s*\$?\s*(\d+(?:\.\d{1,2})?)'
    r'(?:.*?\bamount\s*:?\s*\$?\s*(\d+(?:\.\d{1,2})?))?',
    caseSensitive: false,
  ).firstMatch(line);
  if (qtyRate != null) {
    final name = _cleanName(qtyRate.group(1) ?? '');
    final qty = int.tryParse(qtyRate.group(2) ?? '') ?? 0;
    final cost = _toDouble(qtyRate.group(3)) ?? 0;
    if (name.isNotEmpty && qty > 0) {
      return ParsedBillLine(
        name: name,
        qty: qty,
        costPrice: cost,
        lineTotal: _toDouble(qtyRate.group(4)),
        rawLine: line,
      );
    }
  }

  // Shape 1: 24 x Name @ 0.85 20.40   /   Name x 20 @ $1.20
  final leadingQty = RegExp(
    r'^(\d+)\s*[xX]\s+(.+?)\s*@\s*\$?\s*(\d+(?:\.\d{1,2})?)'
    r'(?:\s+\$?\s*(\d+(?:\.\d{1,2})?))?\s*$',
  ).firstMatch(line);
  if (leadingQty != null) {
    return ParsedBillLine(
      name: _cleanName(leadingQty.group(2) ?? ''),
      qty: int.tryParse(leadingQty.group(1) ?? '') ?? 0,
      costPrice: _toDouble(leadingQty.group(3)) ?? 0,
      lineTotal: _toDouble(leadingQty.group(4)),
      rawLine: line,
    );
  }
  final trailingQty = RegExp(
    r'^(.+?)\s*[xX]\s*(\d+)\s*@\s*\$?\s*(\d+(?:\.\d{1,2})?)'
    r'(?:\s+\$?\s*(\d+(?:\.\d{1,2})?))?\s*$',
  ).firstMatch(line);
  if (trailingQty != null) {
    return ParsedBillLine(
      name: _cleanName(trailingQty.group(1) ?? ''),
      qty: int.tryParse(trailingQty.group(2) ?? '') ?? 0,
      costPrice: _toDouble(trailingQty.group(3)) ?? 0,
      lineTotal: _toDouble(trailingQty.group(4)),
      rawLine: line,
    );
  }

  // Shape 2: Name 12 18.50 222.00  (name, qty, unit cost, line total)
  // Also: Name 20 0.60 12.00 and Name 12 18.50 (no total).
  final columns = RegExp(
    r'^(.+?)\s+(\d+)\s+\$?\s*(\d+\.\d{1,2})'
    r'(?:\s+\$?\s*(\d+(?:\.\d{1,2})?))?\s*$',
  ).firstMatch(line);
  if (columns != null) {
    final name = _cleanName(columns.group(1) ?? '');
    final qty = int.tryParse(columns.group(2) ?? '') ?? 0;
    final cost = _toDouble(columns.group(3)) ?? 0;
    final total = _toDouble(columns.group(4));
    // Sanity: when a total is present it should roughly equal
    // qty x cost; otherwise this is probably not an item line
    // (for example a pack size followed by prices).
    if (total != null && qty > 0 && cost > 0) {
      final expected = qty * cost;
      if ((expected - total).abs() > expected * 0.15 + 0.05) {
        return null;
      }
    }
    if (name.isNotEmpty && qty > 0) {
      return ParsedBillLine(
        name: name,
        qty: qty,
        costPrice: cost,
        lineTotal: total,
        rawLine: line,
      );
    }
  }
  return null;
}

/// Match a parsed line to an existing product: barcode first, then
/// normalised name (exact, then one name containing the other).
Product? matchProduct(
  List<Product> products, {
  String? barcode,
  required String name,
}) {
  final code = barcode?.trim() ?? '';
  if (code.isNotEmpty) {
    for (final product in products) {
      if (barcodeCodesMatch(product.internalBarcode, code) ||
          barcodeCodesMatch(product.barcode, code)) {
        return product;
      }
    }
  }
  final target = normalizeProductName(name);
  if (target.isEmpty) return null;
  for (final product in products) {
    if (normalizeProductName(product.name) == target) return product;
  }
  for (final product in products) {
    final existing = normalizeProductName(product.name);
    if (existing.contains(target) || target.contains(existing)) {
      return product;
    }
  }
  return null;
}
