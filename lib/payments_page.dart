// Admin Payments page: Stripe, Zeller, EFTPOS, Square, cash and
// bank transfer settings/status, transactions from pickup orders
// and POS sales, refunds, and daily totals by provider/branch.
// Terminal payments are manual external confirmation until merchant
// API integration is connected on a server. No credentials here.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'app_theme.dart';
import 'firebase_options.dart';
import 'models.dart';
import 'payment_config.dart';
import 'store.dart';

class _Tx {
  _Tx({
    required this.title,
    required this.provider,
    required this.branchId,
    required this.amount,
    required this.status,
    required this.createdAt,
    this.order,
    this.sale,
  });

  final String title;
  final String provider;
  final String branchId;
  final double amount;
  final String status;
  final DateTime createdAt;
  final ShopOrder? order;
  final PosSale? sale;
}

class AdminPaymentsPage extends StatefulWidget {
  const AdminPaymentsPage({
    super.key,
    required this.store,
    this.initialBranchFilter = 'all',
    this.initialDetail = 'all',
  });

  final AdminStore store;
  final String initialBranchFilter;
  final String initialDetail;

  @override
  State<AdminPaymentsPage> createState() => _AdminPaymentsPageState();
}

class _AdminPaymentsPageState extends State<AdminPaymentsPage> {
  late String branchFilter;
  String providerFilter = 'all';
  late String detailFilter;

  @override
  void initState() {
    super.initState();
    branchFilter = widget.initialBranchFilter;
    detailFilter = widget.initialDetail;
  }

  AdminStore get store => widget.store;

  bool _today(DateTime value) {
    final now = DateTime.now();
    return value.year == now.year &&
        value.month == now.month &&
        value.day == now.day;
  }

  List<_Tx> get _transactions {
    final txs = <_Tx>[];
    for (final order in store.orders) {
      txs.add(_Tx(
        title: 'Pickup ${order.pickupCode} - ${order.customerName}',
        provider: order.paymentProvider == 'stripe' ? 'stripe' : 'counter',
        branchId: order.branchId,
        amount: order.total,
        status: order.paymentStatusLabel,
        createdAt: order.createdAt,
        order: order,
      ));
    }
    for (final sale in store.posSales) {
      for (final payment in sale.payments) {
        txs.add(_Tx(
          title: 'POS ${sale.receiptNo} - ${payment.methodLabel}',
          provider: payment.provider,
          branchId: sale.branchId,
          amount: payment.amount,
          status: sale.status == 'completed'
              ? payment.status
              : sale.status,
          createdAt: sale.createdAt,
          sale: sale,
        ));
      }
    }
    txs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return txs.where((tx) {
      if (branchFilter != 'all' && tx.branchId != branchFilter) {
        return false;
      }
      if (providerFilter != 'all' && tx.provider != providerFilter) {
        return false;
      }
      if (detailFilter == 'salesToday') {
        if (!_today(tx.createdAt)) return false;
        if (tx.order != null && tx.order!.status == 'cancelled') {
          return false;
        }
        if (tx.sale != null && !tx.sale!.isCompleted) return false;
      }
      if (detailFilter == 'posToday') {
        if (!_today(tx.createdAt) || tx.sale == null) return false;
        if (!tx.sale!.isCompleted) return false;
      }
      return true;
    }).toList();
  }

  String _providerLabel(String provider) => provider == 'counter'
      ? 'Pay at counter'
      : posProviderLabel(provider);

  String _statusFor(PosProviderConfig config) {
    if (!config.enabled) return 'Disabled';
    switch (config.provider) {
      case 'stripe':
        return stripeStatusLabel;
      case 'zeller':
      case 'square':
        return 'Manual terminal confirmation - automatic send needs '
            'merchant API/server setup';
      case 'external_eftpos':
        return 'Manual terminal confirmation';
      case 'cash':
        return 'Cash drawer / reconciliation in POS';
      case 'bank_transfer':
        return 'Staff confirm after checking bank receipt';
      default:
        return 'Manual record';
    }
  }

