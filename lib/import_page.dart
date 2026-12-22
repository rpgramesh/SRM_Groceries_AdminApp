// Admin Import page: supplier bill scan/import + barcode scan.
//
// Bill flow: choose branch, scan bill photo (Android/iOS OCR) or
// paste bill text (web fallback, also works everywhere), review every
// row, then Import. Existing products get stock added; new products
// are created. Nothing imports without Admin checking the list.
//
// Barcode flow: camera scan (mobile_scanner, web + mobile) or manual
// code entry. Known barcode adds stock; unknown barcode opens a
// create-product form prefilled with the code.

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'app_theme.dart';
import 'desktop_support.dart';
import 'bill_parser.dart';
import 'models.dart';
import 'product_thumb.dart';
import 'ocr/ocr_service.dart';
import 'store.dart';

class ImportPage extends StatefulWidget {
  const ImportPage({super.key, required this.store, this.initialMode = 0});

  final AdminStore store;

  /// 0 = bill import, 1 = barcode scan.
  final int initialMode;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ReviewRow {
  _ReviewRow({
    required String name,
    required int qty,
    required double costPrice,
    required double sellingPrice,
    required this.category,
    String unit = '',
    String barcode = '',
  })  : name = TextEditingController(text: name),
        qty = TextEditingController(text: '$qty'),
        cost = TextEditingController(text: costPrice.toStringAsFixed(2)),
        sell = TextEditingController(text: sellingPrice.toStringAsFixed(2)),
        unit = TextEditingController(text: unit),
        barcode = TextEditingController(text: barcode);

  final TextEditingController name;
  final TextEditingController qty;
  final TextEditingController cost;
  final TextEditingController sell;
  final TextEditingController unit;
  final TextEditingController barcode;
  String category;
  bool include = true;

  int get qtyValue => int.tryParse(qty.text.trim()) ?? 0;
  double get costValue => double.tryParse(cost.text.trim()) ?? 0;
  double get sellValue => double.tryParse(sell.text.trim()) ?? 0;

  void dispose() {
    name.dispose();
    qty.dispose();
    cost.dispose();
    sell.dispose();
    unit.dispose();
    barcode.dispose();
  }
}

class _ImportPageState extends State<ImportPage> {
  late int mode = widget.initialMode;
  String branchId = kDefaultBranchId;
  bool busy = false;
  bool updatePrices = false;
  bool imported = false;
  BillImportSummary? summary;
  String? billMessage;

  final TextEditingController billText = TextEditingController();
  final List<_ReviewRow> rows = <_ReviewRow>[];

  // Barcode state.
  final MobileScannerController scanner = MobileScannerController();
  final TextEditingController manualCode = TextEditingController();
  bool showScanner = false;
  bool continuous = true;
  String? lastCode;
  DateTime? lastCodeAt;
  Product? foundProduct;
  String? unknownCode;
  int scanQty = 1;
  final List<String> sessionLog = <String>[];
  final TextEditingController newName = TextEditingController();
  final TextEditingController newUnit = TextEditingController();
  final TextEditingController newSell = TextEditingController();
  final TextEditingController newCost = TextEditingController();
  String newCategory = kCategories.first;

  AdminStore get store => widget.store;

