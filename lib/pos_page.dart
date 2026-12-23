// Kisaan Foods POS terminal mode (v8, Admin app).
// v8: Windows + Mac desktop terminals - USB scanner keyboard
// wedge focus, F-key shortcuts, camera hidden on Windows.
// Tablet-friendly one-page POS: branch selector, barcode scan/manual/
// search product grid, cart, weighed/manual item, discounts, loyalty
// lookup/redeem/earn, provider payments (Cash, External EFTPOS,
// Zeller, Square, Bank transfer, Other), split payments with a
// provider/status/reference per part, hold/recall, receipt preview,
// daily provider totals/reconciliation and manager void/refund.
//
// EFTPOS/Zeller/Square are MANUAL external-terminal confirmations
// until the merchant account/API is connected server-side. This app
// does not tap/read bank cards and never invents an API approval.
// Sample/offline mode is clearly labelled and sales stay on device.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'desktop_support.dart';
import 'firebase_options.dart';
import 'models.dart';
import 'product_thumb.dart';
import 'store.dart';

class _PaymentDraft {
  _PaymentDraft({this.provider = 'cash', String amount = ''})
      : amountController = TextEditingController(text: amount);

  String provider;
  final TextEditingController amountController;
  final TextEditingController tenderedController = TextEditingController();
  final TextEditingController referenceController = TextEditingController();
  final TextEditingController authController = TextEditingController();

  /// pending | approved | declined | cancelled
  String status = 'pending';
  int attempts = 0;

  void dispose() {
    amountController.dispose();
    tenderedController.dispose();
    referenceController.dispose();
    authController.dispose();
  }
}

class PosPage extends StatefulWidget {
  const PosPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<PosPage> createState() => _PosPageState();
}

class _PosPageState extends State<PosPage> {
  AdminStore get store => widget.store;

  String branchId = kDefaultBranchId;
  String category = 'All';
  String search = '';
  final TextEditingController searchController = TextEditingController();
  final TextEditingController barcodeController = TextEditingController();
  // Desktop POS: USB/Bluetooth scanners type into the focused
  // barcode field (keyboard wedge), so keep it focused and return
  // focus after every scan/sale/dialog.
  final FocusNode barcodeFocus = FocusNode();
  final FocusNode searchFocus = FocusNode();
  PosSale? lastSale;
  final TextEditingController memberController = TextEditingController();
  final List<_PaymentDraft> paymentDrafts = <_PaymentDraft>[_PaymentDraft()];
  List<PosProviderConfig> providerConfigs = defaultPosProviderConfigs();
  final TextEditingController floatController =
      TextEditingController(text: '100');
  final TextEditingController payoutsController =
      TextEditingController(text: '0');
  final TextEditingController countedController = TextEditingController();

  final List<PosSaleItem> cart = <PosSaleItem>[];
  LoyaltyAccount? member;
  int redeemPoints = 0;
  double discountPercent = 0;
  bool splitPayment = false;
  bool showScanner = false;
  bool completing = false;
  String? lastScannedCode;
  DateTime? lastScanAt;
  List<Map<String, dynamic>> heldSales = <Map<String, dynamic>>[];

  static const String _heldKey = 'kisaan_pos_held_sales';
  static const String _providerKey = 'kisaan_pos_provider_settings_v7';

