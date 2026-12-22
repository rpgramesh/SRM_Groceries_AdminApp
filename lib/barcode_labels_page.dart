// Admin barcode labels: generate Kisaan internal barcodes for all
// products, select all/category, set quantities and label size,
// preview shelf labels and copy the label sheet for printing.
// Manufacturer pack barcode stays separate and is shown small.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'barcode_widget.dart';
import 'models.dart';
import 'store.dart';

class BarcodeLabelsPage extends StatefulWidget {
  const BarcodeLabelsPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<BarcodeLabelsPage> createState() => _BarcodeLabelsPageState();
}

class _BarcodeLabelsPageState extends State<BarcodeLabelsPage> {
  final Set<String> _selected = <String>{};
  final Map<String, int> _qty = <String, int>{};
  String _category = 'All';
  String _branchId = kDefaultBranchId;
  String _size = '50x30';
  bool _generating = false;
  bool _seededSelection = false;

  AdminStore get store => widget.store;

  List<Product> get _visible => _category == 'All'
      ? store.products
      : store.products
          .where((product) => product.category == _category)
          .toList();

  List<Product> get _chosen =>
      store.products.where((p) => _selected.contains(p.id)).toList();

  int get _totalLabels =>
      _chosen.fold(0, (sum, p) => sum + (_qty[p.id] ?? 1));

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        if (!_seededSelection && store.products.isNotEmpty) {
          _seededSelection = true;
          _selected.addAll(store.products.map((p) => p.id));
        }
        final missing =
            store.products.where((p) => !p.hasInternalBarcode).length;
        final categories = <String>[
          'All',
          ...kCategories.where(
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
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final category in categories)
                    ChoiceChip(
                      label: Text(category),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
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
                  Text(
                    '${_chosen.length} selected - $_totalLabels labels',
                    style: const TextStyle(fontWeight: FontWeight.w800),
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
              const SizedBox(height: 14),
              for (final product in _visible) _productRow(product),
              const SizedBox(height: 18),
              const Text(
                'Label preview',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _size == 'a4'
                    ? 'A4 sheet: labels laid out 3 across for a normal '
                        'printer. Copy the sheet below to print.'
                    : 'Preview at $_size mm proportions. Copy the sheet '
                        'below for your label printer.',
                style: const TextStyle(color: kMuted),
              ),
              const SizedBox(height: 10),
              if (_chosen.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.label_outline),
                    title: Text('Select products to preview labels'),
                  ),
                )
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    for (final product in _chosen.take(60))
                      for (var i = 0; i < (_qty[product.id] ?? 1); i++)
                        _label(product),
                  ],
                ),
              if (_chosen.length > 60)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Preview shows first 60 products; copy includes all '
                    '${_chosen.length}.',
                    style: const TextStyle(color: kMuted),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _chosen.isEmpty ? null : _copySheet,
                icon: const Icon(Icons.print_outlined),
                label: Text('Copy label sheet ($_totalLabels labels)'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Paste into Excel/Google Sheets or your label printer '
                'software: product, price, size, branch, Kisaan '
                'barcode, manufacturer barcode, quantity, label size.',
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
        title: Text(
          product.name,
          style: const TextStyle(fontWeight: FontWeight.w800),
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
    final width = _size == '38x25' ? 152.0 : 200.0;
    final height = _size == '38x25' ? 100.0 : 120.0;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD8CDB4)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.05,
                    fontWeight: FontWeight.w900,
                    color: Colors.black,
                  ),
                ),
              ),
              Text(
                money(product.price),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: Colors.black,
                ),
              ),
            ],
          ),
          Text(
            '${product.unit} - ${branchById(_branchId).name} - Kisaan Foods',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9, color: Colors.black87),
          ),
          const Spacer(),
          Ean13Barcode(
            code: product.labelBarcode,
            height: _size == '38x25' ? 30 : 38,
            textSize: 9,
          ),
          if (product.hasInternalBarcode)
            Text(
              internalBarcodeLabel(product.internalBarcode),
              style: const TextStyle(fontSize: 8.5, color: Colors.black87),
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

  Future<void> _copySheet() async {
    final buffer = StringBuffer(
      'Product\tPrice\tSize\tBranch\tKisaan barcode\t'
      'Manufacturer barcode\tQuantity\tLabel size\n',
    );
    for (final product in _chosen) {
      buffer.writeln(
        '${product.name}\t${money(product.price)}\t${product.unit}\t'
        '${branchById(_branchId).name}\t'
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
          'Label sheet copied: $_totalLabels labels. Paste to print.',
        ),
      ),
    );
  }
}