  @override
  void dispose() {
    billText.dispose();
    for (final row in rows) {
      row.dispose();
    }
    scanner.dispose();
    manualCode.dispose();
    newName.dispose();
    newUnit.dispose();
    newSell.dispose();
    newCost.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _branchSelector() {
    return Wrap(
      spacing: 8,
      children: <Widget>[
        for (final branch in kBranches)
          ChoiceChip(
            label: Text('Stock to ${branch.name}'),
            selected: branchId == branch.id,
            onSelected: (_) => setState(() => branchId = branch.id),
          ),
      ],
    );
  }

  // ---------- Bill import ----------

  Future<void> _pickBillPhoto(ImageSource source) async {
    // Desktop has no in-app camera capture for bills and ML Kit OCR
    // is Android/iOS only: pick a file/photo or paste bill text.
    if (source == ImageSource.camera && !billOcrSupported) {
      setState(() {
        billMessage =
            'Bill camera/OCR works in the Android/iOS app. On '
            'Windows/Mac/web, choose a bill photo file or paste the '
            'bill text below.';
      });
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(source: source);
      if (picked == null) return;
      if (!ocrSupported) {
        setState(() {
          billMessage =
              'Photo OCR works in the Android/iOS app. On Windows/Mac/'
              'web, paste the bill text below or load the sample bill.';
        });
        return;
      }
      setState(() {
        busy = true;
        billMessage = 'Reading bill photo...';
      });
      final text = await recognizeBillText(picked.path);
      if (!mounted) return;
      setState(() => busy = false);
      if (text == null) {
        setState(() {
          billMessage =
              'Could not read that photo. Try a clearer photo, or paste '
              'the bill text below.';
        });
        return;
      }
      billText.text = text;
      _parseBill();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        busy = false;
        billMessage = 'Photo pick failed: $error';
      });
    }
  }

  void _parseBill() {
    final parsed = parseBillText(billText.text);
    for (final row in rows) {
      row.dispose();
    }
    rows.clear();
    for (final line in parsed) {
      final existing =
          store.matchForBillLine(barcode: line.barcode, name: line.name);
      rows.add(
        _ReviewRow(
          name: line.name,
          qty: line.qty,
          costPrice: line.costPrice,
          sellingPrice:
              existing?.price ?? suggestedSellingPrice(line.costPrice),
          category: existing?.category ?? guessCategory(line.name),
          unit: existing?.unit ?? '',
          barcode: line.barcode ?? existing?.barcode ?? '',
        ),
      );
    }
    setState(() {
      imported = false;
      summary = null;
      billMessage = parsed.isEmpty
          ? 'No items understood from that text. Check the bill lines '
              'or add rows manually below.'
          : '${parsed.length} items found. Check name, qty, cost and '
              'selling price, then Import.';
    });
  }

  List<_ReviewRow> get _includedRows =>
      rows.where((row) => row.include && row.qtyValue > 0).toList();

