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

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'app_theme.dart';
import 'barcode_photo/barcode_photo_service.dart';
import 'desktop_support.dart';
import 'bill_parser.dart';
import 'models.dart';
import 'operations_models.dart';
import 'product_thumb.dart';
import 'ocr/ocr_service.dart';
import 'store.dart';

class _PublicProductLookup {
  const _PublicProductLookup({
    required this.name,
    required this.unit,
    required this.categories,
    required this.imageUrl,
  });

  final String name;
  final String unit;
  final String categories;
  final String imageUrl;
}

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

  // Barcode state. On web the decoder is left unrestricted: the
  // restricted format list made some shelf labels fail in the browser
  // even when the whole barcode was visible. Native keeps the retail
  // formats plus ITF for supplier carton ITF-14 codes.
  static const double _defaultZoomScale = 0.25;
  final MobileScannerController scanner = MobileScannerController(
    facing: CameraFacing.back,
    // Empty format list means every format in mobile_scanner 7.x.
    formats: kIsWeb
        ? const <BarcodeFormat>[]
        : const <BarcodeFormat>[
            BarcodeFormat.ean13,
            BarcodeFormat.ean8,
            BarcodeFormat.upcA,
            BarcodeFormat.upcE,
            BarcodeFormat.code128,
            BarcodeFormat.code39,
            BarcodeFormat.itf,
          ],
    detectionSpeed:
        kIsWeb ? DetectionSpeed.unrestricted : DetectionSpeed.normal,
    detectionTimeoutMs: kIsWeb ? 0 : 100,
    // Android default is only 640x480, too blurry for thin bars; newer
    // web builds use this as the ideal-resolution hint.
    cameraResolution: const Size(1920, 1080),
    autoZoom: true,
    initialZoom: _defaultZoomScale,
  );
  final TextEditingController manualCode = TextEditingController();
  bool showScanner = false;
  bool continuous = true;
  bool torchOn = false;
  double zoomScale = _defaultZoomScale;
  bool photoReading = false;
  String? photoMessage;
  bool showSlowTips = false;
  Timer? _slowTimer;
  String? lastCode;
  DateTime? lastCodeAt;
  Product? foundProduct;
  String? unknownCode;
  String? unknownRawCode;
  bool sheetOpen = false;
  int scanQty = 1;
  final List<String> sessionLog = <String>[];
  final TextEditingController newName = TextEditingController();
  final TextEditingController newUnit = TextEditingController();
  final TextEditingController newSell = TextEditingController();
  final TextEditingController newOldPrice = TextEditingController();
  final TextEditingController newCost = TextEditingController();
  final TextEditingController newImageUrl = TextEditingController();
  final TextEditingController newAisle = TextEditingController();
  final TextEditingController newRack = TextEditingController();
  final TextEditingController newShelf = TextEditingController();
  String newCategory = kCategories.first;

  AdminStore get store => widget.store;

  List<DropdownMenuItem<String>> _categoryItems(String current) =>
      store
          .categoryNamesForProduct(current)
          .map(
            (item) => DropdownMenuItem<String>(
              value: item,
              child: Text(
                '${store.categoryEmojiFor(item)}  $item',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList();

  @override
  void dispose() {
    billText.dispose();
    for (final row in rows) {
      row.dispose();
    }
    _slowTimer?.cancel();
    scanner.dispose();
    manualCode.dispose();
    newName.dispose();
    newUnit.dispose();
    newSell.dispose();
    newOldPrice.dispose();
    newCost.dispose();
    newImageUrl.dispose();
    newAisle.dispose();
    newRack.dispose();
    newShelf.dispose();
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
                    items: _categoryItems(row.category),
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

  void _armSlowTips() {
    _slowTimer?.cancel();
    showSlowTips = false;
    _slowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && showScanner && !sheetOpen) {
        setState(() => showSlowTips = true);
      }
    });
  }

  Future<void> _stopCamera() async {
    _slowTimer?.cancel();
    if (!showScanner) return;
    if (mounted) {
      setState(() {
        showScanner = false;
        torchOn = false;
        showSlowTips = false;
      });
    }
    try {
      await scanner.stop();
    } catch (_) {
      // The preview is already removed; manual entry still works.
    }
  }

  Future<void> _restartCamera() async {
    if (!mounted || !cameraScannerSupported) return;
    setState(() {
      showScanner = true;
      torchOn = false;
      zoomScale = _defaultZoomScale;
      photoMessage = null;
    });
    _armSlowTips();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await scanner.start();
      } catch (_) {
        // MobileScanner also starts when its preview is mounted.
      }
      // Start closer than the wide default so thin shelf-label bars
      // are large enough to decode. Browsers that do not expose zoom
      // ignore this; the cover-fit preview still fills the width.
      try {
        await scanner.setZoomScale(_defaultZoomScale);
      } catch (_) {
        // Zoom is not exposed to web video tracks in most browsers.
      }
    });
  }

  Future<void> _toggleTorch() async {
    try {
      await scanner.toggleTorch();
      if (mounted) setState(() => torchOn = !torchOn);
    } catch (_) {
      _snack(
        'Torch is not available in this browser. '
        'Move to brighter light instead.',
      );
    }
  }

  Future<void> _setZoom(double value) async {
    setState(() => zoomScale = value);
    try {
      await scanner.setZoomScale(value);
    } catch (_) {
      // Zoom is not exposed to web video tracks in most browsers;
      // moving the phone is the reliable control there.
    }
  }

  Future<void> _focusAt(Offset local, Size size) async {
    if (size.width <= 0 || size.height <= 0) return;
    try {
      await scanner.setFocusPoint(
        Offset(local.dx / size.width, local.dy / size.height),
      );
    } catch (_) {
      // Tap-to-focus is native-only; web autofocus keeps running.
    }
  }

  Rect _scanWindow(Size size) {
    // Tall, wide guide centred a little below the middle, where staff
    // naturally hold a shelf label: the barcode bars sit on the red
    // centre line with white quiet zones inside the gold frame.
    // Native platforms use this as the real scan window; on web it is
    // the visual guide only (mobile_scanner does not support
    // scanWindow on web), so detection itself stays unrestricted.
    final height = size.height * 0.56;
    return Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.56),
      width: size.width * 0.94,
      height: height.clamp(170.0, 220.0),
    );
  }

  Widget _scanOverlay(BuildContext context, BoxConstraints constraints) {
    final size = constraints.biggest;
    final window = _scanWindow(size);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (details) => _focusAt(details.localPosition, size),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: CustomPaint(painter: _AdminScanGuidePainter(window)),
          ),
          Positioned(
            left: 12,
            right: 12,
            top: 10,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Put the barcode bars on the red line',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'ONE barcode + white edges in gold frame - tap to focus',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Still-photo fallback when the live camera will not decode:
  /// take/choose a sharp photo of ONE barcode, decode the bars where
  /// the platform supports it, otherwise OCR the number printed
  /// under the bars and keep only check-digit-valid GTINs.
  Future<void> _readBarcodePhoto(ImageSource source) async {
    if (photoReading || sheetOpen) return;
    await _stopCamera();
    if (!mounted) return;
    XFile? picked;
    try {
      picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 95,
      );
    } catch (error) {
      if (mounted) {
        setState(() => photoMessage = 'Photo pick failed: $error');
      }
      return;
    }
    if (picked == null || !mounted) return;

    setState(() {
      photoReading = true;
      photoMessage = 'Reading barcode photo...';
    });
    final candidates = <String>[];
    void addCandidates(Iterable<String> values) {
      for (final value in values) {
        final code = value.trim();
        if (code.isNotEmpty && !candidates.contains(code)) {
          candidates.add(code);
        }
      }
    }

    try {
      // Web: browser BarcodeDetector, unrestricted formats.
      final bytes = await picked.readAsBytes();
      addCandidates(
        await detectBarcodesInPhotoBytes(
          bytes,
          picked.mimeType ?? 'image/jpeg',
        ),
      );

      // Android/iOS: decode the still image with mobile_scanner.
      if (candidates.isEmpty && !kIsWeb) {
        final photoScanner = MobileScannerController(
          // Empty format list means every format.
          formats: const <BarcodeFormat>[],
          detectionSpeed: DetectionSpeed.unrestricted,
          autoStart: false,
        );
        try {
          final capture = await photoScanner.analyzeImage(picked.path);
          addCandidates(
            capture?.barcodes
                    .map((barcode) => barcode.rawValue ?? '')
                    .where((value) => value.trim().isNotEmpty) ??
                const <String>[],
          );
        } catch (_) {
          // Fall through to OCR of the printed number.
        } finally {
          await photoScanner.dispose();
        }
      }

      // Android/iOS OCR: read the number printed under the bars.
      if (candidates.isEmpty && ocrSupported) {
        final text = await recognizeBillText(picked.path);
        if (text != null) {
          addCandidates(extractBarcodeCandidatesFromText(text));
        }
      }
    } catch (_) {
      // Honest failure below; manual entry remains available.
    }
    if (!mounted) return;
    setState(() => photoReading = false);

    if (candidates.isEmpty) {
      setState(() {
        photoMessage =
            'Could not read that photo. Take a sharp, straight photo '
            'of ONE barcode filling the frame, or type the number '
            'printed under the bars below.';
      });
      return;
    }
    setState(() => photoMessage = null);
    if (candidates.length == 1) {
      await _handleCode(candidates.first);
      return;
    }
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Which barcode?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text('More than one barcode was found in the photo.'),
            const SizedBox(height: 10),
            for (final code in candidates)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(dialogContext, code),
                  child: Text(code),
                ),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) await _handleCode(chosen);
  }

  Future<void> _handleCode(String code, {bool fromCamera = false}) async {
    final raw = code.trim();
    final normalized = normalizeBarcodeCode(raw);
    if (normalized.isEmpty || sheetOpen) return;
    final now = DateTime.now();
    if (fromCamera &&
        lastCode == normalized &&
        lastCodeAt != null &&
        now.difference(lastCodeAt!) < const Duration(seconds: 2)) {
      return;
    }
    final wasScanning = showScanner;
    await _stopCamera();
    if (!mounted) return;
    lastCode = normalized;
    lastCodeAt = now;
    manualCode.text = normalized;
    // Carton/case barcode (ITF-14 / GS1 GTIN-14, e.g. Pace Farm eggs
    // 19313715600303): receiving flow, not one retail unit.
    final carton = cartonBarcodeCode(raw);
    if (carton != null) {
      manualCode.text = carton;
      lastCode = carton;
      setState(() {
        foundProduct = null;
        unknownCode = null;
        unknownRawCode = null;
      });
      await _openCartonSheet(carton, wasScanning: wasScanning);
      return;
    }
    final product = store.productByBarcode(normalized);
    setState(() {
      foundProduct = product;
      unknownCode = product == null ? normalized : null;
      unknownRawCode = product == null ? raw : null;
      scanQty = 1;
      if (product == null) {
        newName.clear();
        newUnit.clear();
        newSell.clear();
        newOldPrice.clear();
        newCost.clear();
        newImageUrl.clear();
        newCategory = store.activeCategoryNames.isEmpty
            ? kCategories.first
            : store.activeCategoryNames.first;
      }
    });
    if (product != null) {
      await _openExistingProductSheet(product, wasScanning: wasScanning);
    } else {
      await _openNewProductSheet(
        normalized,
        rawCode: raw,
        wasScanning: wasScanning,
      );
    }
  }

  Future<_PublicProductLookup?> _lookupPublicProduct(String barcode) async {
    if (!RegExp(r'^\d{8}$|^\d{12,13}$').hasMatch(barcode)) return null;
    try {
      final uri = Uri.https(
        'world.openfoodfacts.org',
        '/api/v2/product/$barcode.json',
        <String, String>{
          'fields':
              'product_name,brands,quantity,categories,image_front_url,image_url,code',
        },
      );
      final response = await http
          .get(uri, headers: const <String, String>{
            'Accept': 'application/json',
          })
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['status'] != 1) {
        return null;
      }
      final product = decoded['product'];
      if (product is! Map) return null;
      String text(String key) => (product[key] ?? '').toString().trim();
      final brand = text('brands').split(',').first.trim();
      var name = text('product_name');
      if (brand.isNotEmpty &&
          name.isNotEmpty &&
          !name.toLowerCase().startsWith(brand.toLowerCase())) {
        name = '$brand $name';
      }
      if (name.isEmpty) return null;
      final image = text('image_front_url').isNotEmpty
          ? text('image_front_url')
          : text('image_url');
      return _PublicProductLookup(
        name: name,
        unit: text('quantity'),
        categories: text('categories'),
        imageUrl: image.startsWith('http') ? image : '',
      );
    } catch (_) {
      return null;
    }
  }

  Widget _sheetBranchSelector(
    String selected,
    ValueChanged<String> onChanged,
  ) {
    return Row(
      children: <Widget>[
        for (final branch in kBranches) ...<Widget>[
          Expanded(
            child: ChoiceChip(
              label: SizedBox(
                width: double.infinity,
                child: Text(branch.name, textAlign: TextAlign.center),
              ),
              selected: selected == branch.id,
              onSelected: (_) => onChanged(branch.id),
            ),
          ),
          if (branch != kBranches.last) const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _qtyStepper({
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          tooltip: 'Less',
          visualDensity: VisualDensity.compact,
          onPressed: value > 1 ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove_circle_outline, color: kGreen),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: kGreen,
            ),
          ),
        ),
        IconButton(
          tooltip: 'More',
          visualDensity: VisualDensity.compact,
          onPressed: () => onChanged(value + 1),
          icon: const Icon(Icons.add_circle_outline, color: kGreen),
        ),
      ],
    );
  }

  /// Carton receiving: scan a supplier carton (ITF-14/GTIN-14),
  /// link it to a retail product (or create one), enter units per
  /// carton + cartons received, and stock goes up by the total
  /// retail units. The carton barcode and pack size are saved on
  /// the product, so the next scan of the same carton is quick.
  Future<void> _openCartonSheet(
    String carton, {
    required bool wasScanning,
  }) async {
    if (sheetOpen || !mounted) return;
    sheetOpen = true;
    final retail = retailBarcodeFromCarton(carton);
    final knownCarton = store.productByCartonBarcode(carton);
    final retailMatch = knownCarton ?? store.productByBarcode(retail);
    var sheetBranch = branchId;
    var cartons = 1;
    var busy = false;
    String? error;
    DateTime? expiry;
    // Link existing product, or create a new retail product.
    var linkExisting = retailMatch != null;
    Product? selected = retailMatch;
    final search = TextEditingController();
    final isPaceEggs = carton == '19313715600303';
    final name = TextEditingController(
      text: isPaceEggs ? 'Pace Farm Large Eggs' : '',
    );
    final unit = TextEditingController(text: isPaceEggs ? '30 eggs' : '');
    final sell = TextEditingController();
    var category = isPaceEggs
        ? 'Dairy & Fresh'
        : (store.activeCategoryNames.isEmpty
            ? kCategories.first
            : store.activeCategoryNames.first);
    final unitsPerCarton = TextEditingController(
      text: '${knownCarton?.unitsPerCarton ?? (isPaceEggs ? 6 : '')}',
    );
    final packLabel = TextEditingController(
      text: knownCarton?.cartonPackLabel ??
          (isPaceEggs ? '6 x 30 eggs' : ''),
    );
    final costPerCarton = TextEditingController(
      text: knownCarton?.cartonCostPrice?.toStringAsFixed(2) ?? '',
    );
    final startLocation = retailMatch?.locationAt(sheetBranch);
    final aisle = TextEditingController(
      text: (startLocation?.aisle.isNotEmpty ?? false)
          ? startLocation!.aisle
          : newAisle.text,
    );
    final rack = TextEditingController(
      text: (startLocation?.rack.isNotEmpty ?? false)
          ? startLocation!.rack
          : newRack.text,
    );
    final shelf = TextEditingController(
      text: (startLocation?.shelf.isNotEmpty ?? false)
          ? startLocation!.shelf
          : newShelf.text,
    );

    int unitsValue() => int.tryParse(unitsPerCarton.text.trim()) ?? 0;
    double? costValue() {
      final text = costPerCarton.text.trim();
      return text.isEmpty ? null : double.tryParse(text);
    }

    final continueScanning = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final units = unitsValue();
            final totalUnits = cartons * units;
            final cost = costValue();
            final query = search.text.trim().toLowerCase();
            final matches = query.isEmpty
                ? const <Product>[]
                : store.products
                    .where((product) =>
                        product.name.toLowerCase().contains(query) ||
                        product.category.toLowerCase().contains(query) ||
                        (product.barcode ?? '').contains(query) ||
                        (product.cartonBarcode ?? '').contains(query))
                    .take(6)
                    .toList();

            Future<void> save(bool continueAfterSave) async {
              if (busy) return;
              String? validation;
              if (units <= 0) {
                validation = 'Enter units per carton (retail packs '
                    'inside one carton).';
              } else if (costPerCarton.text.trim().isNotEmpty &&
                  (cost == null || cost < 0 || !cost.isFinite)) {
                validation = 'Enter a valid cost per carton, or leave '
                    'it blank.';
              } else if (linkExisting && selected == null) {
                validation = 'Search and select the existing product '
                    'to link this carton to.';
              } else if (!linkExisting && name.text.trim().isEmpty) {
                validation = 'Enter the retail product name.';
              } else if (!linkExisting &&
                  (double.tryParse(sell.text.trim()) ?? 0) <= 0) {
                validation = 'Enter selling price per retail unit.';
              }
              if (validation != null) {
                setSheetState(() => error = validation);
                return;
              }
              setSheetState(() {
                busy = true;
                error = null;
              });
              final location = StoreLocation(
                aisle: aisle.text.trim(),
                rack: rack.text.trim(),
                shelf: shelf.text.trim(),
              );
              Product product;
              String? saveError;
              if (linkExisting) {
                product = selected!;
                saveError = await store.receiveCarton(
                  product: product,
                  branchId: sheetBranch,
                  cartonBarcode: carton,
                  cartons: cartons,
                  unitsPerCarton: units,
                  cartonPackLabel: packLabel.text,
                  costPerCarton: cost,
                  expiryDate: expiry,
                  location: location,
                );
              } else {
                final result = await store.createProductFromScan(
                  barcode: retail,
                  name: name.text,
                  category: category,
                  unit: unit.text,
                  sellingPrice: double.parse(sell.text.trim()),
                  costPrice:
                      cost == null ? null : cost / units,
                  branchId: sheetBranch,
                  qty: totalUnits,
                  location: location,
                  cartonBarcode: carton,
                  unitsPerCarton: units,
                  cartonPackLabel: packLabel.text,
                  cartonCostPrice: cost,
                );
                product = result.$1;
                saveError = result.$2;
                if (saveError == null && expiry != null) {
                  // Expiry tracking only; stock already added above.
                  await store.addStockBatch(StockBatch(
                    id: 'batch-${DateTime.now().microsecondsSinceEpoch}',
                    productId: product.id,
                    productName: product.name,
                    branchId: sheetBranch,
                    batchCode:
                        'CARTON-${expiry!.year}-${expiry!.month.toString().padLeft(2, '0')}-${expiry!.day.toString().padLeft(2, '0')}',
                    expiryDate: expiry!,
                    qty: totalUnits,
                  ));
                }
              }
              if (!sheetContext.mounted) return;
              if (saveError != null) {
                setSheetState(() {
                  busy = false;
                  error = saveError;
                });
                return;
              }
              if (mounted) {
                setState(() {
                  branchId = sheetBranch;
                  newAisle.text = aisle.text;
                  newRack.text = rack.text;
                  newShelf.text = shelf.text;
                  sessionLog.insert(
                    0,
                    'Carton: $cartons x $units = +$totalUnits '
                    '${product.name} to ${branchById(sheetBranch).name} '
                    '(stock now ${product.stockAt(sheetBranch)})',
                  );
                  manualCode.clear();
                  lastCode = null;
                });
              }
              Navigator.of(sheetContext).pop(continueAfterSave);
            }

            Widget numberField(
              TextEditingController controller,
              String label, {
              String? hint,
              bool decimal = false,
            }) {
              return TextField(
                controller: controller,
                keyboardType: TextInputType.numberWithOptions(
                  decimal: decimal,
                ),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(
                    RegExp(decimal ? r'[0-9.]' : r'[0-9]'),
                  ),
                ],
                onChanged: (_) => setSheetState(() {}),
                decoration: InputDecoration(labelText: label, hintText: hint),
              );
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 680,
                  maxHeight: MediaQuery.sizeOf(context).height * 0.92,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const CircleAvatar(
                            backgroundColor: Color(0xFFF3E8C8),
                            child:
                                Icon(Icons.inventory_2_outlined, color: kGreen),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  knownCarton != null
                                      ? 'Carton found - receive stock'
                                      : 'New carton - link or create item',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: kGreen,
                                  ),
                                ),
                                Text(
                                  'Carton barcode $carton · retail barcode '
                                  '$retail',
                                  style: const TextStyle(color: kMuted),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: busy
                                ? null
                                : () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (knownCarton != null)
                        Card(
                          child: ListTile(
                            leading: ProductThumb(product: knownCarton, size: 42),
                            title: Text(
                              knownCarton.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w900),
                            ),
                            subtitle: Text(
                              '${knownCarton.category} · ${knownCarton.unit}'
                              '${knownCarton.cartonLabel.isEmpty ? '' : '\n${knownCarton.cartonLabel}'}',
                            ),
                          ),
                        )
                      else ...<Widget>[
                        SegmentedButton<bool>(
                          segments: const <ButtonSegment<bool>>[
                            ButtonSegment<bool>(
                              value: true,
                              icon: Icon(Icons.link),
                              label: Text('Link existing'),
                            ),
                            ButtonSegment<bool>(
                              value: false,
                              icon: Icon(Icons.add_box_outlined),
                              label: Text('Create new'),
                            ),
                          ],
                          selected: <bool>{linkExisting},
                          onSelectionChanged: (value) => setSheetState(
                              () => linkExisting = value.first),
                        ),
                        const SizedBox(height: 10),
                        if (linkExisting) ...<Widget>[
                          if (selected != null)
                            Card(
                              child: ListTile(
                                leading:
                                    ProductThumb(product: selected!, size: 42),
                                title: Text(
                                  selected!.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w900),
                                ),
                                subtitle: Text(
                                  '${selected!.category} · ${selected!.unit} · '
                                  '${money(selected!.price)}',
                                ),
                                trailing: IconButton(
                                  tooltip: 'Change product',
                                  onPressed: () =>
                                      setSheetState(() => selected = null),
                                  icon: const Icon(Icons.swap_horiz),
                                ),
                              ),
                            )
                          else ...<Widget>[
                            TextField(
                              controller: search,
                              autofocus: true,
                              onChanged: (_) => setSheetState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Search existing product',
                                hintText: 'Name, category or barcode',
                                prefixIcon: Icon(Icons.search, color: kGreen),
                              ),
                            ),
                            for (final product in matches)
                              ListTile(
                                dense: true,
                                leading:
                                    ProductThumb(product: product, size: 36),
                                title: Text(product.name),
                                subtitle: Text(
                                  '${product.category} · ${product.unit}',
                                ),
                                onTap: () =>
                                    setSheetState(() => selected = product),
                              ),
                            if (query.isNotEmpty && matches.isEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  'No matching product. Use Create new.',
                                  style: TextStyle(color: kMuted),
                                ),
                              ),
                          ],
                        ] else ...<Widget>[
                          TextField(
                            controller: name,
                            autofocus: true,
                            decoration: const InputDecoration(
                              labelText: 'Retail product name *',
                              hintText: 'Example: Pace Farm Large Eggs',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: <Widget>[
                              Expanded(
                                flex: 3,
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey<String>(category),
                                  initialValue: category,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                      labelText: 'Category'),
                                  items: _categoryItems(category),
                                  onChanged: (value) {
                                    if (value != null) {
                                      setSheetState(() => category = value);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: unit,
                                  decoration: const InputDecoration(
                                    labelText: 'Retail unit',
                                    hintText: '30 eggs',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 2,
                                child: numberField(
                                  sell,
                                  'Sell A\$ / unit *',
                                  decimal: true,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: numberField(
                              unitsPerCarton,
                              'Units per carton *',
                              hint: '6',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: packLabel,
                              decoration: const InputDecoration(
                                labelText: 'Pack size',
                                hintText: '6 x 30 eggs',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: numberField(
                              costPerCarton,
                              'Cost A\$ / carton',
                              decimal: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          const Text(
                            'Cartons received',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const Spacer(),
                          _qtyStepper(
                            value: cartons,
                            onChanged: (value) =>
                                setSheetState(() => cartons = value),
                          ),
                        ],
                      ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF3EC),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          units <= 0
                              ? 'Enter units per carton to see total stock.'
                              : '$cartons carton(s) x $units units = '
                                  '+$totalUnits retail units'
                                  '${cost == null ? '' : ' · cost ${money(cost / units)} per unit'}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: kGreen,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _sheetBranchSelector(
                        sheetBranch,
                        (value) => setSheetState(() => sheetBranch = value),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: expiry ??
                                            DateTime.now()
                                                .add(const Duration(days: 14)),
                                        firstDate: DateTime.now()
                                            .subtract(const Duration(days: 1)),
                                        lastDate: DateTime.now()
                                            .add(const Duration(days: 3650)),
                                      );
                                      if (picked != null) {
                                        setSheetState(() => expiry = picked);
                                      }
                                    },
                              icon: const Icon(Icons.event_outlined),
                              label: Text(
                                expiry == null
                                    ? 'Expiry date (optional)'
                                    : 'Expires ${expiry!.day}/${expiry!.month}/${expiry!.year}',
                              ),
                            ),
                          ),
                          if (expiry != null)
                            IconButton(
                              tooltip: 'Clear expiry',
                              onPressed: () =>
                                  setSheetState(() => expiry = null),
                              icon: const Icon(Icons.clear),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Store location for selected branch (optional)',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: aisle,
                              decoration: const InputDecoration(
                                labelText: 'Aisle no.',
                                hintText: '3',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: rack,
                              decoration: const InputDecoration(
                                labelText: 'Rack no.',
                                hintText: 'R2',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: shelf,
                              decoration: const InputDecoration(
                                labelText: 'Shelf no.',
                                hintText: 'S1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (error != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          error!,
                          style: const TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: busy ? null : () => save(false),
                              child: const Text('Receive carton'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: FilledButton.icon(
                              onPressed: busy ? null : () => save(true),
                              icon: busy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.qr_code_scanner),
                              label: const Text('Receive & continue scanning'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    sheetOpen = false;
    for (final controller in <TextEditingController>[
      search,
      name,
      unit,
      sell,
      unitsPerCarton,
      packLabel,
      costPerCarton,
      aisle,
      rack,
      shelf,
    ]) {
      controller.dispose();
    }
    if (!mounted) return;
    if (continueScanning == true) {
      _snack('Carton received. Ready for next scan.');
      await _restartCamera();
    } else if (continueScanning == false) {
      _snack('Carton received and stock added.');
    }
  }

  Future<void> _openExistingProductSheet(
    Product product, {
    required bool wasScanning,
  }) async {
    if (sheetOpen || !mounted) return;
    sheetOpen = true;
    var sheetBranch = branchId;
    var qty = 1;
    var busy = false;
    String? error;
    final continueScanning = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Future<void> save(bool continueAfterSave) async {
              if (busy) return;
              setSheetState(() {
                busy = true;
                error = null;
              });
              final saveError =
                  await store.addStockFromScan(product, sheetBranch, qty);
              if (!sheetContext.mounted) return;
              if (saveError != null) {
                setSheetState(() {
                  busy = false;
                  error = saveError;
                });
                return;
              }
              if (mounted) {
                setState(() {
                  branchId = sheetBranch;
                  sessionLog.insert(
                    0,
                    '+$qty ${product.name} to '
                    '${branchById(sheetBranch).name} '
                    '(stock now ${product.stockAt(sheetBranch)})',
                  );
                  foundProduct = null;
                  manualCode.clear();
                  lastCode = null;
                });
              }
              Navigator.of(sheetContext).pop(continueAfterSave);
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        ProductThumb(product: product, size: 48),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                'Product found - add stock',
                                style: TextStyle(
                                  color: kMuted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                product.name,
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w900,
                                  color: kGreen,
                                ),
                              ),
                              Text(
                                '${product.category} - ${product.unit}',
                                style: const TextStyle(color: kMuted),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: <Widget>[
                                  Text(
                                    money(product.price),
                                    style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w900,
                                      color: kGreen,
                                    ),
                                  ),
                                  if (product.hasOldPrice) ...<Widget>[
                                    Text(
                                      money(product.oldPrice!),
                                      style: const TextStyle(
                                        fontSize: 16,
                                        color: kMuted,
                                        decoration:
                                            TextDecoration.lineThrough,
                                        decorationThickness: 2,
                                      ),
                                    ),
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      backgroundColor:
                                          const Color(0xFFFFF4D6),
                                      label: Text(
                                        product.saveLabel,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF8A6D00),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed:
                              busy ? null : () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _sheetBranchSelector(
                      sheetBranch,
                      (value) => setSheetState(() => sheetBranch = value),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Stock now: Cobblebank '
                      '${product.stockAt('cobblebank')}, Delahey '
                      '${product.stockAt('delahey')}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      product.hasLocationAt(sheetBranch)
                          ? '📍 ${branchById(sheetBranch).name}: '
                              '${product.locationLabelAt(sheetBranch)}'
                          : '📍 No aisle/rack set for '
                              '${branchById(sheetBranch).name} yet',
                      style: const TextStyle(
                        color: kGreen,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Row(
                      children: <Widget>[
                        const Text(
                          'Add quantity',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        _qtyStepper(
                          value: qty,
                          onChanged: (value) =>
                              setSheetState(() => qty = value),
                        ),
                      ],
                    ),
                    if (error != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: busy ? null : () => save(false),
                            child: const Text('Add stock'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: busy ? null : () => save(true),
                            icon: busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.qr_code_scanner),
                            label: const Text('Add & continue scanning'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    sheetOpen = false;
    if (!mounted) return;
    if (continueScanning == true) {
      _snack('Stock added. Ready for next scan.');
      await _restartCamera();
    } else if (continueScanning == false) {
      _snack('Stock added.');
    }
  }

  Future<void> _openNewProductSheet(
    String barcode, {
    required String rawCode,
    required bool wasScanning,
  }) async {
    if (sheetOpen || !mounted) return;
    sheetOpen = true;
    var sheetBranch = branchId;
    var qty = 1;
    var busy = false;
    var categoryTouched = false;
    String? error;
    var lookupStatus = 'Checking public product database...';
    var lookupBusy = true;
    StateSetter? updateSheet;

    void refreshSheet() {
      if (sheetOpen && updateSheet != null) updateSheet!(() {});
    }

    unawaited(() async {
      final lookup = await _lookupPublicProduct(barcode);
      if (!mounted || unknownCode != barcode) return;
      lookupBusy = false;
      if (lookup == null) {
        lookupStatus =
            'No public product match found. Enter the pack details below.';
      } else {
        if (newName.text.trim().isEmpty) newName.text = lookup.name;
        if (newUnit.text.trim().isEmpty) newUnit.text = lookup.unit;
        if (newImageUrl.text.trim().isEmpty) {
          newImageUrl.text = lookup.imageUrl;
        }
        if (!categoryTouched) {
          newCategory = guessCategory('${lookup.name} ${lookup.categories}');
        }
        lookupStatus =
            'Public match from Open Food Facts. Please check name, unit and photo before saving.';
      }
      refreshSheet();
    }());

    final gtin14 = scannedGtin14Code(rawCode);
    final continueScanning = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            updateSheet = setSheetState;

            Future<void> save(bool continueAfterSave) async {
              if (busy) return;
              final name = newName.text.trim();
              final sell = double.tryParse(newSell.text.trim()) ?? 0;
              final costText = newCost.text.trim();
              final cost = costText.isEmpty ? null : double.tryParse(costText);
              final oldText = newOldPrice.text.trim();
              final oldPrice = oldText.isEmpty ? null : double.tryParse(oldText);
              final imageUrl = newImageUrl.text.trim();
              String? validation;
              if (name.isEmpty) {
                validation = 'Enter product name.';
              } else if (sell <= 0 || !sell.isFinite) {
                validation = 'Enter selling price greater than zero.';
              } else if (costText.isNotEmpty &&
                  (cost == null || cost < 0 || !cost.isFinite)) {
                validation = 'Enter a valid cost price, or leave it blank.';
              } else if (oldText.isNotEmpty &&
                  (oldPrice == null || !oldPrice.isFinite || oldPrice <= sell)) {
                validation =
                    'Old price must be higher than selling price, or blank.';
              } else if (imageUrl.isNotEmpty &&
                  !imageUrl.startsWith('https://') &&
                  !imageUrl.startsWith('http://')) {
                validation = 'Photo URL must start with https:// or http://.';
              }
              if (validation != null) {
                setSheetState(() => error = validation);
                return;
              }
              setSheetState(() {
                busy = true;
                error = null;
              });
              final result = await store.createProductFromScan(
                barcode: barcode,
                name: name,
                category: newCategory,
                unit: newUnit.text,
                sellingPrice: sell,
                oldPrice: oldPrice,
                costPrice: cost,
                imageUrl: imageUrl,
                branchId: sheetBranch,
                qty: qty,
                location: StoreLocation(
                  aisle: newAisle.text.trim(),
                  rack: newRack.text.trim(),
                  shelf: newShelf.text.trim(),
                ),
              );
              if (!sheetContext.mounted) return;
              final product = result.$1;
              final saveError = result.$2;
              if (saveError != null) {
                setSheetState(() {
                  busy = false;
                  error = saveError;
                });
                return;
              }
              if (mounted) {
                setState(() {
                  branchId = sheetBranch;
                  sessionLog.insert(
                    0,
                    'Created ${product.name} +$qty to '
                    '${branchById(sheetBranch).name}',
                  );
                  unknownCode = null;
                  unknownRawCode = null;
                  foundProduct = null;
                  manualCode.clear();
                  lastCode = null;
                });
              }
              Navigator.of(sheetContext).pop(continueAfterSave);
            }

            final imageUrl = newImageUrl.text.trim();
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 680,
                  maxHeight: MediaQuery.sizeOf(context).height * 0.92,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const CircleAvatar(
                            backgroundColor: Color(0xFFF3E8C8),
                            child: Icon(Icons.add_box_outlined, color: kGreen),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  'New item found',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: kGreen,
                                  ),
                                ),
                                Text(
                                  'Check details, save, then keep scanning.',
                                  style: TextStyle(color: kMuted),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: busy
                                ? null
                                : () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: <Widget>[
                          Chip(
                            avatar: const Icon(Icons.barcode_reader, size: 17),
                            label: Text('Manufacturer barcode $barcode'),
                          ),
                          if (gtin14 != null)
                            Chip(
                              avatar: const Icon(Icons.inventory_2_outlined,
                                  size: 17),
                              label: Text('Scanned carton GTIN $gtin14'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (lookupBusy)
                            const Padding(
                              padding: EdgeInsets.only(top: 2, right: 8),
                              child: SizedBox(
                                width: 15,
                                height: 15,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                          Expanded(
                            child: Text(
                              lookupStatus,
                              style: const TextStyle(
                                color: kGreen,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (imageUrl.startsWith('http')) ...<Widget>[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.network(
                                imageUrl,
                                width: 72,
                                height: 72,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const SizedBox(
                                  width: 72,
                                  height: 72,
                                  child: Icon(
                                    Icons.image_not_supported_outlined,
                                    color: kMuted,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: TextField(
                              controller: newName,
                              autofocus: true,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Product name *',
                                hintText: 'Example: Pepsi Max 1.25 L',
                              ),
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
                              key: ValueKey<String>(newCategory),
                              initialValue: newCategory,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: 'Category'),
                              items: _categoryItems(newCategory),
                              onChanged: (value) {
                                if (value != null) {
                                  categoryTouched = true;
                                  setSheetState(() => newCategory = value);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: newUnit,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Unit / size',
                                hintText: '1.25 L',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: newCost,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              inputFormatters: <TextInputFormatter>[
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9.]'),
                                ),
                              ],
                              decoration:
                                  const InputDecoration(labelText: 'Cost A\$'),
                              onChanged: (value) {
                                final cost =
                                    double.tryParse(value.trim()) ?? 0;
                                if (cost > 0 && newSell.text.trim().isEmpty) {
                                  newSell.text = suggestedSellingPrice(cost)
                                      .toStringAsFixed(2);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: newSell,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              inputFormatters: <TextInputFormatter>[
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9.]'),
                                ),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Selling price A\$ *',
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Column(
                            children: <Widget>[
                              const Text(
                                'Stock qty',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: kMuted,
                                ),
                              ),
                              _qtyStepper(
                                value: qty,
                                onChanged: (value) =>
                                    setSheetState(() => qty = value),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: newOldPrice,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9.]'),
                          ),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Old / compare price A\$ (optional)',
                          helperText:
                              'Shown struck through with Save amount, '
                              'e.g. A\$5.00 -> Save A\$0.71',
                        ),
                      ),
                      const SizedBox(height: 10),
                      _sheetBranchSelector(
                        sheetBranch,
                        (value) => setSheetState(() => sheetBranch = value),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Store location for selected branch (optional)',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: newAisle,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Aisle no.',
                                hintText: '3',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: newRack,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Rack no.',
                                hintText: 'R2',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: newShelf,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Shelf no.',
                                hintText: 'S1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Location stays filled for the next scan, so a '
                        'whole rack can be added quickly. Clear it if '
                        'the next item is elsewhere.',
                        style: TextStyle(color: kMuted, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: newImageUrl,
                        keyboardType: TextInputType.url,
                        onChanged: (_) => setSheetState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Photo URL (optional)',
                          prefixIcon:
                              Icon(Icons.photo_outlined, color: kGreen),
                        ),
                      ),
                      if (error != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          error!,
                          style: const TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: busy ? null : () => save(false),
                              child: const Text('Save item'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: FilledButton.icon(
                              onPressed: busy ? null : () => save(true),
                              icon: busy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.qr_code_scanner),
                              label: const Text('Save & continue scanning'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    updateSheet = null;
    sheetOpen = false;
    if (!mounted) return;
    if (continueScanning == true) {
      _snack('Item saved. Ready for next scan.');
      await _restartCamera();
    } else if (continueScanning == false) {
      _snack('Item saved and stock added.');
    }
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
          'Scan a pack or a supplier carton (ITF-14). Cartons open '
          'carton receiving; existing items open quick stock; '
          'new items open a short create form and the camera stops '
          'until you save.',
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
                    ? () => showScanner ? _stopCamera() : _restartCamera()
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
            borderRadius: BorderRadius.circular(18),
            child: Container(
              height: 380,
              color: Colors.black,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  return MobileScanner(
                    controller: scanner,
                    // Cover fills the full width with no black side
                    // bars, so the label is large on screen. Staff
                    // keep the whole barcode plus white edges inside
                    // the gold frame, which stays inside the preview.
                    fit: BoxFit.cover,
                    scanWindow: _scanWindow(size),
                    overlayBuilder: _scanOverlay,
                    errorBuilder: (context, error) => Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          const Icon(
                            Icons.no_photography_outlined,
                            size: 42,
                            color: kGreen,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Camera is not available or permission was '
                            'denied. Allow camera access, or type the '
                            'KF barcode number below.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: kMuted),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            error.errorCode.name,
                            style: const TextStyle(
                              color: kMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    onDetect: (capture) {
                      for (final barcode in capture.barcodes) {
                        final value = barcode.rawValue;
                        if (value != null && value.trim().isNotEmpty) {
                          unawaited(_handleCode(value, fromCamera: true));
                          break;
                        }
                      }
                    },
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              IconButton.filledTonal(
                tooltip: torchOn ? 'Torch off' : 'Torch on',
                onPressed: _toggleTorch,
                icon: Icon(
                  torchOn ? Icons.flashlight_on : Icons.flashlight_off,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.zoom_in, color: kGreen),
              Expanded(
                child: Slider(
                  value: zoomScale,
                  max: 0.6,
                  divisions: 12,
                  label: 'Zoom',
                  onChanged: _setZoom,
                ),
              ),
              TextButton(
                onPressed: () => _setZoom(_defaultZoomScale),
                child: const Text('Default'),
              ),
            ],
          ),
          if (kIsWeb)
            const Text(
              'Preview starts zoomed in. Torch and zoom depend on the '
              'browser; if they do nothing, use brighter light, hold '
              'the bars on the red line, or use Take photo below.',
              style: TextStyle(color: kMuted, fontSize: 12.5),
            ),
          if (showSlowTips) ...<Widget>[
            const SizedBox(height: 10),
            Card(
              color: const Color(0xFFFFF4D6),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Icon(Icons.lightbulb_outline, color: kGold),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Still scanning? 1) Put the barcode bars on '
                        'the red line, ONE barcode only, white edges '
                        'inside the gold frame. 2) Hold straight and '
                        'steady, tap the barcode to focus, avoid '
                        'glare. 3) Tap Take photo to read barcode '
                        'below, or type the KF number printed under '
                        'the bars.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton.icon(
                onPressed: photoReading
                    ? null
                    : () => unawaited(
                          _readBarcodePhoto(ImageSource.camera),
                        ),
                icon: photoReading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.photo_camera_outlined),
                label: const Text('Take photo to read barcode'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: photoReading
                  ? null
                  : () => unawaited(
                        _readBarcodePhoto(ImageSource.gallery),
                      ),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose photo'),
            ),
          ],
        ),
        if (photoMessage != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            photoMessage!,
            style: TextStyle(
              color: photoReading ? kMuted : Colors.red.shade700,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: manualCode,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  labelText: 'Or type KF / barcode number',
                  hintText: 'e.g. 2008990209005',
                  helperText: 'Printed under the bars - fastest if camera is blurry',
                  prefixIcon: Icon(Icons.barcode_reader, color: kGreen),
                ),
                onSubmitted: (value) => unawaited(_handleCode(value)),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => unawaited(_handleCode(manualCode.text)),
              child: const Text('Look up code'),
            ),
          ],
        ),
        if (product != null) ...<Widget>[
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              leading: ProductThumb(product: product, size: 42),
              title: Text(
                product.name,
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: Text(
                'Existing item - ${product.category} - ${product.unit}',
              ),
              trailing: FilledButton(
                onPressed: () =>
                    _openExistingProductSheet(product, wasScanning: false),
                child: const Text('Add stock'),
              ),
            ),
          ),
        ],
        if (unknownCode != null) ...<Widget>[
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFF3E8C8),
                child: Icon(Icons.add_box_outlined, color: kGreen),
              ),
              title: const Text(
                'New item',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: Text('Manufacturer barcode $unknownCode'),
              trailing: FilledButton(
                onPressed: () => _openNewProductSheet(
                  unknownCode!,
                  rawCode: unknownRawCode ?? unknownCode!,
                  wasScanning: false,
                ),
                child: const Text('Create item'),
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
                setState(() => mode = selection.first);
                if (mode == 0) unawaited(_stopCamera());
              },
            ),
          ),
          Expanded(child: mode == 0 ? _billTab() : _barcodeTab()),
        ],
      ),
    );
  }
}


/// Dimmed surround with gold corner brackets and a centre line, so
/// staff can see exactly where the one whole barcode must sit.
class _AdminScanGuidePainter extends CustomPainter {
  const _AdminScanGuidePainter(this.window);

  final Rect window;

  @override
  void paint(Canvas canvas, Size size) {
    final surround = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(
        RRect.fromRectAndRadius(window, const Radius.circular(16)),
      )
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      surround,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );

    final corner = Paint()
      ..color = kGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const len = 30.0;
    final r = window;
    canvas.drawLine(Offset(r.left, r.top + len), Offset(r.left, r.top), corner);
    canvas.drawLine(Offset(r.left, r.top), Offset(r.left + len, r.top), corner);
    canvas.drawLine(
        Offset(r.right - len, r.top), Offset(r.right, r.top), corner);
    canvas.drawLine(
        Offset(r.right, r.top), Offset(r.right, r.top + len), corner);
    canvas.drawLine(
        Offset(r.right, r.bottom - len), Offset(r.right, r.bottom), corner);
    canvas.drawLine(
        Offset(r.right, r.bottom), Offset(r.right - len, r.bottom), corner);
    canvas.drawLine(
        Offset(r.left + len, r.bottom), Offset(r.left, r.bottom), corner);
    canvas.drawLine(
        Offset(r.left, r.bottom), Offset(r.left, r.bottom - len), corner);

    canvas.drawLine(
      Offset(r.left + 14, r.center.dy),
      Offset(r.right - 14, r.center.dy),
      Paint()
        ..color = const Color(0xFFE5484D).withValues(alpha: 0.85)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_AdminScanGuidePainter oldDelegate) =>
      oldDelegate.window != window;
}
