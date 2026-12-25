// Admin Operations (v27): expiry batches, suppliers + purchase orders,
// low-stock reorder CSV, price history, staff roles + audit log,
// GST/sales CSV export and back-in-stock requests. Branch aware,
// compact premium skeleton (cream, dark green, gold, white cards).
// No live payments are touched here.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'models.dart';
import 'operations_models.dart';
import 'product_thumb.dart';
import 'store.dart';

class OperationsPage extends StatefulWidget {
  const OperationsPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<OperationsPage> createState() => _OperationsPageState();
}

class _OperationsPageState extends State<OperationsPage> {
  String branchFilter = 'all';
  String section = 'expiry';

  /// -1 = today, 7 / 30 = last N days, 0 = all time.
  int gstPeriod = 30;

  AdminStore get store => widget.store;

  static const List<(String, String, IconData)> _sections =
      <(String, String, IconData)>[
    ('expiry', 'Expiry', Icons.event_busy_outlined),
    ('suppliers', 'Suppliers & PO', Icons.local_shipping_outlined),
    ('reorder', 'Reorder', Icons.playlist_add_check_outlined),
    ('prices', 'Price history', Icons.price_change_outlined),
    ('staff', 'Staff & audit', Icons.badge_outlined),
    ('gst', 'GST export', Icons.receipt_long_outlined),
    ('backinstock', 'Back in stock', Icons.notifications_active_outlined),
  ];

  String get _defaultBranchId =>
      branchFilter == 'all' ? kDefaultBranchId : branchFilter;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyText(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack('$label copied. Paste it into Excel / Sheets / email.');
  }