  Future<void> _confirmImport() async {
    final included = _includedRows;
    if (included.isEmpty || imported) return;
    final units = included.fold(0, (sum, row) => sum + row.qtyValue);
    final cost = included.fold(
      0.0,
      (sum, row) => sum + row.qtyValue * row.costValue,
    );
    final branch = branchById(branchId);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Import bill items?'),
          content: Text(
            '${included.length} items, $units units, cost '
            '${money(cost)} will be added to ${branch.name} stock. '
            'New products will be created. '
            '${updatePrices ? 'Existing selling prices will be updated.' : 'Existing selling prices stay as they are.'}',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Import'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    setState(() => busy = true);
    final result = await store.importBillLines(
      included
          .map(
            (row) => BillImportLine(
              name: row.name.text.trim(),
              qty: row.qtyValue,
              costPrice: row.costValue,
              sellingPrice: row.sellValue,
              category: row.category,
              unit: row.unit.text.trim(),
              barcode: row.barcode.text.trim(),
            ),
          )
          .toList(),
      branchId: branchId,
      updatePrices: updatePrices,
    );
    if (!mounted) return;
    setState(() {
      busy = false;
      imported = true;
      summary = result;
    });
    _snack(
      'Imported: ${result.created} new, ${result.updated} updated, '
      '${result.units} units to ${branch.name}.',
    );
  }

  Widget _reviewRowCard(_ReviewRow row) {
    final existing = store.matchForBillLine(
      barcode: row.barcode.text,
      name: row.name.text,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Checkbox(
                  value: row.include,
                  activeColor: kGreen,
                  onChanged: imported
                      ? null
                      : (value) =>
                          setState(() => row.include = value ?? false),
                ),
                Chip(
                  label: Text(
                    existing == null
                        ? 'New product'
                        : 'Existing: ${existing.name}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Remove row',
                  visualDensity: VisualDensity.compact,
                  onPressed: imported
                      ? null
                      : () => setState(() {
                            rows.remove(row);
                            row.dispose();
                          }),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            TextField(
              controller: row.name,
              enabled: !imported,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Product name'),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: row.qty,
                    enabled: !imported,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Qty'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: row.cost,
                    enabled: !imported,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Cost A\$'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: row.sell,
                    enabled: !imported,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'Selling A\$'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    initialValue: row.category,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: kCategories
                        .map(
                          (item) => DropdownMenuItem<String>(
                            value: item,
                            child: Text(item, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: imported
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => row.category = value);
                            }
                          },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: row.unit,
                    enabled: !imported,
                    decoration: const InputDecoration(labelText: 'Unit'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: row.barcode,
              enabled: !imported,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Manufacturer barcode (optional)',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _billTab() {
    final included = _includedRows;
    final units = included.fold(0, (sum, row) => sum + row.qtyValue);
    final cost = included.fold(
      0.0,
      (sum, row) => sum + row.qtyValue * row.costValue,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const Text(
          'Import supplier bill',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: kGreen,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Scan the bill or paste its text. Check every row before '
          'importing: existing products get stock added, new products '
          'are created. Selling price suggestion is cost x 1.3 - '
          'Admin must check it.',
          style: TextStyle(color: kMuted),
        ),
        const SizedBox(height: 12),
        _branchSelector(),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            FilledButton.icon(
              onPressed: busy ? null : () => _pickBillPhoto(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Scan bill photo'),
            ),
            OutlinedButton.icon(
              onPressed:
                  busy ? null : () => _pickBillPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Bill from gallery'),
            ),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () {
                      billText.text = kSampleBillText;
                      _parseBill();
                    },
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Load sample bill'),
            ),
          ],
        ),
        if (!ocrSupported)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Web/Chrome: photo OCR is not available here. Paste bill '
              'text below, or use the Android/iOS app to scan the photo.',
              style: TextStyle(color: kMuted, fontSize: 12.5),
            ),
          ),
        if (billMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              billMessage!,
              style: const TextStyle(
                color: kGreen,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: billText,
          minLines: 5,
          maxLines: 10,
          decoration: const InputDecoration(
            labelText: 'Bill text (paste here)',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: busy ? null : _parseBill,
            icon: const Icon(Icons.playlist_add_check),
            label: const Text('Read items from bill text'),
          ),
        ),
        const SectionTitle(title: 'Review before import'),
        if (rows.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.receipt_long_outlined, color: kGreen),
              title: Text('No bill items yet'),
              subtitle: Text(
                'Load the sample bill to test, or scan/paste a real bill.',
              ),
            ),
          )
        else
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _reviewRowCard(row),
            ),
        OutlinedButton.icon(
          onPressed: imported
              ? null
              : () => setState(() {
                    rows.add(
                      _ReviewRow(
                        name: '',
                        qty: 1,
                        costPrice: 0,
                        sellingPrice: 0,
                        category: kCategories.first,
                      ),
                    );
                  }),
          icon: const Icon(Icons.add),
          label: const Text('Add row manually'),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Update selling price of existing products'),
          subtitle: const Text(
            'Off (recommended): existing prices stay, only stock, cost '
            'and barcode update.',
          ),
          value: updatePrices,
          activeColor: kGreen,
          onChanged: imported
              ? null
              : (value) => setState(() => updatePrices = value ?? false),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              'Selected: ${included.length} items - $units units - '
              'cost ${money(cost)} - to ${branchById(branchId).name}',
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: kGreen,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                busy || imported || included.isEmpty ? null : _confirmImport,
            icon: const Icon(Icons.download_done),
            label: Text(
              imported
                  ? 'Imported - load a new bill to import again'
                  : 'Import to ${branchById(branchId).name} stock',
            ),
          ),
        ),
        if (summary != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Done: ${summary!.created} new products, '
              '${summary!.updated} existing updated, '
              '${summary!.units} units added. Check Stock tab and '
              'recent movements.',
              style: const TextStyle(
                color: kGreen,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
      ],
    );
  }

