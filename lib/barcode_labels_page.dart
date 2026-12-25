// Admin barcode labels: generate Kisaan internal barcodes for all
// products, select all/category, set quantities and label size,
// preview shelf labels, print them (PDF print preview) and copy
// the label sheet.
// Manufacturer pack barcode stays separate and is shown small.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'barcode_label_print.dart';
import 'barcode_widget.dart';
import 'models.dart';
import 'product_thumb.dart';
import 'store.dart';

class BarcodeLabelsPage extends StatefulWidget {
  const BarcodeLabelsPage({
    super.key,
    required this.store,
    this.initialProductIds = const <String>{},
    this.initialBranchId,
  });

  final AdminStore store;

  /// When opened from one product row, only that product starts selected.
  /// Empty means the bulk page starts with every product selected.
  final Set<String> initialProductIds;
  final String? initialBranchId;

  @override
  State<BarcodeLabelsPage> createState() => _BarcodeLabelsPageState();
}

class _BarcodeLabelsPageState extends State<BarcodeLabelsPage> {
  final Set<String> _selected = <String>{};
  final Map<String, int> _qty = <String, int>{};
  String _category = 'All';
  String _search = '';
  late String _branchId;
  String _size = '50x30';
  bool _generating = false;
  bool _printing = false;
  bool _seededSelection = false;
  bool _showLocation = true;
  bool _showOldPrice = true;

  AdminStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _branchId = widget.initialBranchId ?? kDefaultBranchId;
  }

  List<Product> get _visible {
    final query = _search.trim().toLowerCase();
    return store.products.where((product) {
      if (_category != 'All' && product.category != _category) return false;
      if (query.isEmpty) return true;
      return product.name.toLowerCase().contains(query) ||
          product.category.toLowerCase().contains(query) ||
          product.locationSearchText.contains(query) ||
          (product.internalBarcode ?? '').contains(query) ||
          (product.barcode ?? '').toLowerCase().contains(query);
    }).toList();
  }

  List<Product> get _chosen =>
      store.products.where((p) => _selected.contains(p.id)).toList();

  int get _totalLabels =>
      _chosen.fold(0, (sum, p) => sum + (_qty[p.id] ?? 1));

  /// A category chip or search narrows the preview/print scope to the
  /// visible products, so switching category refreshes the preview
  /// instead of still showing the previous category selection.
  /// The global selection is kept and counted separately.
  bool get _filterActive => _category != 'All' || _search.trim().isNotEmpty;

  String get _scopeName {
    if (_search.trim().isNotEmpty) return 'Search: ${_search.trim()}';
    return _category == 'All' ? 'All categories' : _category;
  }

  List<Product> get _visibleChosen =>
      _visible.where((p) => _selected.contains(p.id)).toList();

  /// Products the preview, Print selected, Share PDF and Copy use.
  List<Product> get _scopeChosen => _filterActive ? _visibleChosen : _chosen;

  int get _scopeLabels =>
      _scopeChosen.fold(0, (sum, p) => sum + (_qty[p.id] ?? 1));

  void _onCategoryChanged(String category) {
    setState(() {
      _category = category;
      // Refresh the preview for the new category: if nothing in it is
      // ticked yet, tick the whole visible category so its labels show
      // straight away. Selections in other categories are preserved.
      final visible = _visible;
      if (visible.isNotEmpty &&
          !visible.any((p) => _selected.contains(p.id))) {
        _selected.addAll(visible.map((p) => p.id));
      }
    });
  }

  static const int _previewLimit = 20;

  /// Every selected label, quantities included, capped for display.
  /// Printing/copying still include all selected labels.
  List<Product> get _previewLabels {
    final labels = <Product>[];
    for (final product in _scopeChosen) {
      for (var i = 0; i < (_qty[product.id] ?? 1); i++) {
        if (labels.length >= _previewLimit) return labels;
        labels.add(product);
      }
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        if (!_seededSelection && store.products.isNotEmpty) {
          _seededSelection = true;
          if (widget.initialProductIds.isEmpty) {
            _selected.addAll(store.products.map((p) => p.id));
          } else {
            _selected.addAll(
              store.products
                  .where((p) => widget.initialProductIds.contains(p.id))
                  .map((p) => p.id),
            );
          }
        }
        final missing =
            store.products.where((p) => !p.hasInternalBarcode).length;
        final categories = <String>[
          'All',
          ...store.allCategoryNames.where(
            (c) => store.products.any((p) => p.category == c),
          ),
        ];
        return Scaffold(
          appBar: AppBar(title: const Text('Barcode labels')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Text(
                '${store.products.length} products - '
                '${store.products.length - missing} with Kisaan barcode'
                '${missing > 0 ? ' - $missing missing' : ''}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Stick the Kisaan label on loose/store-packed items. '
                'Packaged items keep their manufacturer barcode too - '
                'POS scans both codes.',
                style: TextStyle(color: kMuted),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _generating ? null : _generate,
                icon: const Icon(Icons.barcode_reader),
                label: Text(
                  missing > 0
                      ? 'Generate barcodes for $missing products'
                      : 'Generate barcodes for all products',
                ),
              ),
              if (_generating) ...<Widget>[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: 16),
              TextField(
                onChanged: (value) => setState(() => _search = value),
                decoration: const InputDecoration(
                  hintText: 'Search product, category, barcode or aisle...',
                  prefixIcon: Icon(Icons.search, color: kGreen),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final category in categories)
                    CategoryImageChip(
                      category: category,
                      emoji: store.categoryEmojiFor(category),
                      selected: _category == category,
                      onSelected: (_) => _onCategoryChanged(category),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  OutlinedButton(
                    onPressed: () => setState(
                      () => _selected.addAll(_visible.map((p) => p.id)),
                    ),
                    child: Text('Select all (${_visible.length})'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => setState(
                      () => _selected.removeAll(_visible.map((p) => p.id)),
                    ),
                    child: const Text('Clear'),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      _filterActive
                          ? '$_scopeName: ${_visibleChosen.length} of '
                              '${_visible.length} selected - '
                              '$_scopeLabels labels\n'
                              'All categories: ${_chosen.length} selected - '
                              '$_totalLabels labels'
                          : '${_chosen.length} selected - '
                              '$_totalLabels labels',
                      textAlign: TextAlign.end,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _branchId,
                      decoration:
                          const InputDecoration(labelText: 'Label branch'),
                      items: kBranches
                          .map(
                            (branch) => DropdownMenuItem<String>(
                              value: branch.id,
                              child: Text(branch.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) =>
                          setState(() => _branchId = value ?? _branchId),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _size,
                      decoration:
                          const InputDecoration(labelText: 'Label size'),
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem<String>(
                          value: '38x25',
                          child: Text('38 x 25 mm'),
                        ),
                        DropdownMenuItem<String>(
                          value: '50x30',
                          child: Text('50 x 30 mm'),
                        ),
                        DropdownMenuItem<String>(
                          value: 'a4',
                          child: Text('A4 sheet'),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _size = value ?? _size),
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show store location on shelf label'),
                subtitle: const Text(
                  'Prints aisle / rack / shelf for the selected label '
                  'branch when Admin has set it.',
                ),
                value: _showLocation,
                activeThumbColor: kGreen,
                onChanged: (value) => setState(() => _showLocation = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show old price + Save on shelf label'),
                subtitle: const Text(
                  'When old/compare price is set: struck-through old '
                  'price and Save amount under the big price.',
                ),
                value: _showOldPrice,
                activeThumbColor: kGreen,
                onChanged: (value) => setState(() => _showOldPrice = value),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _scopeChosen.isEmpty || _printing
                          ? null
                          : () => _printLabels(),
                      icon: const Icon(Icons.print),
                      label: Text(
                        _printing
                            ? 'Preparing...'
                            : _filterActive
                                ? 'Print $_scopeName selected '
                                    '($_scopeLabels)'
                                : 'Print selected ($_totalLabels)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: store.products.isEmpty || _printing
                          ? null
                          : _printAllLabels,
                      icon: const Icon(Icons.print_outlined),
                      label: Text('Print all (${store.products.length})'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _filterActive
                    ? 'Preview and Print selected show $_scopeName only. '
                        'Selections in other categories are kept '
                        '(${_chosen.length} selected in all categories); '
                        'tap All to preview/print them together.'
                    : 'Print one product with its printer icon, tick multiple '
                        'products for Print selected, or Print all for '
                        'every product.',
                style: const TextStyle(color: kMuted),
              ),
              const SizedBox(height: 14),
              Text(
                _scopeChosen.isEmpty
                    ? 'Label preview - $_scopeName'
                    : 'Label preview - $_scopeName '
                        '(${_previewLabels.length} of '
                        '$_scopeLabels labels)',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _scopeChosen.isEmpty
                    ? 'No $_scopeName products ticked yet. '
                        'Tap Select all (${_visible.length}) or tick '
                        'products below to preview their labels here.'
                    : 'Showing ${_previewLabels.length} of $_scopeLabels '
                        '$_scopeName labels from ${_scopeChosen.length} '
                        '${_scopeChosen.length == 1 ? 'product' : 'products'} '
                        '(quantities included). '
                        '${_size == 'a4' ? 'A4 sheet prints 3 across.' : 'Preview at $_size mm proportions.'}',
                style: const TextStyle(color: kMuted),
              ),
              const SizedBox(height: 10),
              if (_scopeChosen.isEmpty)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.label_outline),
                    title: Text('Select $_scopeName products to preview'),
                  ),
                )
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    for (final product in _previewLabels) _label(product),
                  ],
                ),
              if (_scopeLabels > _previewLabels.length)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '+${_scopeLabels - _previewLabels.length} more '
                    '$_scopeName labels not shown in preview; '
                    'Print selected, Share PDF and Copy label sheet '
                    'include all $_scopeLabels labels.',
                    style: const TextStyle(
                      color: kMuted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              Text(
                'Products - $_scopeName (${_visible.length})',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 8),
              for (final product in _visible) _productRow(product),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed:
                    _scopeChosen.isEmpty || _printing ? null : _printLabels,
                icon: const Icon(Icons.print),
                label: Text(
                  _printing
                      ? 'Preparing print preview...'
                      : _filterActive
                          ? 'Print $_scopeName selected '
                              '($_scopeLabels labels)'
                          : 'Print selected ($_totalLabels labels)',
                ),
              ),
              if (_printing) ...<Widget>[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          _scopeChosen.isEmpty || _printing ? null : _sharePdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Share PDF'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _scopeChosen.isEmpty ? null : _copySheet,
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Copy label sheet'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Shelf label style: big price, black unit-price strip, '
                'name/unit and barcode. Print selected / Print all opens '
                'the browser/system print preview. '
                'Share PDF saves/shares the same labels as a PDF. '
                'Copy label sheet pastes into Excel/Google Sheets or '
                'label printer software.',
                style: TextStyle(color: kMuted),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _productRow(Product product) {
    final qty = _qty[product.id] ?? 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: CheckboxListTile(
        value: _selected.contains(product.id),
        activeColor: kGreen,
        onChanged: (value) => setState(() {
          if (value ?? false) {
            _selected.add(product.id);
          } else {
            _selected.remove(product.id);
          }
        }),
        title: Row(
          children: <Widget>[
            ProductThumb(product: product, size: 38),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                product.name,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        subtitle: Text(
          '${money(product.price)} - ${product.unit} - '
          '${product.hasInternalBarcode ? internalBarcodeLabel(product.internalBarcode) : 'No Kisaan barcode yet'}'
          '${product.barcode != null ? '\nManufacturer: ${product.barcode}' : ''}',
        ),
        secondary: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            IconButton(
              tooltip: 'Print this product barcode',
              visualDensity: VisualDensity.compact,
              onPressed: _printing ? null : () => _printOne(product),
              icon: const Icon(Icons.print, color: kGreen),
            ),
            IconButton(
              tooltip: 'Fewer labels',
              visualDensity: VisualDensity.compact,
              onPressed: qty <= 1
                  ? null
                  : () => setState(() => _qty[product.id] = qty - 1),
              icon: const Icon(Icons.remove_circle_outline),
            ),
            Text('$qty', style: const TextStyle(fontWeight: FontWeight.w900)),
            IconButton(
              tooltip: 'More labels',
              visualDensity: VisualDensity.compact,
              onPressed: qty >= 99
                  ? null
                  : () => setState(() => _qty[product.id] = qty + 1),
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(Product product) {
    // Shelf ticket: price left; full product name, unit and branch
    // top-right; unit-price strip bottom-left; barcode + KF code
    // bottom-right (no label-size text on the ticket).
    final small = _size == '38x25';
    final width = small ? 220.0 : 280.0;
    final height = small ? 145.0 : 168.0;
    final priceWidth = small ? 72.0 : 92.0;
    final detailsWidth = width - priceWidth - 26;
    final unitPrice =
        unitPriceLabel(product.price, product.unit, name: product.name);
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFB9BDC4)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: priceWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topLeft,
                        child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            '\$',
                            style: TextStyle(
                              fontSize: small ? 22 : 26,
                              fontWeight: FontWeight.w900,
                              color: const Color(0xFF344054),
                            ),
                          ),
                        ),
                        Text(
                          shelfPriceDollars(product.price),
                          style: TextStyle(
                            fontSize: small ? 52 : 64,
                            height: 0.95,
                            fontWeight: FontWeight.w900,
                            color: const Color(0xFF344054),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            shelfPriceCents(product.price),
                            style: TextStyle(
                              fontSize: small ? 24 : 30,
                              fontWeight: FontWeight.w900,
                              color: const Color(0xFF344054),
                            ),
                          ),
                        ),
                        ],
                        ),
                      ),
                      if (_showOldPrice && product.hasOldPrice) ...<Widget>[
                        Text(
                          money(product.oldPrice!),
                          style: TextStyle(
                            fontSize: small ? 13 : 15,
                            color: Colors.black54,
                            decoration: TextDecoration.lineThrough,
                            decorationThickness: 2,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          product.saveLabel,
                          style: TextStyle(
                            fontSize: small ? 12 : 14,
                            color: const Color(0xFFB3261E),
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: detailsWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            product.name,
                            style: TextStyle(
                              fontSize: small ? 13 : 16,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF344054),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            product.unit,
                            style: TextStyle(
                              fontSize: small ? 12 : 15,
                              color: const Color(0xFF344054),
                            ),
                          ),
                          Text(
                            '${branchById(_branchId).name} - Kisaan Foods'
                            '${_showLocation && product.hasLocationAt(_branchId) ? '\n${product.locationLabelAt(_branchId)}' : ''}',
                            style: TextStyle(
                              fontSize: small ? 10 : 11,
                              color: Colors.black54,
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
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              if (unitPrice.isNotEmpty)
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    color: const Color(0xFF344054),
                    // Scale the whole strip text down to fit the space
                    // left of the barcode; never truncate "$2.15 per
                    // 100g" and never overlap the barcode.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        unitPrice,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: small ? 12 : 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              SizedBox(
                width: small ? 82 : 104,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Ean13Barcode(
                      code: product.labelBarcode,
                      height: small ? 30 : 38,
                      textSize: 8,
                    ),
                    if (product.hasInternalBarcode)
                      Text(
                        internalBarcodeLabel(product.internalBarcode),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 8,
                          color: Colors.black87,
                        ),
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

  Future<void> _generate() async {
    setState(() => _generating = true);
    final message = await store.ensureInternalBarcodes();
    if (!mounted) return;
    setState(() => _generating = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  List<BarcodeLabelPrintItem> get _printItems => _scopeChosen
      .map(
        (product) => BarcodeLabelPrintItem(
          product: product,
          quantity: _qty[product.id] ?? 1,
        ),
      )
      .toList();

  Future<void> _printOne(Product product) async {
    setState(() {
      _category = product.category;
      _search = '';
      _selected
        ..clear()
        ..add(product.id);
    });
    await _printLabels(
      items: <BarcodeLabelPrintItem>[
        BarcodeLabelPrintItem(product: product, quantity: _qty[product.id] ?? 1),
      ],
    );
  }

  Future<void> _printAllLabels() async {
    setState(() {
      _category = 'All';
      _search = '';
      _selected
        ..clear()
        ..addAll(store.products.map((p) => p.id));
    });
    await _printLabels(
      items: store.products
          .map(
            (product) => BarcodeLabelPrintItem(
              product: product,
              quantity: _qty[product.id] ?? 1,
            ),
          )
          .toList(),
    );
  }

  Future<void> _printLabels({List<BarcodeLabelPrintItem>? items}) async {
    final printItems = items ?? _printItems;
    final labelCount =
        printItems.fold(0, (sum, item) => sum + item.quantity);
    setState(() => _printing = true);
    try {
      final printed = await printBarcodeLabels(
        items: printItems,
        branchName: branchById(_branchId).name,
        branchId: _branchId,
        showLocation: _showLocation,
        showOldPrice: _showOldPrice,
        size: _size,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            printed
                ? 'Print preview sent: $labelCount labels.'
                : 'Print cancelled or no printer available. '
                    'Use Share PDF or Copy label sheet.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Print preview could not open on this device. '
            'Use Share PDF or Copy label sheet.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _sharePdf() async {
    setState(() => _printing = true);
    try {
      final shared = await shareBarcodeLabelsPdf(
        items: _printItems,
        branchName: branchById(_branchId).name,
        branchId: _branchId,
        showLocation: _showLocation,
        showOldPrice: _showOldPrice,
        size: _size,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shared
                ? 'Barcode labels PDF ready: $_scopeLabels labels.'
                : 'PDF share cancelled.',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'PDF could not be shared on this device. '
            'Use Print selected, Print all or Copy label sheet.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _copySheet() async {
    final buffer = StringBuffer(
      'Product\tPrice\tOld price\tSave\tUnit price\tSize\tBranch\tStore location\t'
      'Kisaan barcode\tManufacturer barcode\tQuantity\tLabel size\n',
    );
    for (final product in _scopeChosen) {
      buffer.writeln(
        '${product.name}\t${money(product.price)}\t'
        '${_showOldPrice && product.hasOldPrice ? money(product.oldPrice!) : ''}\t'
        '${_showOldPrice && product.hasOldPrice ? product.saveLabel : ''}\t'
        '${unitPriceLabel(product.price, product.unit, name: product.name)}\t${product.unit}\t'
        '${branchById(_branchId).name}\t'
        '${_showLocation ? product.locationLabelAt(_branchId) : ''}\t'
        '${product.internalBarcode ?? ''}\t${product.barcode ?? ''}\t'
        '${_qty[product.id] ?? 1}\t'
        '${_size == 'a4' ? 'A4 sheet' : '$_size mm'}',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Label sheet copied: $_scopeLabels labels. Paste to print.',
        ),
      ),
    );
  }
}