  void _showCsv(String title, String csv) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              csv,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              _copyText(title, csv);
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy CSV'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final expiryAlerts = store.expiryAlertCountFor(branchFilter);
        final pendingPos = store
            .purchaseOrdersFor(branchFilter)
            .where((order) => order.isOpen)
            .length;
        final pendingBis = store
            .backInStockFor(branchFilter)
            .where((request) => request.isPending)
            .length;
        final lowRows = store.lowStockFor(branchFilter);
        return Scaffold(
          appBar: AppBar(title: const Text('Operations')),
          body: ListView(
            padding: const EdgeInsets.all(12),
            children: <Widget>[
              if (store.operationsError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SampleBanner(text: store.operationsError!),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final option in const <(String, String)>[
                    ('all', 'All branches'),
                    ('cobblebank', 'Cobblebank'),
                    ('delahey', 'Delahey'),
                  ])
                    ChoiceChip(
                      label: Text(option.$2),
                      selected: branchFilter == option.$1,
                      onSelected: (_) =>
                          setState(() => branchFilter = option.$1),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  _summaryChip(Icons.event_busy, '$expiryAlerts expiry alerts',
                      expiryAlerts > 0),
                  _summaryChip(Icons.local_shipping, '$pendingPos open PO',
                      pendingPos > 0),
                  _summaryChip(Icons.warning_amber,
                      '${lowRows.length} low/out rows', lowRows.isNotEmpty),
                  _summaryChip(Icons.notifications_active,
                      '$pendingBis back-in-stock', pendingBis > 0),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final item in _sections)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          avatar: Icon(item.$3, size: 16),
                          label: Text(item.$2),
                          selected: section == item.$1,
                          onSelected: (_) =>
                              setState(() => section = item.$1),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              switch (section) {
                'suppliers' => _suppliersSection(),
                'reorder' => _reorderSection(lowRows),
                'prices' => _priceHistorySection(),
                'staff' => _staffAuditSection(),
                'gst' => _gstSection(),
                'backinstock' => _backInStockSection(),
                _ => _expirySection(),
              },
            ],
          ),
        );
      },
    );
  }

  Widget _summaryChip(IconData icon, String label, bool alert) {
    return Chip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(icon,
          size: 16, color: alert ? const Color(0xFFB3261E) : kGreen),
      label: Text(label,
          style: TextStyle(
              fontWeight: FontWeight.w700,
              color: alert ? const Color(0xFFB3261E) : kGreen)),
      backgroundColor: alert ? const Color(0xFFFDECEA) : Colors.white,
    );
  }

  Widget _emptyCard(IconData icon, String title, String message) {
    return Card(
      child: ListTile(
        dense: true,
        leading: Icon(icon, color: kGold),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(message),
      ),
    );
  }

  Widget _sectionHeader(String title, String subtitle,
      {Widget? action}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: kGreen)),
                Text(subtitle,
                    style: const TextStyle(color: kMuted, fontSize: 12.5)),
              ],
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  // ---- Expiry / batches ----

  Widget _expirySection() {
    final batches = store.batchesFor(branchFilter);
    final alerts = batches.where((batch) => batch.needsAlert).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Expiry & batches',
          alerts == 0
              ? 'No batches expired or expiring within 14 days.'
              : '$alerts batch(es) expired or expiring within 14 days. '
                  'Batch qty is tracking only - it does not change stock.',
          action: FilledButton.icon(
            onPressed: _addBatchDialog,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add batch'),
          ),
        ),
        if (batches.isEmpty)
          _emptyCard(Icons.event_busy_outlined, 'No batches yet',
              'Add a batch when stock arrives so expiry alerts work.')
        else
          for (final batch in batches)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: ProductThumb(
                    product: store.productById(batch.productId),
                    name: batch.productName,
                    size: 38,
                  ),
                  title: Text(batch.productName,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${branchById(batch.branchId).name} - batch '
                    '${batch.batchCode} - qty ${batch.qty}\n'
                    'Expiry ${opsDateLabel(batch.expiryDate)}',
                  ),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Chip(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: batch.isExpired
                            ? const Color(0xFFFDECEA)
                            : batch.expiringSoon
                                ? const Color(0xFFFFF3D6)
                                : Colors.white,
                        label: Text(batch.expiryLabel,
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: batch.isExpired
                                    ? const Color(0xFFB3261E)
                                    : batch.expiringSoon
                                        ? const Color(0xFF8A6D00)
                                        : kGreen)),
                      ),
                      IconButton(
                        tooltip: 'Delete batch',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        onPressed: () async {
                          await store.deleteStockBatch(batch);
                          _snack('Batch deleted.');
                        },
                        icon: const Icon(Icons.delete_outline, size: 19),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }

  Future<void> _addBatchDialog() async {
    Product? product;
    var branchId = _defaultBranchId;
    var expiry = DateTime.now().add(const Duration(days: 30));
    final batchCode = TextEditingController();
    final qty = TextEditingController(text: '1');
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add expiry batch'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _productPicker(
                    label: 'Product (type to search)',
                    onSelected: (value) =>
                        setDialogState(() => product = value),
                  ),
                  const SizedBox(height: 10),
                  _branchDropdown(
                    value: branchId,
                    onChanged: (value) =>
                        setDialogState(() => branchId = value),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: batchCode,
                    decoration: const InputDecoration(
                        labelText: 'Batch code (optional)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qty,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Quantity in batch'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: expiry,
                        firstDate:
                            DateTime.now().subtract(const Duration(days: 365)),
                        lastDate:
                            DateTime.now().add(const Duration(days: 365 * 3)),
                      );
                      if (picked != null) {
                        setDialogState(() => expiry = picked);
                      }
                    },
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text('Expiry: ${opsDateLabel(expiry)}'),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tracking only - stock is not changed by a batch.',
                    style: TextStyle(color: kMuted, fontSize: 12),
                  ),
                  if (error != null) _errorText(error!),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final parsedQty = int.tryParse(qty.text.trim()) ?? 0;
                if (product == null) {
                  setDialogState(() => error = 'Choose a product.');
                } else if (parsedQty <= 0) {
                  setDialogState(
                      () => error = 'Enter a quantity above zero.');
                } else {
                  Navigator.of(dialogContext).pop(true);
                }
              },
              child: const Text('Add batch'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || product == null) return;
    final result = await store.addStockBatch(StockBatch(
      id: 'batch-${DateTime.now().microsecondsSinceEpoch}',
      productId: product!.id,
      productName: product!.name,
      branchId: branchId,
      batchCode: batchCode.text.trim(),
      expiryDate: expiry,
      qty: int.tryParse(qty.text.trim()) ?? 0,
    ));
    _snack(result ?? 'Batch added. Audit log updated.');
  }

  // ---- Suppliers & purchase orders ----

  Widget _suppliersSection() {
    final orders = store.purchaseOrdersFor(branchFilter);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Suppliers',
          'Supplier list is shared by both branches.',
          action: FilledButton.icon(
            onPressed: () => _supplierDialog(null),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add supplier'),
          ),
        ),
        if (store.suppliers.isEmpty)
          _emptyCard(Icons.local_shipping_outlined, 'No suppliers yet',
              'Add a supplier, then create a purchase order.')
        else
          for (final supplier in store.suppliers)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: const CircleAvatar(
                    radius: 18,
                    backgroundColor: Color(0xFFF3E8C8),
                    child: Icon(Icons.local_shipping, color: kGold, size: 19),
                  ),
                  title: Text(supplier.name,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(<String>[
                    if (supplier.phone.isNotEmpty) supplier.phone,
                    if (supplier.email.isNotEmpty) supplier.email,
                    supplier.active ? 'Active' : 'Inactive',
                  ].join(' - ')),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Switch(
                        value: supplier.active,
                        activeThumbColor: kGreen,
                        onChanged: (value) {
                          supplier.active = value;
                          store.saveSupplier(supplier, isNew: false);
                        },
                      ),
                      IconButton(
                        tooltip: 'Edit supplier',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        onPressed: () => _supplierDialog(supplier),
                        icon: const Icon(Icons.edit_outlined, size: 19),
                      ),
                      IconButton(
                        tooltip: 'Delete supplier',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        onPressed: () async {
                          await store.deleteSupplier(supplier);
                          _snack('Supplier deleted.');
                        },
                        icon: const Icon(Icons.delete_outline, size: 19),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        const SizedBox(height: 8),
        _sectionHeader(
          'Purchase orders',
          'Receiving a PO adds its quantities to that branch stock once.',
          action: FilledButton.icon(
            onPressed: _createPoDialog,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('New PO'),
          ),
        ),
        if (orders.isEmpty)
          _emptyCard(Icons.assignment_outlined, 'No purchase orders',
              'Create a PO for the next supplier delivery.')
        else
          for (final order in orders)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${order.supplier} - '
                              '${branchById(order.branchId).name}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: order.isReceived
                                ? const Color(0xFFE6F2E8)
                                : order.isOpen
                                    ? const Color(0xFFFFF3D6)
                                    : const Color(0xFFFDECEA),
                            label: Text(order.status,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      Text(
                        '${opsDateLabel(order.createdAt)} - '
                        '${order.totalQty} units - ${money(order.total)}'
                        '${order.receivedAt != null ? ' - received ${opsDateLabel(order.receivedAt)}' : ''}',
                        style: const TextStyle(color: kMuted, fontSize: 12.5),
                      ),
                      for (final item in order.items)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: <Widget>[
                              ProductThumb(
                                product: store.productById(item.productId),
                                name: item.name,
                                size: 30,
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(item.name)),
                              Text('${item.qty} x ${money(item.cost)} = '
                                  '${money(item.lineTotal)}'),
                            ],
                          ),
                        ),
                      if (order.isOpen)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: <Widget>[
                              FilledButton.icon(
                                onPressed: () => _receivePo(order),
                                icon: const Icon(Icons.inventory, size: 16),
                                label: const Text('Receive stock'),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () async {
                                  final result =
                                      await store.cancelPurchaseOrder(order);
                                  _snack(result ?? 'PO cancelled.');
                                },
                                child: const Text('Cancel PO'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }

  Future<void> _supplierDialog(Supplier? existing) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final phone = TextEditingController(text: existing?.phone ?? '');
    final email = TextEditingController(text: existing?.email ?? '');
    var active = existing?.active ?? true;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add supplier' : 'Edit supplier'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: name,
                  decoration:
                      const InputDecoration(labelText: 'Supplier name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active'),
                  value: active,
                  activeThumbColor: kGreen,
                  onChanged: (value) =>
                      setDialogState(() => active = value),
                ),
                if (error != null) _errorText(error!),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) {
                  setDialogState(() => error = 'Enter a supplier name.');
                } else {
                  Navigator.of(dialogContext).pop(true);
                }
              },
              child: Text(existing == null ? 'Add supplier' : 'Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final result = await store.saveSupplier(
      Supplier(
        id: existing?.id ??
            'supplier-${DateTime.now().microsecondsSinceEpoch}',
        name: name.text,
        phone: phone.text,
        email: email.text,
        active: active,
      ),
      isNew: existing == null,
    );
    _snack(result ?? 'Supplier saved.');
  }

  Future<void> _createPoDialog() async {
    final seenSupplierNames = <String>{};
    final activeSuppliers = store.suppliers
        .where((supplier) =>
            supplier.active && seenSupplierNames.add(supplier.name))
        .toList();
    var supplierChoice =
        activeSuppliers.isEmpty ? '__other' : activeSuppliers.first.name;
    final otherSupplier = TextEditingController();
    var branchId = _defaultBranchId;
    final lines = <PurchaseOrderItem>[];
    Product? product;
    final qty = TextEditingController(text: '1');
    final cost = TextEditingController();
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final total =
              lines.fold(0.0, (sum, item) => sum + item.lineTotal);
          return AlertDialog(
            title: const Text('New purchase order'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    DropdownButtonFormField<String>(
                      initialValue: supplierChoice,
                      decoration:
                          const InputDecoration(labelText: 'Supplier'),
                      items: <DropdownMenuItem<String>>[
                        for (final supplier in activeSuppliers)
                          DropdownMenuItem<String>(
                            value: supplier.name,
                            child: Text(supplier.name),
                          ),
                        const DropdownMenuItem<String>(
                          value: '__other',
                          child: Text('Other (type name)'),
                        ),
                      ],
                      onChanged: (value) => setDialogState(
                          () => supplierChoice = value ?? '__other'),
                    ),
                    if (supplierChoice == '__other') ...<Widget>[
                      const SizedBox(height: 10),
                      TextField(
                        controller: otherSupplier,
                        decoration: const InputDecoration(
                            labelText: 'Supplier name'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _branchDropdown(
                      value: branchId,
                      onChanged: (value) =>
                          setDialogState(() => branchId = value),
                    ),
                    const Divider(height: 24),
                    _productPicker(
                      label: 'Add product (type to search)',
                      onSelected: (value) => setDialogState(() {
                        product = value;
                        if (value.costPrice != null) {
                          cost.text = value.costPrice!.toStringAsFixed(2);
                        }
                      }),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: qty,
                            keyboardType: TextInputType.number,
                            decoration:
                                const InputDecoration(labelText: 'Qty'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: cost,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'Cost each (A\$)'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton(
                          onPressed: () {
                            final parsedQty =
                                int.tryParse(qty.text.trim()) ?? 0;
                            final parsedCost =
                                double.tryParse(cost.text.trim()) ?? -1;
                            if (product == null) {
                              setDialogState(
                                  () => error = 'Choose a product first.');
                              return;
                            }
                            if (parsedQty <= 0 || parsedCost < 0) {
                              setDialogState(() => error =
                                  'Enter qty above zero and cost 0 or more.');
                              return;
                            }
                            setDialogState(() {
                              error = null;
                              final index = lines.indexWhere(
                                  (item) => item.productId == product!.id);
                              if (index >= 0) {
                                lines[index].qty += parsedQty;
                                lines[index].cost = parsedCost;
                              } else {
                                lines.add(PurchaseOrderItem(
                                  productId: product!.id,
                                  name: product!.name,
                                  qty: parsedQty,
                                  cost: parsedCost,
                                ));
                              }
                            });
                          },
                          child: const Text('Add line'),
                        ),
                      ],
                    ),
                    if (lines.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      for (var i = 0; i < lines.length; i++)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: ProductThumb(
                            product: store.productById(lines[i].productId),
                            name: lines[i].name,
                            size: 32,
                          ),
                          title: Text(lines[i].name),
                          subtitle: Text('${lines[i].qty} x '
                              '${money(lines[i].cost)} = '
                              '${money(lines[i].lineTotal)}'),
                          trailing: IconButton(
                            tooltip: 'Remove line',
                            onPressed: () =>
                                setDialogState(() => lines.removeAt(i)),
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ),
                      Text('PO total: ${money(total)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w900, color: kGreen)),
                    ],
                    if (error != null) _errorText(error!),
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final supplierName = supplierChoice == '__other'
                      ? otherSupplier.text.trim()
                      : supplierChoice;
                  if (supplierName.isEmpty) {
                    setDialogState(() => error = 'Enter a supplier name.');
                  } else if (lines.isEmpty) {
                    setDialogState(
                        () => error = 'Add at least one line first.');
                  } else {
                    Navigator.of(dialogContext).pop(true);
                  }
                },
                child: const Text('Create PO'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) return;
    final result = await store.createPurchaseOrder(PurchaseOrder(
      id: 'po-${DateTime.now().microsecondsSinceEpoch}',
      supplier: supplierChoice == '__other'
          ? otherSupplier.text.trim()
          : supplierChoice,
      branchId: branchId,
      items: lines,
    ));
    _snack(result ?? 'Purchase order created.');
  }

  Future<void> _receivePo(PurchaseOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Receive this PO?'),
        content: Text(
          '${order.totalQty} units from ${order.supplier} will be added to '
          '${branchById(order.branchId).name} stock once. '
          'This cannot be received again.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Receive stock'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    _snack(await store.receivePurchaseOrder(order));
  }

  // ---- Reorder ----

  Widget _reorderSection(List<({Product product, String branchId})> rows) {
    final csv = reorderCsv(rows);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Low-stock reorder list',
          'Stock 5 or less per branch. Suggested qty tops stock up to 20.',
          action: Wrap(
            spacing: 6,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: rows.isEmpty
                    ? null
                    : () => _showCsv('Reorder CSV', csv),
                icon: const Icon(Icons.table_view_outlined, size: 16),
                label: const Text('View CSV'),
              ),
              FilledButton.icon(
                onPressed: rows.isEmpty
                    ? null
                    : () => _copyText('Reorder CSV', csv),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy CSV'),
              ),
            ],
          ),
        ),
        if (rows.isEmpty)
          _emptyCard(Icons.check_circle_outline, 'Nothing to reorder',
              'No low or out-of-stock rows for this branch filter.')
        else
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: ProductThumb(product: row.product, size: 38),
                  title: Text(row.product.name,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${branchById(row.branchId).name} - '
                    '${row.product.category} - ${row.product.unit}'
                    '${row.product.costPrice != null ? ' - cost ${money(row.product.costPrice!)}' : ''}',
                  ),
                  trailing: Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      'Stock ${row.product.stockAt(row.branchId)} - '
                      'order ${suggestedReorderQty(row.product.stockAt(row.branchId))}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  // ---- Price history ----

  Widget _priceHistorySection() {
    final entries = store.priceHistoryFor(branchFilter);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Price change history',
          'Recorded automatically when a product price is edited. '
              'Product price is shared by both branches.',
        ),
        if (entries.isEmpty)
          _emptyCard(Icons.price_change_outlined, 'No price changes yet',
              'Edit a product price in Products and it will appear here.')
        else
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: ProductThumb(
                    product: store.productById(entry.productId),
                    name: entry.productName,
                    size: 38,
                  ),
                  title: Text(entry.productName,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${entry.branchLabel} - by ${entry.changedBy}\n'
                    '${opsDateTimeLabel(entry.createdAt)}',
                  ),
                  isThreeLine: true,
                  trailing: Text(
                    '${money(entry.oldPrice)} -> ${money(entry.newPrice)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: entry.newPrice > entry.oldPrice
                          ? const Color(0xFFB3261E)
                          : kGreen,
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  // ---- Staff & audit ----

  Widget _staffAuditSection() {
    final audit = store.auditLogFor(branchFilter);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Staff roles',
          'Read-only view of staff access (manager / staff). '
              'Roles are set in Firestore staff documents.',
        ),
        if (store.staffMembers.isEmpty)
          Card(
            child: ListTile(
              dense: true,
              leading: const CircleAvatar(
                radius: 18,
                backgroundColor: Color(0xFFF3E8C8),
                child: Icon(Icons.person, color: kGold, size: 19),
              ),
              title: Text(store.accountName,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(
                '${store.accountEmail} - role ${store.staffRole ?? 'staff'}'
                ' - ${store.accountBranchAccess}\n'
                'Full staff list loads when staff documents are readable.',
              ),
              isThreeLine: true,
            ),
          )
        else
          for (final member in store.staffMembers)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: const Color(0xFFF3E8C8),
                    child: Text(
                      (member.name.isNotEmpty
                              ? member.name
                              : member.email.isNotEmpty
                                  ? member.email
                                  : '?')[0]
                          .toUpperCase(),
                      style: const TextStyle(
                          color: kGreen, fontWeight: FontWeight.w900),
                    ),
                  ),
                  title: Text(
                      member.name.isEmpty ? member.email : member.name,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                      '${member.email} - ${member.branchLabel}'
                      '${member.active ? '' : ' - inactive'}'),
                  trailing: Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      member.role == 'manager'
                          ? Icons.verified_user
                          : Icons.badge_outlined,
                      size: 15,
                      color: kGreen,
                    ),
                    label: Text(member.role,
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            ),
        const SizedBox(height: 8),
        _sectionHeader(
          'Audit log',
          'PO receive/create, price changes, batch adds and '
              'back-in-stock notifications are recorded here.',
        ),
        if (audit.isEmpty)
          _emptyCard(Icons.fact_check_outlined, 'No audit entries yet',
              'Key operations will appear here with who did them.')
        else
          for (final entry in audit.take(100))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: const Icon(Icons.fact_check_outlined, color: kGold),
                  title: Text(entry.actionLabel,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${entry.details}\n'
                    '${entry.actor} - ${entry.branchLabel} - '
                    '${opsDateTimeLabel(entry.createdAt)}',
                  ),
                  isThreeLine: true,
                ),
              ),
            ),
      ],
    );
  }

  // ---- GST / sales export ----

  Widget _gstSection() {
    final now = DateTime.now();
    final from = switch (gstPeriod) {
      -1 => DateTime(now.year, now.month, now.day),
      7 => now.subtract(const Duration(days: 7)),
      30 => now.subtract(const Duration(days: 30)),
      _ => null,
    };
    final export = buildSalesExport(
      orders: store.orders,
      posSales: store.posSales,
      branchFilter: branchFilter,
      from: from,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'GST / sales export',
          'Pickup orders (cancelled excluded) + completed POS sales. '
              'GST shown is an ESTIMATE (total / 11) - many groceries are '
              'GST-free, so check the product mix before BAS.',
          action: Wrap(
            spacing: 6,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => _showCsv('Sales / GST CSV', export.csv),
                icon: const Icon(Icons.table_view_outlined, size: 16),
                label: const Text('View CSV'),
              ),
              FilledButton.icon(
                onPressed: () => _copyText('Sales / GST CSV', export.csv),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy CSV'),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final option in const <(int, String)>[
              (-1, 'Today'),
              (7, 'Last 7 days'),
              (30, 'Last 30 days'),
              (0, 'All time'),
            ])
              ChoiceChip(
                label: Text(option.$2),
                selected: gstPeriod == option.$1,
                onSelected: (_) => setState(() => gstPeriod = option.$1),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                _totalRow('Pickup orders (${export.orderCount})',
                    money(export.orderTotal)),
                _totalRow(
                    'POS sales (${export.posCount})', money(export.posTotal)),
                const Divider(height: 18),
                _totalRow('Combined total (incl GST)',
                    money(export.combinedTotal),
                    bold: true),
                _totalRow('GST estimate (1/11)', money(export.gst),
                    bold: true),
                _totalRow('Ex-GST estimate',
                    money(export.combinedTotal - export.gst)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _totalRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
                    color: bold ? kGreen : kInk)),
          ),
          Text(value,
              style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: bold ? kGreen : kInk)),
        ],
      ),
    );
  }

  // ---- Back in stock ----

  Widget _backInStockSection() {
    final requests = store.backInStockFor(branchFilter);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _sectionHeader(
          'Back-in-stock requests',
          'When stock rises from 0, waiting customers automatically '
              'get an in-app Back in stock notification. Push/email '
              'are setup pending and are not sent yet.',
        ),
        if (requests.isEmpty)
          _emptyCard(Icons.notifications_off_outlined, 'No requests',
              'Customer back-in-stock requests will appear here.')
        else
          for (final request in requests)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: ProductThumb(
                    product: store.productById(request.productId),
                    name: request.productName,
                    size: 38,
                  ),
                  title: Text(request.productName,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    '${branchById(request.branchId).name} - ${request.email}\n'
                    '${opsDateTimeLabel(request.createdAt)} - ${request.status}'
                    '${store.productById(request.productId) != null ? ' - stock now ${store.productById(request.productId)!.stockAt(request.branchId)}' : ''}'
                    '${request.notifiedAt != null ? '\nNotified ${opsDateTimeLabel(request.notifiedAt!)}' : ''}',
                  ),
                  isThreeLine: true,
                  trailing: request.isPending
                      ? FilledButton(
                          onPressed: () async {
                            final error =
                                await store.markBackInStockNotified(request);
                            _snack(error ??
                                'In-app notification sent to '
                                    '${request.email}.');
                          },
                          child: const Text('Send notification'),
                        )
                      : Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(
                              request.isCompleted
                                  ? Icons.shopping_bag
                                  : Icons.check_circle,
                              size: 15,
                              color: kGreen),
                          label: Text(
                              request.isCompleted
                                  ? 'Ordered'
                                  : 'Notified',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800)),
                        ),
                ),
              ),
            ),
      ],
    );
  }

  // ---- Shared dialog pieces ----

  Widget _errorText(String error) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(error,
          style: const TextStyle(
              color: Color(0xFFB3261E), fontWeight: FontWeight.w800)),
    );
  }

  Widget _branchDropdown({
    required String value,
    required ValueChanged<String> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: const InputDecoration(labelText: 'Branch'),
      items: <DropdownMenuItem<String>>[
        for (final branch in kBranches)
          DropdownMenuItem<String>(value: branch.id, child: Text(branch.name)),
      ],
      onChanged: (next) {
        if (next != null) onChanged(next);
      },
    );
  }

  Widget _productPicker({
    required String label,
    required ValueChanged<Product> onSelected,
  }) {
    return Autocomplete<Product>(
      displayStringForOption: (product) => product.name,
      optionsBuilder: (textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        final matches = store.products
            .where((product) =>
                query.isEmpty ||
                product.name.toLowerCase().contains(query) ||
                product.category.toLowerCase().contains(query))
            .take(30)
            .toList();
        return matches;
      },
      onSelected: onSelected,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: const Icon(Icons.search, color: kGreen),
          ),
        );
      },
      optionsViewBuilder: (context, onOptionSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, maxWidth: 320),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final product = options.elementAt(index);
                  return ListTile(
                    dense: true,
                    leading: ProductThumb(product: product, size: 32),
                    title: Text(product.name),
                    subtitle: Text(
                        '${product.category} - ${product.unit} - '
                        '${money(product.price)}'),
                    onTap: () => onOptionSelected(product),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