  // ---------- Barcode scan ----------

  void _handleCode(String code) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now();
    if (lastCode == trimmed &&
        lastCodeAt != null &&
        now.difference(lastCodeAt!) < const Duration(seconds: 3)) {
      return;
    }
    lastCode = trimmed;
    lastCodeAt = now;
    final product = store.productByBarcode(trimmed);
    setState(() {
      foundProduct = product;
      unknownCode = product == null ? trimmed : null;
      scanQty = 1;
      if (product == null) {
        newName.clear();
        newUnit.clear();
        newSell.clear();
        newCost.clear();
        newCategory = kCategories.first;
      }
    });
    if (product == null) {
      _snack('New barcode $trimmed - fill product details to create it.');
    }
  }

  Future<void> _addScannedStock() async {
    final product = foundProduct;
    if (product == null) return;
    await store.addStockFromScan(product, branchId, scanQty);
    if (!mounted) return;
    setState(() {
      sessionLog.insert(
        0,
        '+$scanQty ${product.name} to ${branchById(branchId).name} '
        '(stock now ${product.stockAt(branchId)})',
      );
      if (continuous) {
        foundProduct = null;
        manualCode.clear();
        lastCode = null;
      }
    });
    _snack('Stock added. ${continuous ? 'Ready for next scan.' : ''}');
  }

  Future<void> _createFromScan() async {
    final code = unknownCode;
    if (code == null) return;
    if (newName.text.trim().isEmpty) {
      _snack('Enter product name first.');
      return;
    }
    final sell = double.tryParse(newSell.text.trim()) ?? 0;
    if (sell <= 0) {
      _snack('Enter selling price first.');
      return;
    }
    final product = await store.createProductFromScan(
      barcode: code,
      name: newName.text,
      category: newCategory,
      unit: newUnit.text,
      sellingPrice: sell,
      costPrice: double.tryParse(newCost.text.trim()),
      branchId: branchId,
      qty: scanQty,
    );
    if (!mounted) return;
    setState(() {
      sessionLog.insert(
        0,
        'Created ${product.name} +$scanQty to '
        '${branchById(branchId).name}',
      );
      unknownCode = null;
      foundProduct = continuous ? null : product;
      manualCode.clear();
      lastCode = null;
    });
    _snack('Product created and stock added.');
  }

  Widget _qtyStepper() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          tooltip: 'Less',
          onPressed: scanQty > 1 ? () => setState(() => scanQty--) : null,
          icon: const Icon(Icons.remove_circle_outline, color: kGreen),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '$scanQty',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: kGreen,
            ),
          ),
        ),
        IconButton(
          tooltip: 'More',
          onPressed: () => setState(() => scanQty++),
          icon: const Icon(Icons.add_circle_outline, color: kGreen),
        ),
      ],
    );
  }

  Widget _barcodeTab() {
    final product = foundProduct;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const Text(
          'Scan product barcode',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: kGreen,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Scan each product from the pallet, add quantity to branch '
          'stock. Unknown barcode creates the product. Sample test '
          'codes: KF-MAGGI-TEST and KF-ATTA-TEST (type manually).',
          style: TextStyle(color: kMuted),
        ),
        const SizedBox(height: 12),
        _branchSelector(),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton.icon(
                onPressed: cameraScannerSupported
                    ? () => setState(() => showScanner = !showScanner)
                    : null,
                icon: Icon(
                  showScanner ? Icons.videocam_off : Icons.qr_code_scanner,
                ),
                label: Text(showScanner ? 'Stop camera' : 'Start camera scan'),
              ),
            ),
            const SizedBox(width: 12),
            const Text('Continuous'),
            Switch(
              value: continuous,
              activeThumbColor: kGreen,
              onChanged: (value) => setState(() => continuous = value),
            ),
          ],
        ),
        if (showScanner && cameraScannerSupported) ...<Widget>[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 280,
              child: MobileScanner(
                controller: scanner,
                onDetect: (capture) {
                  for (final barcode in capture.barcodes) {
                    final value = barcode.rawValue;
                    if (value != null && value.trim().isNotEmpty) {
                      _handleCode(value);
                      break;
                    }
                  }
                },
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Camera needs permission. On Chrome it works on '
              'localhost; if camera is blocked, type the code below.',
              style: TextStyle(color: kMuted, fontSize: 12.5),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: manualCode,
                decoration: const InputDecoration(
                  labelText: 'Barcode (type or paste)',
                  prefixIcon: Icon(Icons.barcode_reader, color: kGreen),
                ),
                onSubmitted: _handleCode,
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => _handleCode(manualCode.text),
              child: const Text('Look up'),
            ),
          ],
        ),
        if (product != null) ...<Widget>[
          const SectionTitle(title: 'Product found'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      ProductThumb(product: product, size: 40),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          product.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: kGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${product.category} - ${product.unit} - '
                    '${money(product.price)} - ${internalBarcodeLabel(product.internalBarcode)}'
                    '${product.barcode != null ? ' - manufacturer ${product.barcode}' : ''}',
                    style: const TextStyle(color: kMuted),
                  ),
                  Text(
                    'Stock now: Cobblebank '
                    '${product.stockAt('cobblebank')}, Delahey '
                    '${product.stockAt('delahey')}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const Text(
                        'Add qty',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      _qtyStepper(),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _addScannedStock,
                        icon: const Icon(Icons.add_box_outlined),
                        label: Text(
                          'Add to ${branchById(branchId).name}',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (unknownCode != null) ...<Widget>[
          const SectionTitle(title: 'New product from barcode'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Barcode: $unknownCode',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: kGreen,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: newName,
                    decoration:
                        const InputDecoration(labelText: 'Product name'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: newCategory,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: kCategories
                        .map(
                          (item) => DropdownMenuItem<String>(
                            value: item,
                            child: Text(item),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => newCategory = value);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: newUnit,
                          decoration: const InputDecoration(
                            labelText: 'Unit (200 g, 1 kg)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: newCost,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration:
                              const InputDecoration(labelText: 'Cost A\$'),
                          onChanged: (value) {
                            final cost = double.tryParse(value.trim()) ?? 0;
                            if (cost > 0 && newSell.text.trim().isEmpty) {
                              newSell.text =
                                  suggestedSellingPrice(cost).toStringAsFixed(2);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: newSell,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration:
                              const InputDecoration(labelText: 'Selling A\$'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const Text(
                        'Starting qty',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      _qtyStepper(),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _createFromScan,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Create + add stock'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        const SectionTitle(title: 'This scanning session'),
        if (sessionLog.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.qr_code_scanner, color: kGreen),
              title: Text('Nothing scanned yet'),
            ),
          )
        else
          for (final entry in sessionLog)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.check_circle, color: kGreen),
                  title: Text(entry),
                ),
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Import stock',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SegmentedButton<int>(
              segments: const <ButtonSegment<int>>[
                ButtonSegment<int>(
                  value: 0,
                  icon: Icon(Icons.receipt_long_outlined),
                  label: Text('Bill scan'),
                ),
                ButtonSegment<int>(
                  value: 1,
                  icon: Icon(Icons.qr_code_scanner),
                  label: Text('Barcode scan'),
                ),
              ],
              selected: <int>{mode},
              onSelectionChanged: (selection) {
                setState(() {
                  mode = selection.first;
                  if (mode == 0) showScanner = false;
                });
              },
            ),
          ),
          Expanded(child: mode == 0 ? _billTab() : _barcodeTab()),
        ],
      ),
    );
  }
}