  Future<void> _refundOrder(ShopOrder order) async {
    final amountController = TextEditingController(
      text: (order.total - order.refundAmount).toStringAsFixed(2),
    );
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Refund pickup ${order.pickupCode}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              order.paymentProvider == 'stripe'
                  ? 'Stripe test refund runs through the Kisaan '
                      'payment server. The secret key stays in Vercel.'
                  : 'Record money returned at counter / terminal.',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Refund amount'),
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
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Record refund'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final message = await store.refundOrder(
      order,
      amount: double.tryParse(amountController.text.trim()) ?? 0,
      reason: reasonController.text,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message ?? 'Refund recorded.')),
    );
    setState(() {});
  }

  Future<void> _refundSale(PosSale sale) async {
    final reasonController = TextEditingController();
    final pinController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Refund POS ${sale.receiptNo}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'Restocks items and reverses loyalty once. Card refund '
              'itself is processed on the EFTPOS/Zeller/Square '
              'terminal; this records it here.',
              style: TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            if (!kFirebaseConfigured) ...<Widget>[
              const SizedBox(height: 10),
              TextField(
                controller: pinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Sample manager PIN',
                  helperText: 'Sample mode PIN is shown in POS help.',
                ),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Refund sale'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!kFirebaseConfigured &&
        pinController.text.trim() != AdminStore.sampleManagerPin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Manager PIN is not correct.')),
      );
      return;
    }
    if (kFirebaseConfigured && !store.isManager) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Manager role required for POS refund.')),
      );
      return;
    }
    final message = await store.voidPosSale(
      sale,
      refund: true,
      reason: reasonController.text,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message ?? 'POS refund recorded.')),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final txs = _transactions;
    final todayTxs = txs.where((tx) => _today(tx.createdAt)).toList();
    final byProvider = <String, double>{};
    final byBranch = <String, double>{};
    for (final tx in todayTxs) {
      if (tx.status == 'refunded' || tx.status == 'voided') continue;
      byProvider[tx.provider] = (byProvider[tx.provider] ?? 0) + tx.amount;
      byBranch[tx.branchId] = (byBranch[tx.branchId] ?? 0) + tx.amount;
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Text(
          detailFilter == 'salesToday'
              ? 'Sales today detail'
              : detailFilter == 'posToday'
                  ? 'POS sales today detail'
                  : 'Payments',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: kGreen,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          detailFilter == 'salesToday'
              ? 'Pickup orders and completed POS sales for today, '
                  'filtered by the branch selected on Dashboard.'
              : detailFilter == 'posToday'
                  ? 'Completed counter POS sales for today, filtered '
                      'by the branch selected on Dashboard.'
                  : kFirebaseConfigured
                      ? 'Signed in as ${store.staffRole ?? 'staff'} '
                          '(${store.authProviderLabel}).'
                      : 'Sample manager mode - sample transactions only.',
          style: const TextStyle(color: kMuted),
        ),
        const SizedBox(height: 10),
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
                onSelected: (_) => setState(() => branchFilter = option.$1),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChoiceChip(
              label: const Text('All transactions'),
              selected: detailFilter == 'all',
              onSelected: (_) => setState(() => detailFilter = 'all'),
            ),
            ChoiceChip(
              label: const Text('Sales today'),
              selected: detailFilter == 'salesToday',
              onSelected: (_) =>
                  setState(() => detailFilter = 'salesToday'),
            ),
            ChoiceChip(
              label: const Text('POS today'),
              selected: detailFilter == 'posToday',
              onSelected: (_) => setState(() => detailFilter = 'posToday'),
            ),
          ],
        ),
        if (detailFilter != 'all') ...<Widget>[
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              dense: true,
              leading: Icon(
                detailFilter == 'posToday'
                    ? Icons.point_of_sale
                    : Icons.payments,
                color: kGold,
              ),
              title: Text(
                detailFilter == 'posToday'
                    ? 'Completed POS sales today'
                    : 'Pickup + POS sales today',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: Text(
                '${branchFilter == 'all' ? 'All branches' : branchById(branchFilter).name} - '
                '${txs.length} transaction rows',
              ),
              trailing: Text(
                money(
                  detailFilter == 'posToday'
                      ? store.posSales
                          .where(
                            (sale) =>
                                sale.isCompleted &&
                                (branchFilter == 'all' ||
                                    sale.branchId == branchFilter) &&
                                _today(sale.createdAt),
                          )
                          .fold(0.0, (sum, sale) => sum + sale.total)
                      : store.todaySalesFor(branchFilter),
                ),
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                  fontSize: 17,
                ),
              ),
            ),
          ),
        ],
        const SectionTitle(title: 'Today by provider'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: <Widget>[
                if (byProvider.isEmpty)
                  const ListTile(
                    dense: true,
                    title: Text('No payments today for this filter'),
                  )
                else
                  for (final entry in byProvider.entries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.payments_outlined,
                          color: kGold),
                      title: Text(_providerLabel(entry.key)),
                      trailing: Text(
                        money(entry.value),
                        style: const TextStyle(
                            fontWeight: FontWeight.w900, color: kGreen),
                      ),
                    ),
                const Divider(),
                for (final branch in kBranches)
                  if (branchFilter == 'all' || branchFilter == branch.id)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading:
                          const Icon(Icons.storefront_outlined, color: kGold),
                      title: Text('${branch.name} today'),
                      trailing: Text(
                        money(byBranch[branch.id] ?? 0),
                        style: const TextStyle(
                            fontWeight: FontWeight.w900, color: kGreen),
                      ),
                    ),
              ],
            ),
          ),
        ),
        SectionTitle(
          title: detailFilter == 'salesToday'
              ? 'Today pickup orders + POS transactions'
              : detailFilter == 'posToday'
                  ? 'Today POS transactions'
                  : 'Transactions',
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChoiceChip(
              label: const Text('All providers'),
              selected: providerFilter == 'all',
              onSelected: (_) => setState(() => providerFilter = 'all'),
            ),
            for (final provider in <String>[
              'stripe',
              'counter',
              ...kPosPaymentProviders.keys.where((p) => p != 'stripe'),
            ])
              ChoiceChip(
                label: Text(_providerLabel(provider)),
                selected: providerFilter == provider,
                onSelected: (_) => setState(() => providerFilter = provider),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (txs.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.receipt_long_outlined, color: kGold),
              title: Text(
                detailFilter == 'all'
                    ? 'No transactions for this filter'
                    : 'No sales today for this branch/provider filter',
              ),
            ),
          )
        else
          for (final tx in txs.take(60))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.receipt_long_outlined,
                      color: kGold),
                  title: Text(
                    tx.title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${branchById(tx.branchId).name} - '
                    '${_providerLabel(tx.provider)} - ${tx.status} - '
                    '${DateFormat('d MMM h:mm a').format(tx.createdAt)}'
                    '${tx.order != null && tx.order!.refundAmount > 0 ? ' - refunded ${money(tx.order!.refundAmount)}' : ''}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        money(tx.amount),
                        style: const TextStyle(
                            fontWeight: FontWeight.w900, color: kGreen),
                      ),
                      if (tx.order != null &&
                          tx.order!.refundAmount < tx.order!.total)
                        IconButton(
                          tooltip: 'Refund order',
                          icon: const Icon(Icons.undo),
                          onPressed: () => _refundOrder(tx.order!),
                        ),
                      if (tx.sale != null && tx.sale!.isCompleted)
                        IconButton(
                          tooltip: 'Refund POS sale',
                          icon: const Icon(Icons.undo),
                          onPressed: () => _refundSale(tx.sale!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        const SectionTitle(title: 'Payment providers and status'),
        for (final config in store.paymentProviders)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: SwitchListTile(
                dense: true,
                value: config.enabled,
                activeThumbColor: kGreen,
                onChanged: (value) {
                  config.enabled = value;
                  store.savePaymentProviderSettings();
                  setState(() {});
                },
                title: Text(
                  config.label,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                subtitle: Text(
                  '${config.terminalName} - ${_statusFor(config)}',
                ),
              ),
            ),
          ),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: Text(
              'Stripe secret key, Zeller/Square credentials and OAuth '
              'tokens must stay on a server only - never in this app '
              'or chat. Automatic terminal sending and live Stripe '
              'refunds switch on after merchant/server setup.',
              style: TextStyle(color: kMuted),
            ),
          ),
        ),
      ],
    );
  }
}
