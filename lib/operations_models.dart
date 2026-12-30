// Admin operations data contract (v27). Firestore collections:
//   suppliers            {name, phone, email, active}
//   purchase_orders      {supplier, branchId, status,
//                         items[{productId, name, qty, cost}], total,
//                         createdAt, receivedAt}
//   stock_batches        {productId, productName, branchId, batchCode,
//                         expiryDate, qty, createdAt}
//   price_history        {productId, productName, oldPrice, newPrice,
//                         branchId, changedBy, createdAt}
//   audit_log            {action, details, actor, branchId, createdAt}
//   back_in_stock_requests {productId, productName, branchId, customerId,
//                         email, status, createdAt}
// Dates are ISO strings (expiryDate is date-only yyyy-MM-dd). Readers also
// accept Firestore Timestamps (via toDate()) so a Customer-side writer using
// server timestamps still parses here.

import 'models.dart';

DateTime? opsParseDate(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is String) return DateTime.tryParse(raw.trim());
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
  }
  try {
    final value = (raw as dynamic).toDate();
    if (value is DateTime) return value;
  } catch (_) {
    // Not a Timestamp-like value.
  }
  return null;
}

String opsDateOnly(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String opsDateLabel(DateTime? date) {
  if (date == null) return '-';
  const months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

String opsDateTimeLabel(DateTime? date) {
  if (date == null) return '-';
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  final suffix = date.hour < 12 ? 'am' : 'pm';
  return '${opsDateLabel(date)}, $hour:$minute $suffix';
}

/// Whole days from today (local) until [date]; negative when past.
int opsDaysUntil(DateTime date, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final a = DateTime(today.year, today.month, today.day);
  final b = DateTime(date.year, date.month, date.day);
  return b.difference(a).inDays;
}

class Supplier {
  Supplier({
    required this.id,
    required this.name,
    this.phone = '',
    this.email = '',
    this.active = true,
  });

  final String id;
  String name;
  String phone;
  String email;
  bool active;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'email': email,
        'active': active,
      };

  factory Supplier.fromMap(String id, Map<String, dynamic> map) => Supplier(
        id: id,
        name: (map['name'] ?? 'Supplier').toString(),
        phone: (map['phone'] ?? '').toString(),
        email: (map['email'] ?? '').toString(),
        active: map['active'] != false,
      );
}

class PurchaseOrderItem {
  PurchaseOrderItem({
    required this.productId,
    required this.name,
    required this.qty,
    required this.cost,
  });

  final String productId;
  final String name;
  int qty;

  /// Supplier cost per unit (ex-GST as entered by Admin).
  double cost;

  double get lineTotal => qty * cost;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'name': name,
        'qty': qty,
        'cost': cost,
      };

  factory PurchaseOrderItem.fromMap(Map<String, dynamic> map) =>
      PurchaseOrderItem(
        productId: (map['productId'] ?? '').toString(),
        name: (map['name'] ?? 'Item').toString(),
        qty: (map['qty'] as num?)?.toInt() ??
            int.tryParse('${map['qty'] ?? ''}') ??
            0,
        cost: (map['cost'] as num?)?.toDouble() ??
            double.tryParse('${map['cost'] ?? ''}') ??
            0,
      );
}