  @override
  void initState() {
    super.initState();
    _loadHeld();
    _loadProviderSettings();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) barcodeFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    searchController.dispose();
    barcodeController.dispose();
    barcodeFocus.dispose();
    searchFocus.dispose();
    memberController.dispose();
    for (final draft in paymentDrafts) {
      draft.dispose();
    }
    floatController.dispose();
    payoutsController.dispose();
    countedController.dispose();
    super.dispose();
  }

  Future<void> _loadHeld() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_heldKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List && mounted) {
        setState(() {
          heldSales = decoded
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
        });
      }
    } catch (_) {
      // Held sales are a convenience; ignore corrupt local data.
    }
  }

  Future<void> _saveHeld() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_heldKey, jsonEncode(heldSales));
    } catch (_) {
      // Ignore local storage failures.
    }
  }

  Future<void> _loadProviderSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_providerKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final saved = <String, PosProviderConfig>{};
      for (final item in decoded.whereType<Map>()) {
        final config =
            PosProviderConfig.fromMap(Map<String, dynamic>.from(item));
        saved[config.provider] = config;
      }
      if (!mounted) return;
      setState(() {
        providerConfigs = defaultPosProviderConfigs()
            .map((config) => saved[config.provider] ?? config)
            .toList();
      });
    } catch (_) {
      // Provider settings are device-local; defaults remain usable.
    }
  }

  Future<void> _saveProviderSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _providerKey,
        jsonEncode(providerConfigs.map((config) => config.toMap()).toList()),
      );
    } catch (_) {
      // Ignore local storage failures.
    }
  }

  PosProviderConfig _configFor(String provider) {
    return providerConfigs.firstWhere(
      (config) => config.provider == provider,
      orElse: () => PosProviderConfig(provider: provider),
    );
  }

  List<PosProviderConfig> get _enabledProviders =>
      providerConfigs.where((config) => config.enabled).toList();

  Future<void> _providerSettingsDialog() async {
    final drafts = providerConfigs
        .map(
          (config) => PosProviderConfig(
            provider: config.provider,
            enabled: config.enabled,
            terminalName: config.terminalName,
            integrationMode: config.integrationMode,
          ),
        )
        .toList();
    final terminalControllers = <String, TextEditingController>{
      for (final config in drafts)
        config.provider: TextEditingController(text: config.terminalName),
    };
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('POS payment providers'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Settings are saved on this POS device. Square and '
                    'Zeller API credentials/OAuth tokens must stay on a '
                    'server - never enter or store them in this app. '
                    'Until merchant API setup is connected, staff take '
                    'payment on the terminal and confirm the result here.',
                    style: TextStyle(color: kMuted),
                  ),
                  const SizedBox(height: 12),
                  for (final config in drafts) ...<Widget>[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(config.label),
                      subtitle: Text(
                        config.needsMerchantSetup
                            ? 'Manual terminal confirmation now; merchant '
                                'API setup required for automatic sending'
                            : 'Manual confirmation / record',
                      ),
                      value: config.enabled,
                      onChanged: (value) =>
                          setDialogState(() => config.enabled = value),
                    ),
                    TextField(
                      controller: terminalControllers[config.provider],
                      decoration: InputDecoration(
                        labelText: '${config.label} terminal / account name',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save providers'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      for (final config in drafts) {
        config.terminalName =
            terminalControllers[config.provider]!.text.trim();
      }
      if (!drafts.any((config) => config.enabled)) {
        _snack('Keep at least one payment provider enabled.');
      } else {
        setState(() {
          providerConfigs = drafts;
          for (final draft in paymentDrafts) {
            if (!_configFor(draft.provider).enabled) {
              draft.provider = _enabledProviders.first.provider;
              draft.status = 'pending';
            }
          }
        });
        await _saveProviderSettings();
        _snack('Payment providers saved on this device.');
      }
    }
    for (final controller in terminalControllers.values) {
      controller.dispose();
    }
  }

  double get subtotal =>
      posRoundMoney(cart.fold(0.0, (sum, item) => sum + item.lineTotal));

  double get discountAmount =>
      posRoundMoney(subtotal * discountPercent / 100);

  double get afterDiscount => posRoundMoney(subtotal - discountAmount);

  int get maxRedeem {
    if (member == null) return 0;
    return store.loyaltySettings.maxRedeemPoints(
      balance: member!.pointsBalance,
      cartTotal: afterDiscount,
    );
  }

  int get effectiveRedeem =>
      redeemPoints > maxRedeem ? maxRedeem : redeemPoints;

  double get loyaltyDiscount => posRoundMoney(
        store.loyaltySettings.discountForPoints(effectiveRedeem),
      );

  double get total => posRoundMoney(afterDiscount - loyaltyDiscount);

  int get earnPreview => member == null
      ? 0
      : store.loyaltySettings.pointsForAmount(total);

  double _parse(String value) => double.tryParse(value.trim()) ?? 0;

  double _draftAmount(_PaymentDraft draft) {
    final entered = _parse(draft.amountController.text);
    if (!splitPayment && entered <= 0) return total;
    return posRoundMoney(entered);
  }

  double get _enteredPayments => posRoundMoney(
        paymentDrafts.fold(0.0, (sum, draft) => sum + _draftAmount(draft)),
      );

  double get _remainingToPay => posRoundMoney(total - _enteredPayments);

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _addProduct(Product product) {
    if (product.soldOutAt(branchId)) {
      _snack('${product.name} is out of stock at '
          '${branchById(branchId).name}. Use Manual item to override.');
      return;
    }
    setState(() {
      final index = cart.indexWhere(
        (item) => item.productId == product.id && !item.isManual,
      );
      if (index >= 0) {
        cart[index].qty += 1;
      } else {
        cart.add(
          PosSaleItem(
            productId: product.id,
            name: product.name,
            unit: product.unit,
            unitPrice: product.price,
            qty: 1,
          ),
        );
      }
    });
  }

  void _handleBarcode(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return;
    final now = DateTime.now();
    if (code == lastScannedCode &&
        lastScanAt != null &&
        now.difference(lastScanAt!).inMilliseconds < 1200) {
      return;
    }
    lastScannedCode = code;
    lastScanAt = now;
    final scannedMember = store.loyaltyByLookup(code);
    if (scannedMember != null) {
      setState(() {
        member = scannedMember;
        redeemPoints = 0;
      });
      barcodeController.clear();
      barcodeFocus.requestFocus();
      _snack(
        'Member ${scannedMember.memberId}: '
        '${scannedMember.pointsBalance} points. '
        'Use Redeem points below.',
      );
      return;
    }
    final product = store.productByBarcode(code);
    if (product == null) {
      _snack('Barcode $code not found. Search or add a manual item.');
      return;
    }
    _addProduct(product);
    barcodeController.clear();
    barcodeFocus.requestFocus();
    _snack('Added ${product.name}');
  }

  Future<void> _manualItemDialog({required bool weighed}) async {
    final nameController = TextEditingController(
      text: weighed ? 'Weighed item' : '',
    );
    final priceController = TextEditingController();
    final qtyController = TextEditingController(text: weighed ? '0.500' : '1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(weighed ? 'Weighed item' : 'Manual item'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Item name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: priceController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: weighed ? 'Price per kg (A\$)' : 'Price (A\$)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: qtyController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: weighed ? 'Weight (kg)' : 'Quantity',
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add to cart'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final price = _parse(priceController.text);
    final qty = _parse(qtyController.text);
    if (nameController.text.trim().isEmpty || price <= 0 || qty <= 0) {
      _snack('Enter name, price and quantity/weight.');
      return;
    }
    setState(() {
      cart.add(
        PosSaleItem(
          name: nameController.text.trim(),
          unit: weighed ? 'kg' : 'each',
          unitPrice: price,
          qty: qty,
          isWeighed: weighed,
          isManual: true,
        ),
      );
    });
  }

  Future<void> _discountDialog() async {
    final controller =
        TextEditingController(text: discountPercent.toStringAsFixed(0));
    final value = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cart discount %'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Discount percent (0-50)',
            helperText: 'Above 10% needs manager PIN/role.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _parse(controller.text)),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (value == null) return;
    final clamped = value < 0 ? 0.0 : (value > 50 ? 50.0 : value);
    if (clamped > 10 && !await _managerCheck('discount above 10%')) return;
    setState(() => discountPercent = clamped);
  }

  Future<bool> _managerCheck(String action) async {
    if (store.isManager) return true;
    final pinController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Manager approval: $action'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              kFirebaseConfigured
                  ? 'Sign in with a manager staff account to approve.'
                  : 'Sample mode manager PIN is ${AdminStore.sampleManagerPin}. '
                      'This is not a real credential.',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: pinController,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Manager PIN'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    if (!store.managerPinOk(pinController.text)) {
      _snack('Manager PIN/role not accepted.');
      return false;
    }
    return true;
  }

  void _lookupMember() {
    final found = store.loyaltyByLookup(memberController.text);
    if (found == null) {
      _snack('Member not found. Scan Wallet barcode or try member ID, phone, email or name.');
      return;
    }
    setState(() {
      member = found;
      redeemPoints = 0;
    });
    _snack('Member ${found.memberId}: ${found.pointsBalance} points');
  }

  Map<String, dynamic> _cartSnapshot(String label) => <String, dynamic>{
        'label': label,
        'branchId': branchId,
        'items': cart.map((item) => item.toMap()).toList(),
        'discountPercent': discountPercent,
        'memberCustomerId': member?.customerId,
        'redeemPoints': effectiveRedeem,
        'heldAt': DateTime.now().toIso8601String(),
      };

  Future<void> _holdSale() async {
    if (cart.isEmpty) {
      _snack('Cart is empty.');
      return;
    }
    final labelController = TextEditingController(
      text: 'Hold ${heldSales.length + 1}',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hold sale'),
        content: TextField(
          controller: labelController,
          decoration: const InputDecoration(labelText: 'Hold label'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hold'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      heldSales = <Map<String, dynamic>>[
        _cartSnapshot(
          labelController.text.trim().isEmpty
              ? 'Held sale'
              : labelController.text.trim(),
        ),
        ...heldSales,
      ];
      _clearCart();
    });
    await _saveHeld();
    _snack('Sale held on this device.');
  }

  void _recallSale(int index) {
    final held = heldSales[index];
    setState(() {
      branchId = branchById(held['branchId']?.toString()).id;
      cart
        ..clear()
        ..addAll(
          (held['items'] as List? ?? <dynamic>[])
              .whereType<Map>()
              .map(
                (item) =>
                    PosSaleItem.fromMap(Map<String, dynamic>.from(item)),
              ),
        );
      discountPercent =
          (held['discountPercent'] as num?)?.toDouble() ?? 0;
      final customerId = held['memberCustomerId']?.toString();
      member = customerId == null ? null : store.loyaltyAccountFor(customerId);
      redeemPoints = (held['redeemPoints'] as num?)?.toInt() ?? 0;
      heldSales = <Map<String, dynamic>>[...heldSales]..removeAt(index);
    });
    _saveHeld();
  }

  void _clearCart() {
    cart.clear();
    member = null;
    redeemPoints = 0;
    discountPercent = 0;
    for (final draft in paymentDrafts) {
      draft.dispose();
    }
    paymentDrafts
      ..clear()
      ..add(
        _PaymentDraft(
          provider: _enabledProviders.isEmpty
              ? 'cash'
              : _enabledProviders.first.provider,
        ),
      );
    splitPayment = false;
    memberController.clear();
  }

  List<PosPayment>? _buildPayments() {
    if (_enabledProviders.isEmpty) {
      _snack('Enable at least one payment provider in POS settings.');
      return null;
    }
    final payments = <PosPayment>[];
    for (var index = 0; index < paymentDrafts.length; index++) {
      final draft = paymentDrafts[index];
      final config = _configFor(draft.provider);
      final amount = _draftAmount(draft);
      if (!config.enabled) {
        _snack('${config.label} is disabled in POS provider settings.');
        return null;
      }
      if (amount <= 0) {
        _snack('Enter payment ${index + 1} amount.');
        return null;
      }
      var status = draft.status;
      double? tendered;
      if (draft.provider == 'cash') {
        tendered = _parse(draft.tenderedController.text);
        if (tendered + 0.001 < amount) {
          _snack('Cash tendered is less than ${money(amount)}.');
          return null;
        }
        status = 'approved';
      } else if (status != 'approved') {
        _snack(
          '${config.label} payment is $status. Take it on the '
          'terminal, then mark Approved, or Retry/Cancel it.',
        );
        return null;
      }
      payments.add(
        PosPayment(
          method: draft.provider,
          amount: amount,
          tendered: tendered,
          reference: draft.referenceController.text.trim().isEmpty
              ? null
              : draft.referenceController.text.trim(),
          authCode: draft.authController.text.trim().isEmpty
              ? null
              : draft.authController.text.trim(),
          status: status,
          terminalName:
              config.terminalName.isEmpty ? null : config.terminalName,
          integrationMode: 'manual_external',
          attempts: draft.attempts == 0 ? 1 : draft.attempts,
        ),
      );
    }
    if (!posPaymentsCover(total, payments)) {
      _snack('Payments must cover total ${money(total)}.');
      return null;
    }
    final paid = payments.fold(0.0, (sum, payment) => sum + payment.amount);
    if (paid > total + 0.01) {
      _snack(
        'Payments ${money(paid)} are more than total ${money(total)}. '
        'Reduce a payment part; cash change uses Tendered.',
      );
      return null;
    }
    return payments;
  }

  String _receiptText(PosSale sale) {
    final branch = sale.branch;
    final date = DateFormat('dd MMM yyyy h:mm a').format(sale.createdAt);
    final lines = <String>[
      kStoreName.toUpperCase(),
      '${branch.name} - ${branch.address}',
      branch.phone,
      'Receipt ${sale.receiptNo}',
      date,
      if (sale.isSample || sale.isOffline) 'SAMPLE / OFFLINE SALE',
      if (sale.status != 'completed') 'STATUS: ${sale.status.toUpperCase()}',
      '--------------------------------',
      for (final item in sale.items)
        '${item.name} (${item.qtyLabel} x ${money(item.unitPrice)}) '
            '${money(item.lineTotal)}',
      '--------------------------------',
      'Subtotal ${money(sale.subtotal)}',
      if (sale.discountAmount > 0)
        'Discount -${money(sale.discountAmount)}',
      if (sale.loyaltyDiscount > 0)
        'Loyalty ${sale.loyaltyPointsRedeemed} pts '
            '-${money(sale.loyaltyDiscount)}',
      'TOTAL ${money(sale.total)}',
      for (final payment in sale.payments)
        '${payment.methodLabel} ${money(payment.amount)}'
            '${payment.tendered == null ? '' : ' tendered ${money(payment.tendered!)}'}'
            '${payment.change > 0 ? ' change ${money(payment.change)}' : ''}'
            '${payment.terminalName == null ? '' : ' at ${payment.terminalName}'}'
            ' ${payment.status}'
            '${payment.maskedReference.isEmpty ? '' : ' ref ${payment.maskedReference}'}'
            '${payment.maskedAuthCode.isEmpty ? '' : ' auth ${payment.maskedAuthCode}'}',
      if (sale.memberId != null)
        'Member ${sale.memberId}: redeemed '
            '${sale.loyaltyPointsRedeemed} pts, earned '
            '${sale.loyaltyPointsEarned} pts',
      'Total includes GST where applicable.',
      'Thank you for shopping at Kisaan Foods.',
    ];
    return lines.join('\n');
  }

  Future<void> _showReceipt(PosSale sale) async {
    final text = _receiptText(sale);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Receipt ${sale.receiptNo}'),
        content: SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) Navigator.pop(context);
              _snack('Receipt copied. Paste to print/share.');
            },
            child: const Text('Copy for printer / share'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _completeSale() async {
    if (completing) return;
    if (cart.isEmpty) {
      _snack('Add at least one item.');
      return;
    }
    final payments = _buildPayments();
    if (payments == null) return;
    setState(() => completing = true);
    try {
      final now = DateTime.now();
      final stamp = DateFormat('yyyyMMddHHmmss').format(now);
      final sale = PosSale(
        id: 'pos-$stamp-${now.microsecondsSinceEpoch % 100000}',
        receiptNo: 'KF-${branchById(branchId).name.substring(0, 3).toUpperCase()}-$stamp',
        branchId: branchId,
        items: cart
            .map(
              (item) => PosSaleItem(
                productId: item.productId,
                name: item.name,
                unit: item.unit,
                unitPrice: item.unitPrice,
                qty: item.qty,
                isWeighed: item.isWeighed,
                isManual: item.isManual,
              ),
            )
            .toList(),
        subtotal: subtotal,
        discountAmount: discountAmount,
        loyaltyDiscount: loyaltyDiscount,
        total: total,
        payments: payments,
        createdAt: now,
        customerId: member?.customerId,
        memberId: member?.memberId,
        memberName: member?.name,
        loyaltyPointsRedeemed: effectiveRedeem,
        cashier: store.user?.uid ?? 'sample-admin',
        isSample: !kFirebaseConfigured,
        isOffline: !kFirebaseConfigured,
      );
      final completed = await store.completePosSale(sale);
      if (!mounted) return;
      lastSale = completed;
      setState(_clearCart);
      barcodeFocus.requestFocus();
      _snack('Sale completed ${completed.receiptNo} ${money(completed.total)}');
      await _showReceipt(completed);
    } catch (error) {
      _snack(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => completing = false);
    }
  }

  Future<void> _voidRefund(PosSale sale, {required bool refund}) async {
    if (!await _managerCheck(refund ? 'refund sale' : 'void sale')) return;
    if (!mounted) return;
    final reasonController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '${refund ? 'Refund' : 'Void'} ${sale.receiptNo} ${money(sale.total)}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Stock restocks and loyalty points restore/reverse once. '
              'Cash is handed back; EFTPOS/Zeller/Square/bank refunds '
              'are processed on that provider first, then recorded here.',
              style: TextStyle(color: kMuted),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(refund ? 'Refund sale' : 'Void sale'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final message = await store.voidPosSale(
      sale,
      refund: refund,
      reason: reasonController.text,
    );
    _snack(message ?? 'Sale ${refund ? 'refunded' : 'voided'}.');
  }

  List<PosSale> get _todaySales {
    final now = DateTime.now();
    return store.posSales
        .where(
          (sale) =>
              sale.branchId == branchId &&
              sale.createdAt.year == now.year &&
              sale.createdAt.month == now.month &&
              sale.createdAt.day == now.day,
        )
        .toList();
  }

  Widget _branchSelector() {
    return SegmentedButton<String>(
      segments: kBranches
          .map(
            (branch) => ButtonSegment<String>(
              value: branch.id,
              label: Text(branch.name),
              icon: const Icon(Icons.storefront_outlined),
            ),
          )
          .toList(),
      selected: <String>{branchId},
      onSelectionChanged: (selection) =>
          setState(() => branchId = selection.first),
    );
  }

  Widget _productPanel() {
    final query = search.trim().toLowerCase();
    final products = store.products.where((product) {
      if (!product.availableAt(branchId)) return false;
      if (category != 'All' && product.category != category) return false;
      if (query.isEmpty) return true;
      return product.name.toLowerCase().contains(query) ||
          (product.barcode ?? '').toLowerCase().contains(query) ||
          (product.internalBarcode ?? '').contains(query) ||
          product.category.toLowerCase().contains(query);
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: searchController,
                focusNode: searchFocus,
                onChanged: (value) => setState(() => search = value),
                decoration: const InputDecoration(
                  labelText: 'Search product',
                  prefixIcon: Icon(Icons.search, color: kGreen),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: cameraScannerSupported
                  ? (showScanner ? 'Stop camera' : 'Scan barcode')
                  : 'Camera scan not available on Windows - '
                      'use USB barcode scanner',
              onPressed: cameraScannerSupported
                  ? () => setState(() => showScanner = !showScanner)
                  : () => barcodeFocus.requestFocus(),
              icon: Icon(
                showScanner ? Icons.videocam_off : Icons.qr_code_scanner,
              ),
            ),
          ],
        ),
        if (showScanner && cameraScannerSupported) ...<Widget>[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 240,
              child: MobileScanner(
                onDetect: (capture) {
                  for (final barcode in capture.barcodes) {
                    final value = barcode.rawValue;
                    if (value != null && value.trim().isNotEmpty) {
                      _handleBarcode(value);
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
              'Camera needs permission. USB/Bluetooth barcode scanners '
              'type into the barcode field below (F2).',
              style: TextStyle(color: kMuted, fontSize: 12.5),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: barcodeController,
                focusNode: barcodeFocus,
                autofocus: true,
                onSubmitted: _handleBarcode,
                decoration: const InputDecoration(
                  labelText: 'Barcode (USB scanner / type, F2)',
                  prefixIcon: Icon(Icons.barcode_reader, color: kGreen),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => _handleBarcode(barcodeController.text),
              child: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <String>['All', ...store.allCategoryNames]
                .map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: CategoryImageChip(
                      category: item,
                      emoji: store.categoryEmojiFor(item),
                      selected: category == item,
                      onSelected: (_) => setState(() => category = item),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _manualItemDialog(weighed: true),
                icon: const Icon(Icons.scale_outlined),
                label: const Text('Weighed item'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _manualItemDialog(weighed: false),
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('Manual item'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (products.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Text('No products found for this branch/search.'),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: products.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisExtent: 86,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (context, index) {
              final product = products[index];
              final soldOut = product.soldOutAt(branchId);
              return Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _addProduct(product),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            ProductThumb(product: product, size: 34),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                product.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  height: 1.12,
                                  fontWeight: FontWeight.w800,
                                  color: kGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                '${money(product.price)} - ${product.unit}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.1,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              soldOut
                                  ? 'Out of stock'
                                  : 'Stock ${product.stockAt(branchId)}',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.1,
                                color: soldOut ? Colors.red : kMuted,
                                fontWeight: FontWeight.w700,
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
            child: Text(
              label,
              style: TextStyle(
                fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
                color: bold ? kGreen : kInk,
                fontSize: bold ? 18 : 14,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: bold ? kGreen : kInk,
              fontSize: bold ? 18 : 14,
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentDraftPanel(int index) {
    final draft = paymentDrafts[index];
    final config = _configFor(draft.provider);
    final amount = _draftAmount(draft);
    final isCash = draft.provider == 'cash';
    final statusLabel = isCash
        ? 'Cash'
        : draft.attempts == 0 && draft.status == 'pending'
            ? 'Not sent to terminal'
            : draft.status;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCream,
        border: Border.all(color: const Color(0xFFE8DCC0)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  splitPayment ? 'Payment ${index + 1}' : 'Payment',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: kGreen,
                  ),
                ),
              ),
              Chip(label: Text(statusLabel)),
              if (splitPayment && paymentDrafts.length > 1)
                IconButton(
                  tooltip: 'Remove payment part',
                  onPressed: () => setState(() {
                    paymentDrafts.removeAt(index).dispose();
                  }),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: config.enabled
                ? draft.provider
                : _enabledProviders.first.provider,
            decoration: const InputDecoration(
              labelText: 'Payment provider',
              prefixIcon: Icon(Icons.payments_outlined, color: kGreen),
            ),
            items: _enabledProviders
                .map(
                  (item) => DropdownMenuItem<String>(
                    value: item.provider,
                    child: Text(
                      item.terminalName.isEmpty
                          ? item.label
                          : '${item.label} - ${item.terminalName}',
                    ),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                draft.provider = value;
                draft.status = 'pending';
                draft.attempts = 0;
                draft.referenceController.clear();
                draft.authController.clear();
              });
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: draft.amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {
                    if (!isCash && draft.status == 'approved') {
                      draft.status = 'pending';
                    }
                  }),
                  decoration: InputDecoration(
                    labelText: splitPayment
                        ? 'Amount (A\$)'
                        : 'Amount (blank = ${money(total)})',
                  ),
                ),
              ),
              if (isCash) ...<Widget>[
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: draft.tenderedController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Cash tendered (A\$)',
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (isCash) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: <double>[amount, 20, 50, 100]
                  .map(
                    (value) => ChoiceChip(
                      label: Text(
                        value == amount ? 'Exact' : money(value),
                      ),
                      selected:
                          _parse(draft.tenderedController.text) == value,
                      onSelected: (_) => setState(
                        () => draft.tenderedController.text =
                            value.toStringAsFixed(2),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            _totalRow(
              'Change due',
              money(
                posChangeDue(
                  owing: amount,
                  tendered: _parse(draft.tenderedController.text),
                ),
              ),
              bold: true,
            ),
          ] else ...<Widget>[
            const SizedBox(height: 8),
            Text(
              draft.provider == 'bank_transfer'
                  ? 'Ask customer to transfer ${money(amount)}, check the '
                      'bank receipt/app, then mark Approved. Do not mark '
                      'approved from a screenshot alone if your policy '
                      'requires cleared funds.'
                  : 'Take ${money(amount)} on ${config.terminalName.isEmpty ? config.label : config.terminalName} '
                      'first. This is a manual terminal confirmation until '
                      'the merchant API is connected server-side; the app '
                      'does not send the charge or invent approval.',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: draft.referenceController,
                    decoration: const InputDecoration(
                      labelText: 'Reference / receipt no.',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: draft.authController,
                    decoration: const InputDecoration(
                      labelText: 'Auth code',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: () => setState(() {
                    draft.attempts += 1;
                    draft.status = 'pending';
                  }),
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                    draft.attempts == 0
                        ? 'Send to terminal (manual)'
                        : 'Retry on terminal',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    if (draft.attempts == 0) draft.attempts = 1;
                    if (draft.amountController.text.trim().isEmpty) {
                      draft.amountController.text =
                          amount.toStringAsFixed(2);
                    }
                    draft.status = 'approved';
                  }),
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Mark approved'),
                ),
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    if (draft.attempts == 0) draft.attempts = 1;
                    draft.status = 'declined';
                  }),
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Declined'),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    draft.status = 'cancelled';
                    draft.referenceController.clear();
                    draft.authController.clear();
                  }),
                  child: const Text('Cancel payment'),
                ),
              ],
            ),
            if (draft.status == 'declined' ||
                draft.status == 'cancelled')
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Use Retry on terminal, choose another provider, or '
                  'remove this split part. Sale cannot complete with a '
                  'declined/cancelled part.',
                  style: TextStyle(color: Colors.red),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _paymentPanel() {
    if (_enabledProviders.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'No payment provider enabled.',
            style: TextStyle(color: Colors.red, fontWeight: FontWeight.w800),
          ),
          TextButton.icon(
            onPressed: _providerSettingsDialog,
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Open POS provider settings'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Payment providers',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                ),
              ),
            ),
            IconButton(
              tooltip: 'POS provider settings',
              onPressed: _providerSettingsDialog,
              icon: const Icon(Icons.settings_outlined, color: kGreen),
            ),
          ],
        ),
        SegmentedButton<bool>(
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(
              value: false,
              label: Text('Single payment'),
              icon: Icon(Icons.payments_outlined),
            ),
            ButtonSegment<bool>(
              value: true,
              label: Text('Split payment'),
              icon: Icon(Icons.call_split_outlined),
            ),
          ],
          selected: <bool>{splitPayment},
          onSelectionChanged: (selection) => setState(() {
            splitPayment = selection.first;
            if (!splitPayment && paymentDrafts.length > 1) {
              for (final draft in paymentDrafts.skip(1)) {
                draft.dispose();
              }
              paymentDrafts.removeRange(1, paymentDrafts.length);
            }
            if (splitPayment && paymentDrafts.length == 1) {
              paymentDrafts.first.amountController.text =
                  (total / 2).toStringAsFixed(2);
              paymentDrafts.add(
                _PaymentDraft(
                  provider: _enabledProviders.any(
                    (config) => config.provider == 'zeller',
                  )
                      ? 'zeller'
                      : _enabledProviders.first.provider,
                  amount: _remainingToPay.toStringAsFixed(2),
                ),
              );
            }
          }),
        ),
        const SizedBox(height: 10),
        for (var index = 0; index < paymentDrafts.length; index++)
          _paymentDraftPanel(index),
        if (splitPayment) ...<Widget>[
          OutlinedButton.icon(
            onPressed: () => setState(
              () => paymentDrafts.add(
                _PaymentDraft(
                  provider: _enabledProviders.first.provider,
                  amount: _remainingToPay > 0
                      ? _remainingToPay.toStringAsFixed(2)
                      : '',
                ),
              ),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Add payment part'),
          ),
          const SizedBox(height: 8),
        ],
        _totalRow('Payments entered', money(_enteredPayments)),
        _totalRow(
          _remainingToPay >= 0 ? 'Remaining to pay' : 'Over by',
          money(_remainingToPay.abs()),
          bold: true,
        ),
      ],
    );
  }

  Widget _cartPanel() {
    final settings = store.loyaltySettings;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.point_of_sale, color: kGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'POS cart - ${branchById(branchId).name}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: kGreen,
                    ),
                  ),
                ),
                if (!kFirebaseConfigured)
                  const Chip(label: Text('SAMPLE / OFFLINE')),
              ],
            ),
            const SizedBox(height: 8),
            if (cart.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'Cart empty. Tap a product, scan barcode, or add '
                  'weighed/manual item.',
                  style: TextStyle(color: kMuted),
                ),
              )
            else
              for (var index = 0; index < cart.length; index++)
                _cartLine(index),
            const Divider(height: 24),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _discountDialog,
                    icon: const Icon(Icons.percent_outlined),
                    label: Text(
                      discountPercent == 0
                          ? 'Discount'
                          : 'Discount ${discountPercent.toStringAsFixed(0)}%',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _holdSale,
                    icon: const Icon(Icons.pause_circle_outline),
                    label: const Text('Hold sale'),
                  ),
                ),
              ],
            ),
            if (heldSales.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              const Text(
                'Held sales (this device)',
                style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
              ),
              for (var index = 0; index < heldSales.length; index++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${heldSales[index]['label']}'),
                  subtitle: Text(
                    '${(heldSales[index]['items'] as List? ?? <dynamic>[]).length} lines - '
                    '${branchById(heldSales[index]['branchId']?.toString()).name}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextButton(
                        onPressed: () => _recallSale(index),
                        child: const Text('Recall'),
                      ),
                      IconButton(
                        tooltip: 'Delete held sale',
                        onPressed: () {
                          setState(() => heldSales.removeAt(index));
                          _saveHeld();
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ),
            ],
            const Divider(height: 24),
            const Text(
              'Loyalty member',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            const SizedBox(height: 8),
            if (member == null)
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: memberController,
                      onSubmitted: (_) => _lookupMember(),
                      decoration: const InputDecoration(
                        labelText: 'Scan member barcode / ID / phone / name',
                        hintText: 'Scan Wallet barcode or KF-M-1001',
                        prefixIcon:
                            Icon(Icons.card_membership_outlined, color: kGreen),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _lookupMember,
                    child: const Text('Find'),
                  ),
                ],
              )
            else ...<Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: kGreen,
                  child: Text(
                    member!.tier(settings).substring(0, 1),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                title: Text('${member!.name} (${member!.memberId})'),
                subtitle: Text(
                  '${member!.tier(settings)} - ${member!.pointsBalance} points'
                  '${member!.isSample ? ' - SAMPLE' : ''}',
                ),
                trailing: IconButton(
                  tooltip: 'Remove member',
                  onPressed: () => setState(() {
                    member = null;
                    redeemPoints = 0;
                  }),
                  icon: const Icon(Icons.close),
                ),
              ),
              Row(
                children: <Widget>[
                  IconButton.filledTonal(
                    onPressed: effectiveRedeem <= 0
                        ? null
                        : () => setState(
                              () => redeemPoints =
                                  effectiveRedeem - settings.redeemPoints,
                            ),
                    icon: const Icon(Icons.remove),
                  ),
                  Expanded(
                    child: Text(
                      effectiveRedeem == 0
                          ? 'Redeem points (max $maxRedeem)'
                          : 'Redeem $effectiveRedeem pts = '
                              '-${money(loyaltyDiscount)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: effectiveRedeem >= maxRedeem
                        ? null
                        : () => setState(
                              () => redeemPoints =
                                  effectiveRedeem + settings.redeemPoints,
                            ),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              Text(
                'Earn preview: $earnPreview points on this sale.',
                style: const TextStyle(color: kMuted, fontSize: 12.5),
              ),
            ],
            const Divider(height: 24),
            _totalRow('Subtotal', money(subtotal)),
            if (discountAmount > 0)
              _totalRow('Discount', '-${money(discountAmount)}'),
            if (loyaltyDiscount > 0)
              _totalRow(
                'Loyalty $effectiveRedeem pts',
                '-${money(loyaltyDiscount)}',
              ),
            _totalRow('TOTAL', money(total), bold: true),
            const SizedBox(height: 12),
            _paymentPanel(),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: completing ? null : _completeSale,
                icon: const Icon(Icons.check_circle_outline),
                label: Text(
                  completing
                      ? 'Completing...'
                      : 'Complete sale ${money(total)}',
                ),
              ),
            ),
            TextButton(
              onPressed: cart.isEmpty
                  ? null
                  : () => setState(_clearCart),
              child: const Text('Clear cart'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cartLine(int index) {
    final item = cart[index];
    final step = item.isWeighed ? 0.1 : 1.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          ProductThumb(
            product: store.productById(item.productId ?? ''),
            size: 36,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.name,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  '${item.qtyLabel} x ${money(item.unitPrice)}'
                  '${item.isManual ? ' - manual' : ''}',
                  style: const TextStyle(color: kMuted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() {
              item.qty = posRoundMoney(item.qty - step);
              if (item.qty <= 0) cart.removeAt(index);
            }),
            icon: const Icon(Icons.remove, size: 18),
          ),
          SizedBox(
            width: 52,
            child: Text(
              item.qtyLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          IconButton.filledTonal(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(
              () => item.qty = posRoundMoney(item.qty + step),
            ),
            icon: const Icon(Icons.add, size: 18),
          ),
          SizedBox(
            width: 76,
            child: Text(
              money(item.lineTotal),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Remove line',
            onPressed: () => setState(() => cart.removeAt(index)),
            icon: const Icon(Icons.delete_outline, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _dailyPanel() {
    final sales = _todaySales;
    final completed = sales.where((sale) => sale.isCompleted).toList();
    final refunded = sales.where((sale) => sale.status == 'refunded').toList();
    final voided = sales.where((sale) => sale.status == 'voided').toList();
    final gross =
        completed.fold(0.0, (sum, sale) => sum + sale.total);
    final cashIn = completed.fold(0.0, (sum, sale) => sum + sale.cashPaid);
    final providerIn = posProviderTotals(completed);
    final providerRefunded = posProviderTotals(refunded);
    final cashRefunded =
        refunded.fold(0.0, (sum, sale) => sum + sale.cashPaid);
    final expectedCash = posRoundMoney(
      _parse(floatController.text) +
          cashIn -
          cashRefunded -
          _parse(payoutsController.text),
    );
    final counted = _parse(countedController.text);
    final variance = posRoundMoney(counted - expectedCash);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Today POS - ${branchById(branchId).name}',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: kGreen,
              ),
            ),
            const SizedBox(height: 8),
            _totalRow('Completed sales', '${completed.length}'),
            _totalRow('POS total', money(gross), bold: true),
            const Text(
              'By payment provider (approved)',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            if (providerIn.isEmpty)
              _totalRow('No approved payments yet', money(0))
            else
              for (final provider in kPosPaymentProviders.keys)
                if ((providerIn[provider] ?? 0) > 0 ||
                    (providerRefunded[provider] ?? 0) > 0)
                  _totalRow(
                    '${posProviderLabel(provider)} in'
                    '${(providerRefunded[provider] ?? 0) > 0 ? ' / refunded ${money(providerRefunded[provider]!)}' : ''}',
                    money(providerIn[provider] ?? 0),
                  ),
            _totalRow(
              'Expected non-cash settlement',
              money(
                providerIn.entries
                    .where((entry) => entry.key != 'cash')
                    .fold(0.0, (sum, entry) => sum + entry.value),
              ),
              bold: true,
            ),
            _totalRow(
              'Refunds (${refunded.length}) / voids (${voided.length})',
              money(
                refunded.fold(0.0, (sum, sale) => sum + sale.total),
              ),
            ),
            const Divider(height: 24),
            const Text(
              'Cash reconciliation',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: floatController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Opening float',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: payoutsController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Cash payouts',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: countedController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Counted cash',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _totalRow('Expected cash in drawer', money(expectedCash)),
            _totalRow(
              'Variance (counted - expected)',
              countedController.text.trim().isEmpty
                  ? '-'
                  : money(variance),
              bold: true,
            ),
            const Divider(height: 24),
            const Text(
              'Recent POS sales today',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            if (sales.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'No POS sales today at this branch yet.',
                  style: TextStyle(color: kMuted),
                ),
              )
            else
              for (final sale in sales.take(12))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    sale.isCompleted
                        ? Icons.receipt_long_outlined
                        : Icons.cancel_outlined,
                    color: sale.isCompleted ? kGreen : Colors.red,
                  ),
                  title: Text(
                    '${sale.receiptNo} - ${money(sale.total)} - '
                    '${sale.paymentLabel}',
                  ),
                  subtitle: Text(
                    '${DateFormat('h:mm a').format(sale.createdAt)} - '
                    '${sale.status}'
                    '${sale.memberId == null ? '' : ' - ${sale.memberId}'}'
                    '${sale.isSample ? ' - SAMPLE' : ''}'
                    '${sale.payments.isEmpty ? '' : ' - ${sale.payments.map((payment) => '${payment.methodLabel} ${payment.status}${payment.maskedReference.isEmpty ? '' : ' ref ${payment.maskedReference}'}').join(', ')}'}'
                    '${sale.voidReason == null ? '' : ' - ${sale.voidReason}'}',
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Receipt preview / copy',
                        onPressed: () => _showReceipt(sale),
                        icon: const Icon(Icons.print_outlined),
                      ),
                      if (sale.isCompleted) ...<Widget>[
                        TextButton(
                          onPressed: () => _voidRefund(sale, refund: false),
                          child: const Text('Void'),
                        ),
                        TextButton(
                          onPressed: () => _voidRefund(sale, refund: true),
                          child: const Text('Refund'),
                        ),
                      ],
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Desktop keyboard shortcuts (also work on web/tablet keyboards).
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            barcodeFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f3): () =>
            searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f4): _holdSale,
        const SingleActivator(LogicalKeyboardKey.f8): () =>
            _manualItemDialog(weighed: true),
        const SingleActivator(LogicalKeyboardKey.f9): () =>
            _manualItemDialog(weighed: false),
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _completeSale,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true):
            _completeSale,
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () {
          final sale = lastSale;
          if (sale != null) _showReceipt(sale);
        },
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () {
          final sale = lastSale;
          if (sale != null) _showReceipt(sale);
        },
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final left = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    const Text(
                      'POS Terminal',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: kGreen,
                      ),
                    ),
                    _branchSelector(),
                    Chip(
                      avatar: const Icon(Icons.computer_outlined, size: 18),
                      label: Text(platformLabel),
                    ),
                    Chip(
                      avatar: Icon(
                        kFirebaseConfigured
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_off_outlined,
                        size: 18,
                      ),
                      label: Text(
                        kFirebaseConfigured
                            ? 'Firebase online mode'
                            : 'Sample / offline mode',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Cash, External EFTPOS, Zeller, Square, bank transfer '
                  'and other methods. Terminal payments are manual '
                  'confirmations until merchant API setup is connected '
                  'server-side.',
                  style: TextStyle(color: kMuted),
                ),
                const SizedBox(height: 4),
                const Text(
                  kPosShortcutsHelp,
                  style: TextStyle(color: kMuted, fontSize: 12.5),
                ),
                const SizedBox(height: 14),
                _productPanel(),
              ],
            );
            final right = Column(
              children: <Widget>[
                _cartPanel(),
                const SizedBox(height: 14),
                _dailyPanel(),
              ],
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(flex: 3, child: left),
                        const SizedBox(width: 16),
                        Expanded(flex: 2, child: right),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        left,
                        const SizedBox(height: 16),
                        right,
                      ],
                    ),
            );
          },
        );
      },
        ),
      ),
    );
  }
}