class PurchaseOrder {
  PurchaseOrder({
    required this.id,
    required this.supplier,
    required this.branchId,
    required this.items,
    this.status = 'ordered',
    DateTime? createdAt,
    this.receivedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;

  /// Supplier name (contract stores the name, not a supplier id).
  String supplier;
  String branchId;

  /// ordered | received | cancelled
  String status;
  List<PurchaseOrderItem> items;
  final DateTime createdAt;
  DateTime? receivedAt;

  bool get isReceived => status == 'received';
  bool get isOpen => status == 'ordered';
  int get totalQty => items.fold(0, (sum, item) => sum + item.qty);
  double get total => items.fold(0.0, (sum, item) => sum + item.lineTotal);

  Map<String, dynamic> toMap() => <String, dynamic>{
        'supplier': supplier,
        'branchId': branchId,
        'status': status,
        'items': items.map((item) => item.toMap()).toList(),
        'total': total,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'receivedAt': receivedAt?.toUtc().toIso8601String(),
      };

  factory PurchaseOrder.fromMap(String id, Map<String, dynamic> map) {
    final items = <PurchaseOrderItem>[];
    final rawItems = map['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          items.add(
              PurchaseOrderItem.fromMap(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return PurchaseOrder(
      id: id,
      supplier: (map['supplier'] ?? '').toString(),
      branchId: branchById(map['branchId']?.toString()).id,
      status: (map['status'] ?? 'ordered').toString(),
      items: items,
      createdAt: opsParseDate(map['createdAt']),
      receivedAt: opsParseDate(map['receivedAt']),
    );
  }
}

class StockBatch {
  StockBatch({
    required this.id,
    required this.productId,
    required this.productName,
    required this.branchId,
    required this.batchCode,
    required this.expiryDate,
    required this.qty,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String productId;
  final String productName;
  final String branchId;
  String batchCode;
  DateTime expiryDate;
  int qty;
  final DateTime createdAt;

  int daysUntilExpiry({DateTime? now}) =>
      opsDaysUntil(expiryDate, now: now);
  bool get isExpired => daysUntilExpiry() < 0;

  /// Expiring within 14 days (today included), not yet expired.
  bool get expiringSoon {
    final days = daysUntilExpiry();
    return days >= 0 && days <= 14;
  }

  bool get needsAlert => isExpired || expiringSoon;

  String get expiryLabel {
    final days = daysUntilExpiry();
    if (days < 0) return 'Expired ${-days}d ago';
    if (days == 0) return 'Expires today';
    if (days == 1) return 'Expires tomorrow';
    return 'Expires in ${days}d';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'productName': productName,
        'branchId': branchId,
        'batchCode': batchCode,
        'expiryDate': opsDateOnly(expiryDate),
        'qty': qty,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory StockBatch.fromMap(String id, Map<String, dynamic> map) =>
      StockBatch(
        id: id,
        productId: (map['productId'] ?? '').toString(),
        productName: (map['productName'] ?? 'Product').toString(),
        branchId: branchById(map['branchId']?.toString()).id,
        batchCode: (map['batchCode'] ?? '').toString(),
        expiryDate: opsParseDate(map['expiryDate']) ?? DateTime.now(),
        qty: (map['qty'] as num?)?.toInt() ??
            int.tryParse('${map['qty'] ?? ''}') ??
            0,
        createdAt: opsParseDate(map['createdAt']),
      );
}

class PriceHistoryEntry {
  PriceHistoryEntry({
    required this.id,
    required this.productId,
    required this.productName,
    required this.oldPrice,
    required this.newPrice,
    required this.branchId,
    required this.changedBy,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String productId;
  final String productName;
  final double oldPrice;
  final double newPrice;

  /// 'all' when the (shared) product price changed for both branches.
  final String branchId;
  final String changedBy;
  final DateTime createdAt;

  String get branchLabel =>
      branchId == 'all' ? 'Both branches' : branchById(branchId).name;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'productName': productName,
        'oldPrice': oldPrice,
        'newPrice': newPrice,
        'branchId': branchId,
        'changedBy': changedBy,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory PriceHistoryEntry.fromMap(String id, Map<String, dynamic> map) =>
      PriceHistoryEntry(
        id: id,
        productId: (map['productId'] ?? '').toString(),
        productName: (map['productName'] ?? 'Product').toString(),
        oldPrice: (map['oldPrice'] as num?)?.toDouble() ?? 0,
        newPrice: (map['newPrice'] as num?)?.toDouble() ?? 0,
        branchId: (map['branchId'] ?? 'all').toString(),
        changedBy: (map['changedBy'] ?? '').toString(),
        createdAt: opsParseDate(map['createdAt']),
      );
}

class AuditEntry {
  AuditEntry({
    required this.id,
    required this.action,
    required this.details,
    required this.actor,
    required this.branchId,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;

  /// e.g. purchase_order_received, price_change, stock_batch_added.
  final String action;
  final String details;
  final String actor;

  /// Branch id, or 'all' for both-branch actions.
  final String branchId;
  final DateTime createdAt;

  String get branchLabel =>
      branchId == 'all' ? 'Both branches' : branchById(branchId).name;

  String get actionLabel => action
      .split('_')
      .map((word) =>
          word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}')
      .join(' ');

  Map<String, dynamic> toMap() => <String, dynamic>{
        'action': action,
        'details': details,
        'actor': actor,
        'branchId': branchId,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory AuditEntry.fromMap(String id, Map<String, dynamic> map) =>
      AuditEntry(
        id: id,
        action: (map['action'] ?? '').toString(),
        details: (map['details'] ?? '').toString(),
        actor: (map['actor'] ?? '').toString(),
        branchId: (map['branchId'] ?? 'all').toString(),
        createdAt: opsParseDate(map['createdAt']),
      );
}

class BackInStockRequest {
  BackInStockRequest({
    required this.id,
    required this.productId,
    required this.productName,
    required this.branchId,
    required this.customerId,
    required this.email,
    this.status = 'waiting',
    DateTime? createdAt,
    this.notifiedAt,
    this.notificationId = '',
    this.completedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String productId;
  final String productName;
  final String branchId;
  final String customerId;
  final String email;

  /// waiting (legacy: pending) | notified | completed
  String status;
  final DateTime createdAt;
  DateTime? notifiedAt;
  String notificationId;
  DateTime? completedAt;

  bool get isPending => status == 'waiting' || status == 'pending';
  bool get isNotified => status == 'notified';
  bool get isCompleted => status == 'completed';

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'productName': productName,
        'branchId': branchId,
        'customerId': customerId,
        'email': email,
        'status': status,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'notifiedAt': notifiedAt?.toUtc().toIso8601String(),
        'notificationId': notificationId,
        'completedAt': completedAt?.toUtc().toIso8601String(),
      };

  factory BackInStockRequest.fromMap(String id, Map<String, dynamic> map) =>
      BackInStockRequest(
        id: id,
        productId: (map['productId'] ?? '').toString(),
        productName: (map['productName'] ?? 'Product').toString(),
        branchId: branchById(map['branchId']?.toString()).id,
        customerId: (map['customerId'] ?? '').toString(),
        email: (map['email'] ?? '').toString(),
        status: (map['status'] ?? 'waiting').toString(),
        createdAt: opsParseDate(map['createdAt']),
        notifiedAt: map['notifiedAt'] == null
            ? null
            : opsParseDate(map['notifiedAt']),
        notificationId: (map['notificationId'] ?? '').toString(),
        completedAt: map['completedAt'] == null
            ? null
            : opsParseDate(map['completedAt']),
      );
}

/// Read-only view of a staff/{uid} document for the Staff & audit section.
class StaffMemberView {
  StaffMemberView({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.branchIds,
    required this.active,
    this.pinSet = false,
    this.pinLength,
  });

  final String id;
  final String name;
  final String email;

  /// manager | staff
  final String role;
  final List<String> branchIds;
  final bool active;

  /// Whether a PIN exists. The salted hash itself lives only in
  /// staff_pin_credentials, readable by manager/super_admin.
  final bool pinSet;

  /// Exact PIN length (4-6) when known, so the keypad can verify
  /// automatically on the last digit with no Continue tap. Only the
  /// length is stored, never the PIN. Null for PINs set before this
  /// field existed; it is backfilled after the next successful
  /// PIN sign-in/unlock, or when the PIN is reset.
  final int? pinLength;

  String get roleLabel => switch (role) {
        'super_admin' => 'Super Admin',
        'manager' => 'Manager',
        _ => 'Staff',
      };

  String get branchLabel =>
      branchIds.isEmpty ? 'Both branches' : branchNamesLabel(branchIds);

  factory StaffMemberView.fromMap(String id, Map<String, dynamic> map) {
    final rawBranches = map['branchIds'];
    return StaffMemberView(
      id: id,
      name: (map['name'] ?? '').toString(),
      email: (map['email'] ?? '').toString(),
      role: (map['role'] ?? 'staff').toString(),
      branchIds: rawBranches is List
          ? rawBranches
              .map((value) => value.toString())
              .where(kAllBranchIds.contains)
              .toList()
          : <String>[],
      active: map['active'] != false &&
          map['active']?.toString().toLowerCase() != 'false',
      pinSet: map['pinSet'] == true,
      pinLength: (map['pinLength'] as num?)?.toInt() != null &&
              (map['pinLength'] as num).toInt() >= 4 &&
              (map['pinLength'] as num).toInt() <= 6
          ? (map['pinLength'] as num).toInt()
          : null,
    );
  }
}

// ---- CSV export helpers (copy/paste text; no file or payment involved) ----

String opsCsvCell(Object? value) {
  final text = '${value ?? ''}';
  if (text.contains(',') || text.contains('"') || text.contains('\n')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

String opsCsvRow(List<Object?> cells) => cells.map(opsCsvCell).join(',');

/// Suggested reorder quantity: top branch stock back up to [target].
int suggestedReorderQty(int stock, {int target = 20}) =>
    stock >= target ? 0 : target - stock;

String reorderCsv(
  List<({Product product, String branchId})> rows, {
  int target = 20,
}) {
  final lines = <String>[
    opsCsvRow(<Object?>[
      'branch',
      'product',
      'category',
      'unit',
      'barcode',
      'stock',
      'suggested_qty',
      'cost_each',
      'est_cost',
    ]),
  ];
  var estTotal = 0.0;
  for (final row in rows) {
    final stock = row.product.stockAt(row.branchId);
    final suggested = suggestedReorderQty(stock, target: target);
    final cost = row.product.costPrice ?? 0;
    estTotal += suggested * cost;
    lines.add(opsCsvRow(<Object?>[
      branchById(row.branchId).name,
      row.product.name,
      row.product.category,
      row.product.unit,
      row.product.barcode ?? row.product.internalBarcode ?? '',
      stock,
      suggested,
      cost == 0 ? '' : cost.toStringAsFixed(2),
      cost == 0 ? '' : (suggested * cost).toStringAsFixed(2),
    ]));
  }
  lines.add(opsCsvRow(<Object?>[
    'TOTAL (est, known costs only)',
    '',
    '',
    '',
    '',
    '',
    '',
    '',
    estTotal.toStringAsFixed(2),
  ]));
  return lines.join('\n');
}

/// GST contained in a GST-inclusive total: total / 11. This is an
/// ESTIMATE only - many basic groceries are GST-free, so the real GST
/// depends on the product mix and must be checked for BAS.
double gstEstimate(double gstInclusiveTotal) => gstInclusiveTotal / 11;

class SalesExport {
  SalesExport({
    required this.csv,
    required this.orderCount,
    required this.orderTotal,
    required this.posCount,
    required this.posTotal,
  });

  final String csv;
  final int orderCount;
  final double orderTotal;
  final int posCount;
  final double posTotal;

  double get combinedTotal => orderTotal + posTotal;
  double get gst => gstEstimate(combinedTotal);
}

/// Orders (cancelled excluded) + completed POS sales for one branch
/// filter ('all' = both) and optional date window.
SalesExport buildSalesExport({
  required List<ShopOrder> orders,
  required List<PosSale> posSales,
  required String branchFilter,
  DateTime? from,
}) {
  bool inWindow(DateTime date) => from == null || !date.isBefore(from);
  final orderRows = orders
      .where((order) =>
          order.status != 'cancelled' &&
          (branchFilter == 'all' || order.branchId == branchFilter) &&
          inWindow(order.createdAt))
      .toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  final posRows = posSales
      .where((sale) =>
          sale.isCompleted &&
          (branchFilter == 'all' || sale.branchId == branchFilter) &&
          inWindow(sale.createdAt))
      .toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  final orderTotal =
      orderRows.fold(0.0, (sum, order) => sum + order.total);
  final posTotal = posRows.fold(0.0, (sum, sale) => sum + sale.total);
  final combined = orderTotal + posTotal;

  final lines = <String>[
    '# Kisaan Foods sales export - GST is an ESTIMATE (total/11); '
        'many groceries are GST-free, check product mix for BAS',
    opsCsvRow(<Object?>[
      'date',
      'source',
      'reference',
      'branch',
      'status',
      'payment',
      'total_incl_gst',
      'gst_estimate_1_11',
      'ex_gst_estimate',
    ]),
  ];
  for (final order in orderRows) {
    lines.add(opsCsvRow(<Object?>[
      opsDateOnly(order.createdAt),
      'pickup_order',
      order.pickupCode,
      branchById(order.branchId).name,
      order.status,
      order.paymentStatusLabel,
      order.total.toStringAsFixed(2),
      gstEstimate(order.total).toStringAsFixed(2),
      (order.total - gstEstimate(order.total)).toStringAsFixed(2),
    ]));
  }
  for (final sale in posRows) {
    lines.add(opsCsvRow(<Object?>[
      opsDateOnly(sale.createdAt),
      'pos',
      sale.receiptNo,
      branchById(sale.branchId).name,
      sale.status,
      sale.paymentLabel,
      sale.total.toStringAsFixed(2),
      gstEstimate(sale.total).toStringAsFixed(2),
      (sale.total - gstEstimate(sale.total)).toStringAsFixed(2),
    ]));
  }
  lines.add(opsCsvRow(<Object?>[
    'TOTAL orders (${orderRows.length})',
    '',
    '',
    '',
    '',
    '',
    orderTotal.toStringAsFixed(2),
    gstEstimate(orderTotal).toStringAsFixed(2),
    (orderTotal - gstEstimate(orderTotal)).toStringAsFixed(2),
  ]));
  lines.add(opsCsvRow(<Object?>[
    'TOTAL POS (${posRows.length})',
    '',
    '',
    '',
    '',
    '',
    posTotal.toStringAsFixed(2),
    gstEstimate(posTotal).toStringAsFixed(2),
    (posTotal - gstEstimate(posTotal)).toStringAsFixed(2),
  ]));
  lines.add(opsCsvRow(<Object?>[
    'TOTAL combined (GST estimate only)',
    '',
    '',
    '',
    '',
    '',
    combined.toStringAsFixed(2),
    gstEstimate(combined).toStringAsFixed(2),
    (combined - gstEstimate(combined)).toStringAsFixed(2),
  ]));
  return SalesExport(
    csv: lines.join('\n'),
    orderCount: orderRows.length,
    orderTotal: orderTotal,
    posCount: posRows.length,
    posTotal: posTotal,
  );
}
