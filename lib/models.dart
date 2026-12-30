// Shared Kisaan Foods data contract.
// This file is identical in the Customer and Admin apps. Both apps read and
// write the same Firestore collections: products, orders, offers,
// store_settings (one document per branch: cobblebank, delahey),
// categories (Admin-managed), stock_movements (staff-only),
// loyalty_accounts,
// loyalty_transactions, loyalty_settings/main and staff
// (document id = Firebase UID).
//
// Two branches, confirmed by Ramesh 2026-12-21. Branch facts below came
// from public search/social listings and are still owner-to-confirm.

const List<String> kCategories = <String>[
  'Atta & Rice',
  'Spices & Masala',
  'Dairy & Fresh',
  'Snacks & Biscuits',
  'Frozen',
  'Fresh Vegetables',
  'Tea/Coffee & Drinks',
  'Household',
  'Festival',
];


/// Product category managed in Admin (Products/Settings > Categories).
/// Firestore collection: categories/{id}. Built-in defaults below are
/// always available; a Firestore document with the same id/name overrides
/// its emoji, sort order or active state. Disabling hides the Customer
/// chip only - existing products are not deleted or changed.
class ShopCategory {
  const ShopCategory({
    required this.id,
    required this.name,
    this.emoji = '🛒',
    this.sortOrder = 999,
    this.isActive = true,
    this.isDefault = false,
  });

  final String id;
  final String name;
  final String emoji;
  final int sortOrder;
  final bool isActive;
  final bool isDefault;

  ShopCategory copyWith({
    String? id,
    String? name,
    String? emoji,
    int? sortOrder,
    bool? isActive,
    bool? isDefault,
  }) =>
      ShopCategory(
        id: id ?? this.id,
        name: name ?? this.name,
        emoji: emoji ?? this.emoji,
        sortOrder: sortOrder ?? this.sortOrder,
        isActive: isActive ?? this.isActive,
        isDefault: isDefault ?? this.isDefault,
      );

  factory ShopCategory.fromMap(String id, Map<String, dynamic> map) {
    final name = (map['name'] ?? '').toString().trim();
    final emoji = (map['emoji'] ?? map['icon'] ?? '').toString().trim();
    final rawSort = map['sortOrder'] ?? map['sort'];
    return ShopCategory(
      id: id,
      name: name.isEmpty ? id : name,
      emoji: emoji.isEmpty ? defaultCategoryEmoji(name) : emoji,
      sortOrder: rawSort is num
          ? rawSort.toInt()
          : int.tryParse('${rawSort ?? ''}') ?? 999,
      isActive: map['isActive'] != false && map['active'] != false,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'emoji': emoji,
        'sortOrder': sortOrder,
        'isActive': isActive,
        'updatedAt': DateTime.now().toIso8601String(),
      };
}

String categorySlug(String name) {
  final slug = name
      .trim()
      .toLowerCase()
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'category' : slug;
}

String normalizeCategoryName(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Single shared category-icon mapping for Customer and Admin.
/// Admin emoji style is the source of truth everywhere: category chips,
/// filters, dropdowns and product-category labels must all use this.
String defaultCategoryEmoji(String category) {
  final value = normalizeCategoryName(category);
  switch (value) {
    case 'all':
      return '🍽';
    case 'favourites':
    case 'favorites':
      return '❤';
    case 'atta & rice':
      return '🌾';
    case 'spices & masala':
      return '🌶';
    case 'dairy & fresh':
      return '🥛';
    case 'snacks & biscuits':
      return '🍪';
    case 'frozen':
      return '❄';
    case 'fresh vegetables':
      return '🥦';
    case 'tea/coffee & drinks':
      return '☕';
    case 'household':
      return '🧴';
    case 'festival':
      return '🪔';
    default:
      if (value.contains('vessel') ||
          value.contains('plate') ||
          value.contains('kitchen') ||
          value.contains('cookware')) {
        return '🍽';
      }
      if (value.contains('fruit')) return '🍎';
      if (value.contains('atta') || value.contains('rice')) return '🌾';
      if (value.contains('spice') || value.contains('masala')) return '🌶';
      if (value.contains('dairy') || value.contains('milk')) return '🥛';
      if (value.contains('snack') || value.contains('biscuit')) return '🍪';
      if (value.contains('frozen')) return '❄';
      if (value.contains('vegetable')) return '🥦';
      if (value.contains('tea') ||
          value.contains('coffee') ||
          value.contains('drink')) {
        return '☕';
      }
      if (value.contains('household')) return '🧴';
      if (value.contains('festival')) return '🪔';
      return '🛒';
  }
}

/// Display-safe shared category emoji. Strips variation selectors that
/// trigger Flutter Web missing-Noto-glyph warnings, without changing
/// the Admin emoji itself.
String categoryIconEmoji(String category, [String? configuredEmoji]) {
  final configured = (configuredEmoji ?? '').trim();
  final value = configured.isEmpty
      ? defaultCategoryEmoji(category)
      : configured;
  return value.replaceAll('\uFE0F', '');
}

List<ShopCategory> defaultShopCategories() => <ShopCategory>[
      for (var i = 0; i < kCategories.length; i++)
        ShopCategory(
          id: categorySlug(kCategories[i]),
          name: kCategories[i],
          emoji: defaultCategoryEmoji(kCategories[i]),
          sortOrder: (i + 1) * 10,
          isDefault: true,
        ),
    ];

int compareShopCategories(ShopCategory a, ShopCategory b) {
  final bySort = a.sortOrder.compareTo(b.sortOrder);
  return bySort != 0
      ? bySort
      : a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// Defaults + live Firestore categories. Live wins by id first, then by
/// normalised name, so editing a default creates one override document
/// instead of a duplicate chip.
List<ShopCategory> mergeShopCategories(List<ShopCategory> live) {
  final merged = defaultShopCategories();
  for (final category in live) {
    if (category.name.trim().isEmpty) continue;
    var index = merged.indexWhere((item) => item.id == category.id);
    if (index < 0) {
      index = merged.indexWhere(
        (item) =>
            normalizeCategoryName(item.name) ==
            normalizeCategoryName(category.name),
      );
    }
    if (index >= 0) {
      merged[index] = category.copyWith(isDefault: merged[index].isDefault);
    } else {
      merged.add(category);
    }
  }
  merged.sort(compareShopCategories);
  return merged;
}

/// Category names for chips/dropdowns: known active categories plus any
/// category used by a live available product. This keeps a newly created
/// category (for example Vessels on a Plate product) visible even when its
/// categories document has not loaded yet or rules temporarily block that
/// collection. A known disabled category stays hidden unless
/// [includeDisabled] is true (Admin filters).
List<String> categoryNamesFromCategoriesAndProducts(
  List<ShopCategory> categories,
  List<Product> products, {
  String? branchId,
  bool includeDisabled = false,
}) {
  final names = categories
      .where((category) => includeDisabled || category.isActive)
      .map((category) => category.name.trim())
      .where((name) => name.isNotEmpty)
      .toList();
  final known = categories
      .map((category) => normalizeCategoryName(category.name))
      .toSet();
  final seenUnknown = <String>{};
  final unknown = <String>[];
  for (final product in products) {
    if (!product.isAvailable) continue;
    if (branchId != null && !product.availableAt(branchId)) continue;
    final name = product.category.trim();
    final normalized = normalizeCategoryName(name);
    if (name.isEmpty || known.contains(normalized)) continue;
    if (seenUnknown.add(normalized)) unknown.add(name);
  }
  unknown.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return <String>[...names, ...unknown];
}

const String kStoreName = 'Kisaan Foods';
const String kTagline = 'Indian, Pakistani, Fiji and Sri Lankan products';

class Branch {
  const Branch({
    required this.id,
    required this.name,
    required this.address,
    required this.phone,
    required this.openHour,
    required this.closeHour,
  });

  final String id;
  final String name;
  final String address;
  final String phone;
  final int openHour;
  final int closeHour;

  String get hoursLabel =>
      'Open daily ${hourLabel(openHour)} - ${hourLabel(closeHour)}';

  static String hourLabel(int hour) {
    if (hour == 0) return '12:00 am';
    if (hour == 12) return '12:00 pm';
    if (hour < 12) return '$hour:00 am';
    return '${hour - 12}:00 pm';
  }
}

const Branch kCobblebank = Branch(
  id: 'cobblebank',
  name: 'Cobblebank',
  address: '5/223 Bridge Road, Cobblebank VIC 3338',
  phone: '0468 431 127',
  openHour: 9,
  closeHour: 21,
);

const Branch kDelahey = Branch(
  id: 'delahey',
  name: 'Delahey',
  address: 'Shop 1/350 Taylors Rd, Delahey VIC 3037',
  phone: '(03) 7300 6703',
  openHour: 10,
  closeHour: 21,
);

const List<Branch> kBranches = <Branch>[kCobblebank, kDelahey];
const String kDefaultBranchId = 'cobblebank';
const List<String> kAllBranchIds = <String>['cobblebank', 'delahey'];

Branch branchById(String? id) {
  for (final branch in kBranches) {
    if (branch.id == id) return branch;
  }
  return kCobblebank;
}

List<String> branchIdsFromMap(Map<String, dynamic> map) {
  final raw = map['branchIds'];
  if (raw is List) {
    final ids = raw
        .map((value) => value.toString())
        .where((id) => kAllBranchIds.contains(id))
        .toList();
    if (ids.isNotEmpty) return ids;
  }
  return List<String>.from(kAllBranchIds);
}

String branchNamesLabel(List<String> branchIds) {
  if (branchIds.length >= kBranches.length) return 'Both branches';
  return branchIds.map((id) => branchById(id).name).join(', ');
}

String money(double value) => 'A\$${value.toStringAsFixed(2)}';

/// Normalised name for matching bill lines to existing products:
/// lower case, punctuation removed, pack-size words kept.
String normalizeProductName(String value) {
  return value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
}

/// Suggested selling price from cost (cost x 1.3, rounded to nearest
/// 5 cents). Admin must check it before importing - it is a suggestion,
/// never applied silently to an existing product.
double suggestedSellingPrice(double costPrice) {
  if (costPrice <= 0) return 0;
  final raw = costPrice * 1.3;
  return (raw * 20).round() / 20;
}

/// Stock at or below this (but above zero) is shown as Low stock in
/// Admin and as "Only X left" in the Customer app.
const int kLowStockThreshold = 5;

/// Reasons Admin can pick when setting stock by hand.
const List<String> kStockReasons = <String>[
  'Stock received',
  'Correction',
  'Damaged or expired',
  'Manual',
];


/// ---- Barcodes (v12) ----
/// Manufacturer barcode (printed on the pack by the supplier) is kept
/// in [Product.barcode] / Firestore `manufacturerBarcode`. Kisaan's own
/// shelf label code is [Product.internalBarcode]: an in-store EAN-13
/// (prefix 20, reserved for internal use) derived from the product id
/// with a real EAN-13 check digit, printed as "KF <code>". POS and
/// stock scan accept BOTH codes.
/// Extract a GS1 GTIN-14 from scanner output such as
/// `(01)19313820016501`, `0119313820016501...`, or an AIM-prefixed
/// GS1 element string. Returns null for ordinary retail barcodes.
String? scannedGtin14Code(String? value) {
  var code = (value ?? '').trim();
  if (code.isEmpty) return null;
  code = code.replaceFirst(RegExp(r'^\][A-Za-z][0-9]'), '');
  final parenthesised = RegExp(r'\(01\)(\d{14})').firstMatch(code);
  if (parenthesised != null) return parenthesised.group(1);
  final compact = code.replaceAll(RegExp(r'[\s-]'), '');
  final element = RegExp(r'^01(\d{14})(?:\x1d|\(|$)').firstMatch(compact);
  if (element != null) return element.group(1);
  if (RegExp(r'^\d{14}$').hasMatch(compact)) return compact;
  return null;
}

bool isValidGtin14(String code) {
  if (!RegExp(r'^\d{14}$').hasMatch(code)) return false;
  var sum = 0;
  for (var i = 0; i < 13; i++) {
    final digit = int.parse(code[i]);
    // GTIN weights alternate 3,1 from the digit before the check digit.
    sum += (12 - i).isEven ? digit * 3 : digit;
  }
  return (10 - (sum % 10)) % 10 == int.parse(code[13]);
}

/// Canonical barcode used for matching and saving.
///
/// A valid GS1 carton/case GTIN-14 is converted to the retail EAN-13
/// for the same item: drop the packaging indicator, keep the next
/// 12 digits, then calculate the EAN-13 check digit. For example
/// `(01)19313820016501` becomes `9313820016504`. This lets a carton
/// scan find/create the same product as scanning one retail pack.
String normalizeBarcodeCode(String? value) {
  final code = (value ?? '').trim();
  if (code.isEmpty) return '';
  final gtin14 = scannedGtin14Code(code);
  if (gtin14 != null && isValidGtin14(gtin14)) {
    final retailBody = gtin14.substring(1, 13);
    return '$retailBody${ean13CheckDigit(retailBody)}';
  }
  final withoutAim = code.replaceFirst(RegExp(r'^\][A-Za-z][0-9]'), '');
  final digitsOnly = withoutAim.replaceAll(RegExp(r'[\s-]'), '');
  if (RegExp(r'^\d+$').hasMatch(digitsOnly)) return digitsOnly;
  return withoutAim.toUpperCase();
}

/// Carton/case barcode (ITF-14 / GS1 GTIN-14) from scanner output,
/// or null when the scan is an ordinary retail pack. The full 14
/// digits are kept: converting to retail EAN-13 would lose which
/// carton size was received (e.g. Pace Farm eggs 19313715600303,
/// 6 trays x 30 eggs).
String? cartonBarcodeCode(String? value) {
  final gtin14 = scannedGtin14Code(value);
  if (gtin14 == null || !isValidGtin14(gtin14)) return null;
  // Packaging indicator 0 means the GTIN-14 is just a padded retail
  // GTIN-13, not a carton.
  if (gtin14.startsWith('0')) return null;
  return gtin14;
}

/// Retail EAN-13 inside a carton GTIN-14, for product lookup/creation.
String retailBarcodeFromCarton(String cartonCode) =>
    normalizeBarcodeCode(cartonCode);

bool barcodeCodesMatch(String? a, String? b) {
  final left = normalizeBarcodeCode(a);
  final right = normalizeBarcodeCode(b);
  if (left.isEmpty || right.isEmpty) return false;
  if (left == right) return true;
  // UPC-A (12 digits) and EAN-13 with a leading zero are the same code.
  if (left.length == 12 && right == '0$left') return true;
  if (right.length == 12 && left == '0$right') return true;
  return false;
}

int ean13CheckDigit(String first12) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final digit = int.parse(first12[i]);
    sum += i.isEven ? digit : digit * 3;
  }
  return (10 - (sum % 10)) % 10;
}

bool isValidEan13(String? value) {
  final code = normalizeBarcodeCode(value);
  return code.length == 13 &&
      RegExp(r'^\d{13}$').hasMatch(code) &&
      ean13CheckDigit(code.substring(0, 12)) == int.parse(code[12]);
}

/// EAN-13 form of a code for drawing bars, or null when the code is
/// not EAN-13 / UPC-A (then only the text is shown, never fake bars).
String? toEan13(String? value) {
  final code = normalizeBarcodeCode(value);
  if (isValidEan13(code)) return code;
  if (code.length == 12 && RegExp(r'^\d{12}$').hasMatch(code)) {
    final ean = '0$code';
    if (isValidEan13(ean)) return ean;
  }
  return null;
}

/// Deterministic internal EAN-13 for a product id. [salt] is bumped
/// by Admin only if two ids ever hash to the same code.
String generateInternalBarcode(String productId, {int salt = 0}) {
  var hash = 0x811c9dc5;
  final input = salt == 0 ? productId : '$productId#$salt';
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final body = '20${hash.toString().padLeft(10, '0')}';
  return '$body${ean13CheckDigit(body)}';
}

String internalBarcodeLabel(String? code) {
  final value = normalizeBarcodeCode(code);
  return value.isEmpty ? '' : 'KF $value';
}


/// Physical in-store location for one branch. All parts are optional:
/// staff can enter only an aisle, or aisle + rack + shelf.
class StoreLocation {
  const StoreLocation({this.aisle = '', this.rack = '', this.shelf = ''});

  final String aisle;
  final String rack;
  final String shelf;

  bool get isSet =>
      aisle.trim().isNotEmpty ||
      rack.trim().isNotEmpty ||
      shelf.trim().isNotEmpty;

  String get label => <String>[
        if (aisle.trim().isNotEmpty) 'Aisle ${aisle.trim()}',
        if (rack.trim().isNotEmpty) 'Rack ${rack.trim()}',
        if (shelf.trim().isNotEmpty) 'Shelf ${shelf.trim()}',
      ].join(' · ');

  String get compactLabel => <String>[
        if (aisle.trim().isNotEmpty) 'A${aisle.trim()}',
        if (rack.trim().isNotEmpty) 'R${rack.trim()}',
        if (shelf.trim().isNotEmpty) 'S${shelf.trim()}',
      ].join('-');

  String get searchText =>
      '$aisle $rack $shelf $label $compactLabel'.toLowerCase();

  Map<String, dynamic> toMap() => <String, dynamic>{
        'aisle': aisle.trim(),
        'rack': rack.trim(),
        'shelf': shelf.trim(),
      };

  factory StoreLocation.fromValue(Object? value) {
    if (value is Map) {
      String read(List<String> keys) {
        for (final key in keys) {
          final text = value[key]?.toString().trim() ?? '';
          if (text.isNotEmpty) return text;
        }
        return '';
      }

      return StoreLocation(
        aisle: read(const <String>['aisle', 'aisleNumber', 'aisleNo']),
        rack: read(const <String>['rack', 'rackNumber', 'rackNo']),
        shelf: read(const <String>['shelf', 'shelfNumber', 'shelfNo']),
      );
    }
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? const StoreLocation() : StoreLocation(aisle: text);
  }
}

int _naturalLocationCompare(String a, String b) {
  final left = a.trim().toLowerCase();
  final right = b.trim().toLowerCase();
  if (left.isEmpty && right.isEmpty) return 0;
  if (left.isEmpty) return 1;
  if (right.isEmpty) return -1;
  final leftParts = RegExp(r'\d+|\D+').allMatches(left).map((m) => m.group(0)!).toList();
  final rightParts = RegExp(r'\d+|\D+').allMatches(right).map((m) => m.group(0)!).toList();
  for (var i = 0; i < leftParts.length && i < rightParts.length; i++) {
    final leftNumber = int.tryParse(leftParts[i]);
    final rightNumber = int.tryParse(rightParts[i]);
    final result = leftNumber != null && rightNumber != null
        ? leftNumber.compareTo(rightNumber)
        : leftParts[i].compareTo(rightParts[i]);
    if (result != 0) return result;
  }
  return leftParts.length.compareTo(rightParts.length);
}

/// Picking/stock order: aisle, then rack, then shelf. Products with no
/// location for the branch go last, then product name breaks ties.
int compareProductStoreLocation(Product a, Product b, String branchId) {
  final left = a.locationAt(branchId);
  final right = b.locationAt(branchId);
  var result = _naturalLocationCompare(left.aisle, right.aisle);
  if (result != 0) return result;
  result = _naturalLocationCompare(left.rack, right.rack);
  if (result != 0) return result;
  result = _naturalLocationCompare(left.shelf, right.shelf);
  if (result != 0) return result;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

class Product {
  Product({
    required this.id,
    required this.name,
    required this.category,
    required this.unit,
    required this.price,
    this.oldPrice,
    Map<String, int>? stockByBranch,
    Map<String, StoreLocation>? locationByBranch,
    List<String>? branchIds,
    this.isAvailable = true,
    this.isSample = false,
    this.emoji = '🛒',
    this.imageUrl,
    this.imageAsset,
    this.barcode,
    this.internalBarcode,
    this.cartonBarcode,
    this.unitsPerCarton,
    this.cartonPackLabel,
    this.cartonCostPrice,
    this.costPrice,
    this.isPopular = false,
    this.popularRank = 999,
    this.rating = 0,
    this.reviewCount = 0,
  })  : stockByBranch = stockByBranch ??
            <String, int>{'cobblebank': 20, 'delahey': 20},
        locationByBranch = locationByBranch ??
            <String, StoreLocation>{
              for (final branchId in kAllBranchIds)
                branchId: const StoreLocation(),
            },
        branchIds = branchIds ?? List<String>.from(kAllBranchIds);

  final String id;
  String name;
  String category;
  String unit;
  double price;
  double? oldPrice;

  /// Real per-branch stock. Sold out is worked out per branch, so an item
  /// can be sold out at Delahey and still available at Cobblebank.
  Map<String, int> stockByBranch;

  /// Aisle/rack/shelf where the product sits, separately for each
  /// branch. Missing/empty means staff have not set a location yet.
  /// Firestore: `locationByBranch: {cobblebank: {aisle, rack, shelf}}`.
  Map<String, StoreLocation> locationByBranch;

  /// Branches where this product is sold. Default: both branches.
  List<String> branchIds;
  bool isAvailable;
  final bool isSample;
  String emoji;

  /// Owner/Admin supplied real product photo URL only. When empty the
  /// relevant bundled illustration (imageAsset / name mapping) shows;
  /// company logo only when no relevant illustration exists.
  String? imageUrl;

  /// Bundled relevant illustration, e.g.
  /// assets/images/products/honey.png. Saved to Firestore by Admin
  /// "Update product images" so Customer reads the same mapping.
  String? imageAsset;

  /// Manufacturer barcode printed on the pack (EAN/UPC), set by Admin
  /// scan or bill import. Null until the real barcode is known.
  /// Firestore: `manufacturerBarcode` (legacy field name `barcode`).
  String? barcode;

  /// Kisaan internal shelf-label barcode (in-store EAN-13, see
  /// [generateInternalBarcode]). Separate from the manufacturer code
  /// so sticking our label never overwrites the pack barcode.
  String? internalBarcode;

  /// Supplier carton/case barcode (ITF-14 / GS1 GTIN-14), separate
  /// from the retail pack barcode. Scanning it in Import stock opens
  /// carton receiving instead of adding one retail unit.
  /// Firestore: `cartonBarcode`.
  String? cartonBarcode;

  /// Retail units inside one carton, e.g. 6 trays in a 6 x 30 eggs
  /// carton. Firestore: `unitsPerCarton`.
  int? unitsPerCarton;

  /// Human pack size printed on the carton, e.g. '6 x 30 eggs'.
  /// Firestore: `cartonPackLabel`.
  String? cartonPackLabel;

  /// Last cost paid per carton. Firestore: `cartonCostPrice`.
  double? cartonCostPrice;

  /// Old/compare price shown struck through with a Save amount, e.g.
  /// A$4.29 now, A$5.00 struck, Save A$0.71. Only when genuinely higher.
  bool get hasOldPrice =>
      oldPrice != null && oldPrice!.isFinite && oldPrice! > price;
  double get saveAmount => hasOldPrice ? oldPrice! - price : 0;
  String get saveLabel => 'Save ${money(saveAmount)}';

  bool get hasCarton =>
      cartonBarcode != null && cartonBarcode!.trim().isNotEmpty;

  String get cartonLabel {
    if (!hasCarton) return '';
    final pack = cartonPackLabel?.trim() ?? '';
    final units = unitsPerCarton ?? 0;
    return <String>[
      if (pack.isNotEmpty) pack,
      if (units > 0) '$units units/carton',
      'carton $cartonBarcode',
    ].join(' · ');
  }

  String? get manufacturerBarcode => barcode;

  /// Every product always has a Kisaan KF barcode: the stored
  /// code when Admin backfilled it, otherwise the deterministic
  /// generated code for this product id. Display and scanning
  /// use this, so no product ever shows "no barcode".
  String get effectiveInternalBarcode =>
      (internalBarcode?.trim().isNotEmpty ?? false)
          ? internalBarcode!.trim()
          : generateInternalBarcode(id);
  String? get labelBarcode => effectiveInternalBarcode;
  bool get hasStoredInternalBarcode =>
      internalBarcode != null && internalBarcode!.trim().isNotEmpty;
  bool get hasInternalBarcode => true;

  /// Last supplier cost price from a bill import. Admin-only working
  /// figure; never shown to customers.
  double? costPrice;

  /// Admin-selected for Customer "Popular groceries". This is a store
  /// merchandising choice, not a claim based on sales or reviews.
  bool isPopular;

  /// Lower numbers show first in Popular groceries (1, 2, 3...).
  int popularRank;

  /// Optional product rating 0-5 and number of reviews. Zero means no
  /// rating has been entered, so Customer shows no stars.
  double rating;
  int reviewCount;

  String get ratingLabel => rating <= 0
      ? ''
      : '${rating.toStringAsFixed(1)} (${reviewCount})';

  int stockAt(String branchId) => stockByBranch[branchId] ?? 0;

  StoreLocation locationAt(String branchId) =>
      locationByBranch[branchId] ?? const StoreLocation();

  bool hasLocationAt(String branchId) => locationAt(branchId).isSet;

  String locationLabelAt(String branchId) => locationAt(branchId).label;

  String get locationSearchText => kAllBranchIds
      .map((branchId) =>
          '${branchById(branchId).name} ${locationAt(branchId).searchText}')
      .join(' ')
      .toLowerCase();

  int get totalStock =>
      stockByBranch.values.fold(0, (sum, value) => sum + value);

  bool availableAt(String branchId) => branchIds.contains(branchId);

  bool soldOutAt(String branchId) =>
      !isAvailable || !availableAt(branchId) || stockAt(branchId) <= 0;

  bool lowAt(String branchId) =>
      availableAt(branchId) &&
      stockAt(branchId) > 0 &&
      stockAt(branchId) <= kLowStockThreshold;

  /// 'Out of stock', 'Low stock' or 'In stock' for one branch.
  String stockStatusAt(String branchId) {
    if (!availableAt(branchId)) return 'Not sold here';
    if (stockAt(branchId) <= 0) return 'Out of stock';
    if (lowAt(branchId)) return 'Low stock';
    return 'In stock';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': name,
        'category': category,
        'unit': unit,
        'price': price,
        'oldPrice': oldPrice,
        'stockByBranch': stockByBranch,
        'locationByBranch': <String, dynamic>{
          for (final branchId in kAllBranchIds)
            branchId: locationAt(branchId).toMap(),
        },
        // Legacy shared total, kept for older readers only.
        'stock': totalStock,
        'branchIds': branchIds,
        'isAvailable': isAvailable,
        'isSample': isSample,
        'emoji': emoji,
        'imageUrl': imageUrl,
        'imageAsset': imageAsset,
        'barcode': barcode,
        'manufacturerBarcode': barcode,
        'internalBarcode': internalBarcode,
        'cartonBarcode': cartonBarcode,
        'unitsPerCarton': unitsPerCarton,
        'cartonPackLabel': cartonPackLabel,
        'cartonCostPrice': cartonCostPrice,
        'costPrice': costPrice,
        'isPopular': isPopular,
        'popularRank': popularRank,
        'rating': rating,
        'reviewCount': reviewCount,
      };

  factory Product.fromMap(String id, Map<String, dynamic> map) {
    final stockByBranch = <String, int>{};
    final rawStock = map['stockByBranch'];
    if (rawStock is Map) {
      for (final branchId in kAllBranchIds) {
        stockByBranch[branchId] =
            (rawStock[branchId] as num?)?.toInt() ?? 0;
      }
    } else {
      // Old v1 documents had one shared stock number. Apply it to both
      // branches until Admin sets real per-branch stock.
      final shared = (map['stock'] as num?)?.toInt() ?? 0;
      for (final branchId in kAllBranchIds) {
        stockByBranch[branchId] = shared;
      }
    }
    final locationByBranch = <String, StoreLocation>{};
    final rawLocations = map['locationByBranch'];
    // Backward-compatible legacy fields, if an older/manual document
    // used one shared aisle/rack/shelf instead of the per-branch map.
    final legacyLocation = StoreLocation.fromValue(<String, dynamic>{
      'aisle': map['aisle'] ?? map['aisleNumber'] ?? map['aisleNo'],
      'rack': map['rack'] ?? map['rackNumber'] ?? map['rackNo'],
      'shelf': map['shelf'] ?? map['shelfNumber'] ?? map['shelfNo'],
    });
    for (final branchId in kAllBranchIds) {
      final parsed = rawLocations is Map
          ? StoreLocation.fromValue(rawLocations[branchId])
          : const StoreLocation();
      locationByBranch[branchId] = parsed.isSet ? parsed : legacyLocation;
    }
    return Product(
      id: id,
      name: (map['name'] ?? 'Product').toString(),
      category: (map['category'] ?? kCategories.first).toString(),
      unit: (map['unit'] ?? '').toString(),
      price: (map['price'] as num?)?.toDouble() ?? 0,
      oldPrice: (map['oldPrice'] as num?)?.toDouble(),
      stockByBranch: stockByBranch,
      locationByBranch: locationByBranch,
      branchIds: branchIdsFromMap(map),
      isAvailable: map['isAvailable'] != false,
      isSample: map['isSample'] == true,
      emoji: (map['emoji'] ?? '🛒').toString(),
      imageUrl: map['imageUrl']?.toString(),
      imageAsset: map['imageAsset']?.toString(),
      barcode: (map['manufacturerBarcode'] ?? map['barcode'])?.toString(),
      internalBarcode: map['internalBarcode']?.toString(),
      cartonBarcode: map['cartonBarcode']?.toString(),
      unitsPerCarton: (map['unitsPerCarton'] as num?)?.toInt(),
      cartonPackLabel: map['cartonPackLabel']?.toString(),
      cartonCostPrice: (map['cartonCostPrice'] as num?)?.toDouble(),
      costPrice: (map['costPrice'] as num?)?.toDouble(),
      isPopular: map['isPopular'] == true,
      popularRank: (map['popularRank'] as num?)?.toInt() ?? 999,
      rating: ((map['rating'] as num?)?.toDouble() ?? 0).clamp(0, 5),
      reviewCount: (map['reviewCount'] as num?)?.toInt() ?? 0,
    );
  }

  Product copy() => Product.fromMap(id, toMap());
}

/// Admin Popular order: rank first, then rating, then name.
int comparePopularProducts(Product a, Product b) {
  final byRank = a.popularRank.compareTo(b.popularRank);
  if (byRank != 0) return byRank;
  final byRating = b.rating.compareTo(a.rating);
  if (byRating != 0) return byRating;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

class OrderItem {
  OrderItem({
    required this.productId,
    required this.name,
    required this.unit,
    required this.price,
    required this.qty,
    this.imageUrl,
    this.imageAsset,
    this.emoji = '🛒',
    this.category = '',
    this.internalBarcode,
    this.manufacturerBarcode,
  });

  final String productId;
  final String name;
  final String unit;
  final double price;
  int qty;
  final String? imageUrl;
  final String? imageAsset;
  final String emoji;
  final String category;

  /// Barcodes captured when the order was placed, so Admin
  /// picking can show and scan-match them even if the product
  /// is later edited or removed. Older orders have neither;
  /// [effectiveInternalBarcode] then generates the KF code
  /// from the product id, matching the product label.
  final String? internalBarcode;
  final String? manufacturerBarcode;

  String get effectiveInternalBarcode =>
      (internalBarcode?.trim().isNotEmpty ?? false)
          ? internalBarcode!.trim()
          : generateInternalBarcode(productId);

  double get lineTotal => price * qty;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'name': name,
        'unit': unit,
        'price': price,
        'qty': qty,
        'imageUrl': imageUrl,
        'imageAsset': imageAsset,
        'emoji': emoji,
        'category': category,
        'internalBarcode': effectiveInternalBarcode,
        'manufacturerBarcode': manufacturerBarcode,
      };

  factory OrderItem.fromMap(Map<String, dynamic> map) {
    return OrderItem(
      productId: (map['productId'] ?? '').toString(),
      name: (map['name'] ?? 'Item').toString(),
      unit: (map['unit'] ?? '').toString(),
      price: (map['price'] as num?)?.toDouble() ?? 0,
      qty: (map['qty'] as num?)?.toInt() ?? 1,
      imageUrl: map['imageUrl']?.toString(),
      imageAsset: map['imageAsset']?.toString(),
      emoji: (map['emoji'] ?? '🛒').toString(),
      category: (map['category'] ?? '').toString(),
      internalBarcode: map['internalBarcode']?.toString(),
      manufacturerBarcode: map['manufacturerBarcode']?.toString(),
    );
  }
}

/// Substitution preference saved on every pickup order as
/// `substitutionPreference` (also the customer's profile preference).
/// Values: allow_similar | call_me | no_substitution.
const List<String> kSubstitutionPreferences = <String>[
  'allow_similar',
  'call_me',
  'no_substitution',
];

String normalizeSubstitutionPreference(String? value) {
  final clean = (value ?? '').trim().toLowerCase().replaceAll(' ', '_');
  if (clean == 'call_me' || clean == 'call') return 'call_me';
  if (clean == 'no_substitution' || clean == 'none' || clean == 'no') {
    return 'no_substitution';
  }
  return 'allow_similar';
}

String substitutionPreferenceLabel(String? value) {
  switch (normalizeSubstitutionPreference(value)) {
    case 'call_me':
      return 'Call me';
    case 'no_substitution':
      return 'No substitution';
    default:
      return 'Allow similar';
  }
}

/// One status vocabulary for Admin filtering and alerts. Customer
/// writes 'new'; older/other writers may say placed/pending/accepted,
/// and those orders must still appear in Active/New immediately
/// instead of being filtered out of Orders & Fulfilment.
String normalizeOrderStatus(String? raw) {
  switch ((raw ?? 'new').trim().toLowerCase().replaceAll('-', '_')) {
    case '':
    case 'new':
    case 'placed':
    case 'pending':
    case 'order_placed':
      return 'new';
    case 'accepted':
    case 'preparing':
    case 'packing':
      return 'packing';
    case 'ready':
    case 'ready_for_pickup':
    case 'readyforpickup':
      return 'ready';
    case 'completed':
    case 'complete':
    case 'picked_up':
    case 'delivered':
      return 'completed';
    case 'cancelled':
    case 'canceled':
      return 'cancelled';
    default:
      return (raw ?? 'new').trim().toLowerCase();
  }
}

/// Order status flow shared by both apps:
/// new -> packing -> ready -> completed (or cancelled).
/// Every order is tagged with the branch it must be picked up from.
/// Orders saved before v2 have no branch and are treated as Cobblebank.
class ShopOrder {
  ShopOrder({
    required this.id,
    required this.pickupCode,
    this.pickupToken,
    this.pickupVerifiedAt,
    this.pickupVerifiedBy,
    required this.customerName,
    required this.customerPhone,
    required this.customerId,
    required this.items,
    required this.total,
    required this.pickupTime,
    required this.createdAt,
    this.branchId = kDefaultBranchId,
    this.branchName = 'Cobblebank',
    this.branchAddress = '5/223 Bridge Road, Cobblebank VIC 3338',
    this.status = 'new',
    this.paymentMethod = 'Pay at counter',
    this.paymentProvider = 'counter',
    this.paymentStatus = 'pending',
    this.paymentReference,
    this.stripePaymentIntentId,
    this.amountPaid = 0,
    this.refundAmount = 0,
    this.refundStatus = 'none',
    this.paymentUpdatedAt,
    this.isSample = false,
    this.subtotal,
    this.memberId,
    this.loyaltyDiscount = 0,
    this.loyaltyPointsRedeemed = 0,
    this.loyaltyPointsEarned = 0,
    this.loyaltyRedeemApplied = false,
    this.loyaltyRedeemRestored = false,
    this.loyaltyEarnApplied = false,
    this.loyaltyEarnReversed = false,
    this.promoCode,
    this.promoDiscount = 0,
    this.giftCardCode,
    this.giftCardAmount = 0,
    this.giftCardRestored = false,
    this.deductionsRestored = false,
    this.referralCode,
    this.substitutionPreference = 'allow_similar',
    this.stockDeducted = false,
    Map<String, int>? stockDeductedQty,
    this.pickingOverrideReason,
    this.pickingOverrideBy,
    this.pickingOverrideAt,
  }) : stockDeductedQty = stockDeductedQty ?? <String, int>{};

  final String id;
  final String pickupCode;

  /// Random per-order token inside the pickup QR. New orders get
  /// a secure random token; orders placed before QR pickup have
  /// none and fall back to the pickup code in the QR payload.
  final String? pickupToken;

  /// Set by Admin when the customer QR is scanned and verified
  /// at pickup (or a manager override reason is recorded).
  String? pickupVerifiedAt;
  String? pickupVerifiedBy;

  /// QR payload shown to the customer and scanned by Admin:
  /// KISAAN-ORDER:<orderId>:<token-or-pickupCode>
  String get pickupQrPayload {
    final token = (pickupToken ?? '').trim();
    return 'KISAAN-ORDER:$id:${token.isEmpty ? pickupCode : token}';
  }

  bool get pickupVerified =>
      (pickupVerifiedAt ?? '').trim().isNotEmpty;
  final String customerName;
  final String customerPhone;
  final String customerId;
  final List<OrderItem> items;
  final double total;
  final String pickupTime;
  final DateTime createdAt;
  final String branchId;
  final String branchName;
  final String branchAddress;
  String status;
  final String paymentMethod;

  /// counter | stripe. Online card payment is Stripe only; the
  /// secret key and PaymentIntent creation stay on a server.
  final String paymentProvider;

  /// pending | paid | failed | refunded | partially_refunded
  String paymentStatus;
  String? paymentReference;
  String? stripePaymentIntentId;
  double amountPaid;
  double refundAmount;

  /// none | requested | processed | failed
  String refundStatus;
  DateTime? paymentUpdatedAt;

  String get paymentStatusLabel {
    switch (paymentStatus) {
      case 'paid':
        return 'Paid';
      case 'failed':
        return 'Payment failed';
      case 'refunded':
        return 'Refunded';
      case 'partially_refunded':
        return 'Partially refunded';
      default:
        return paymentProvider == 'stripe'
            ? 'Payment pending'
            : 'Pay at counter';
    }
  }
  final bool isSample;

  /// Items subtotal before loyalty discount. [total] is the amount
  /// payable at the counter after any loyalty discount.
  final double? subtotal;
  final String? memberId;
  final double loyaltyDiscount;
  final int loyaltyPointsRedeemed;

  /// Points for this order, credited ONCE when Admin completes pickup.
  int loyaltyPointsEarned;

  /// Redeemed points are deducted at order placement (so they cannot
  /// be spent twice) and restored once if the order is cancelled.
  bool loyaltyRedeemApplied;
  bool loyaltyRedeemRestored;

  /// Earned points are credited once on completion and reversed once
  /// if a completed order is later cancelled.
  bool loyaltyEarnApplied;
  bool loyaltyEarnReversed;
  final String? promoCode;
  final double promoDiscount;
  final String? giftCardCode;
  final double giftCardAmount;
  bool giftCardRestored;

  /// True once gift/loyalty/promo deductions for an unpaid or
  /// cancelled order were restored (Customer Stripe cancel or
  /// Admin cancel). Checked before restoring so the two paths
  /// can never double-restore.
  bool deductionsRestored;
  final String? referralCode;

  /// allow_similar | call_me | no_substitution (see helpers above).
  final String substitutionPreference;

  double get itemsSubtotal => subtotal ?? total + loyaltyDiscount;

  /// True once Admin completed this order and branch stock was deducted.
  /// Guards against double deduction on repeated taps/status changes.
  /// Cleared (with restock) if the order is cancelled after deduction.
  bool stockDeducted;

  /// Actual quantity deducted per productId. Can be less than ordered
  /// when branch stock was insufficient, so a later restock only puts
  /// back what was really taken.
  Map<String, int> stockDeductedQty;

  /// Manager override when an order was marked ready/completed
  /// before every unit was scan-picked. Reason is required.
  String? pickingOverrideReason;
  String? pickingOverrideBy;
  String? pickingOverrideAt;

  Branch get branch => branchById(branchId);

  int get itemCount => items.fold(0, (sum, item) => sum + item.qty);

  Map<String, dynamic> toMap() => <String, dynamic>{
        'pickupCode': pickupCode,
        'pickupToken': pickupToken,
        'pickupVerifiedAt': pickupVerifiedAt,
        'pickupVerifiedBy': pickupVerifiedBy,
        'customerName': customerName,
        'customerPhone': customerPhone,
        'customerId': customerId,
        'items': items.map((item) => item.toMap()).toList(),
        'total': total,
        'pickupTime': pickupTime,
        'createdAt': createdAt.toIso8601String(),
        'branchId': branchId,
        'branchName': branchName,
        'branchAddress': branchAddress,
        'status': status,
        'paymentMethod': paymentMethod,
        'paymentProvider': paymentProvider,
        'paymentStatus': paymentStatus,
        'paymentReference': paymentReference,
        'stripePaymentIntentId': stripePaymentIntentId,
        'amountPaid': amountPaid,
        'refundAmount': refundAmount,
        'refundStatus': refundStatus,
        'paymentUpdatedAt': paymentUpdatedAt?.toIso8601String(),
        'isSample': isSample,
        'subtotal': itemsSubtotal,
        'memberId': memberId,
        'loyaltyDiscount': loyaltyDiscount,
        'loyaltyPointsRedeemed': loyaltyPointsRedeemed,
        'loyaltyPointsEarned': loyaltyPointsEarned,
        'loyaltyRedeemApplied': loyaltyRedeemApplied,
        'loyaltyRedeemRestored': loyaltyRedeemRestored,
        'loyaltyEarnApplied': loyaltyEarnApplied,
        'loyaltyEarnReversed': loyaltyEarnReversed,
        'promoCode': promoCode,
        'promoDiscount': promoDiscount,
        'giftCardCode': giftCardCode,
        'giftCardAmount': giftCardAmount,
        'giftCardRestored': giftCardRestored,
        'deductionsRestored': deductionsRestored,
        'referralCode': referralCode,
        'substitutionPreference':
            normalizeSubstitutionPreference(substitutionPreference),
        'stockDeducted': stockDeducted,
        'stockDeductedQty': stockDeductedQty,
        'pickingOverrideReason': pickingOverrideReason,
        'pickingOverrideBy': pickingOverrideBy,
        'pickingOverrideAt': pickingOverrideAt,
      };

  factory ShopOrder.fromMap(String id, Map<String, dynamic> map) {
    final rawItems = map['items'];
    final items = <OrderItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          items.add(OrderItem.fromMap(Map<String, dynamic>.from(raw)));
        }
      }
    }
    DateTime created;
    final rawCreated = map['createdAt'];
    if (rawCreated is String) {
      created = DateTime.tryParse(rawCreated) ?? DateTime.now();
    } else if (rawCreated is DateTime) {
      created = rawCreated;
    } else if (rawCreated != null &&
        rawCreated.toString().contains('Timestamp')) {
      // Firestore Timestamp without importing cloud_firestore here:
      // its toDate() is reached dynamically and guarded.
      try {
        created = (rawCreated as dynamic).toDate() as DateTime;
      } catch (_) {
        created = DateTime.now();
      }
    } else {
      created = DateTime.now();
    }
    final branch = branchById(map['branchId']?.toString());
    final deductedQty = <String, int>{};
    final rawDeducted = map['stockDeductedQty'];
    if (rawDeducted is Map) {
      rawDeducted.forEach((key, value) {
        deductedQty[key.toString()] = (value as num?)?.toInt() ?? 0;
      });
    }
    return ShopOrder(
      id: id,
      pickupCode: (map['pickupCode'] ?? id).toString(),
      pickupToken: map['pickupToken']?.toString(),
      pickupVerifiedAt: map['pickupVerifiedAt']?.toString(),
      pickupVerifiedBy: map['pickupVerifiedBy']?.toString(),
      customerName: (map['customerName'] ?? 'Customer').toString(),
      customerPhone: (map['customerPhone'] ?? '').toString(),
      customerId: (map['customerId'] ?? 'guest').toString(),
      items: items,
      total: (map['total'] as num?)?.toDouble() ?? 0,
      pickupTime: (map['pickupTime'] ?? '').toString(),
      createdAt: created,
      branchId: branch.id,
      branchName: (map['branchName'] ?? branch.name).toString(),
      branchAddress: (map['branchAddress'] ?? branch.address).toString(),
      status: normalizeOrderStatus(map['status']?.toString()),
      paymentMethod: (map['paymentMethod'] ?? 'Pay at counter').toString(),
      paymentProvider: (map['paymentProvider'] ??
              ((map['paymentMethod'] ?? '').toString().contains('Stripe')
                  ? 'stripe'
                  : 'counter'))
          .toString(),
      paymentStatus: (map['paymentStatus'] ?? 'pending').toString(),
      paymentReference: map['paymentReference']?.toString(),
      stripePaymentIntentId: map['stripePaymentIntentId']?.toString(),
      amountPaid: (map['amountPaid'] as num?)?.toDouble() ?? 0,
      refundAmount: (map['refundAmount'] as num?)?.toDouble() ?? 0,
      refundStatus: (map['refundStatus'] ?? 'none').toString(),
      paymentUpdatedAt: DateTime.tryParse(
          (map['paymentUpdatedAt'] ?? '').toString()),
      isSample: map['isSample'] == true,
      subtotal: (map['subtotal'] as num?)?.toDouble(),
      memberId: map['memberId']?.toString(),
      loyaltyDiscount: (map['loyaltyDiscount'] as num?)?.toDouble() ?? 0,
      loyaltyPointsRedeemed:
          (map['loyaltyPointsRedeemed'] as num?)?.toInt() ?? 0,
      loyaltyPointsEarned:
          (map['loyaltyPointsEarned'] as num?)?.toInt() ?? 0,
      loyaltyRedeemApplied: map['loyaltyRedeemApplied'] == true,
      loyaltyRedeemRestored: map['loyaltyRedeemRestored'] == true,
      loyaltyEarnApplied: map['loyaltyEarnApplied'] == true,
      loyaltyEarnReversed: map['loyaltyEarnReversed'] == true,
      promoCode: map['promoCode']?.toString(),
      promoDiscount: (map['promoDiscount'] as num?)?.toDouble() ?? 0,
      giftCardCode: map['giftCardCode']?.toString(),
      giftCardAmount: (map['giftCardAmount'] as num?)?.toDouble() ?? 0,
      giftCardRestored: map['giftCardRestored'] == true,
      deductionsRestored: map['deductionsRestored'] == true,
      referralCode: map['referralCode']?.toString(),
      substitutionPreference:
          normalizeSubstitutionPreference(map['substitutionPreference']?.toString()),
      stockDeducted: map['stockDeducted'] == true,
      stockDeductedQty: deductedQty,
      pickingOverrideReason: map['pickingOverrideReason']?.toString(),
      pickingOverrideBy: map['pickingOverrideBy']?.toString(),
      pickingOverrideAt: map['pickingOverrideAt']?.toString(),
    );
  }
}

/// Returns an error when [raw] is not a direct image link.
/// A webpage/free-vector page URL will not render in Image.network;
/// Admin must paste the direct file link ending .jpg/.png/.webp
/// (query strings after the extension are fine), or leave it blank
/// to use the selected product image.
String? directImageUrlError(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      uri.host.isEmpty) {
    return 'Enter a valid http/https direct image URL';
  }
  final path = uri.path.toLowerCase();
  const extensions = <String>[
    '.jpg', '.jpeg', '.png', '.webp', '.gif', '.avif', '.bmp',
  ];
  if (extensions.any(path.endsWith)) return null;
  final query = uri.query.toLowerCase();
  if (query.contains('format=jpg') ||
      query.contains('format=jpeg') ||
      query.contains('format=png') ||
      query.contains('format=webp') ||
      query.contains('fm=jpg') ||
      query.contains('fm=png') ||
      query.contains('fm=webp')) {
    return null;
  }
  return 'This is not a direct image link. Open the image, copy the '
      'image address ending .jpg, .png or .webp, or leave blank to '
      'use the product image.';
}

class Offer {
  Offer({
    required this.id,
    required this.title,
    required this.detail,
    List<String>? branchIds,
    this.isActive = true,
    this.isSample = false,
    this.startsAt,
    this.endsAt,
    List<String>? productIds,
    List<String>? productNames,
    this.imageUrl,
    this.customImageUrl,
    this.imageAsset,
    this.offerPrice,
    this.discountPercent,
  })  : branchIds = branchIds ?? List<String>.from(kAllBranchIds),
        productIds = productIds ?? <String>[],
        productNames = productNames ?? <String>[];

  final String id;
  String title;
  String detail;

  /// Branches where this offer runs. Default: both branches.
  List<String> branchIds;
  bool isActive;
  final bool isSample;

  /// Optional scheduling window. Null = no start/end limit.
  /// Admin can set exact start/end times; legacy date-only ends
  /// (midnight) run through 11:59:59 PM that day.
  DateTime? startsAt;
  DateTime? endsAt;

  /// Products selected by Admin for this offer. Customer sees the
  /// relevant product image and can open/add these products from the
  /// offer card. Names are a snapshot for display if a product is later
  /// removed; productIds remain the source of truth.
  List<String> productIds;
  List<String> productNames;

  /// Optional custom offer image URL. When empty, Customer/Admin use
  /// the first selected product image (real photo, then relevant
  /// bundled illustration), and the Kisaan logo only as last fallback.
  String? imageUrl;

  /// Admin-entered custom offer banner. This has priority over the
  /// selected product image in Customer/Admin when it loads. Kept
  /// separate from [imageUrl] (legacy/product mirror) so reopening
  /// the editor never mistakes a product photo for a custom banner.
  String? customImageUrl;
  String? imageAsset;

  /// Effective custom banner URL, including legacy offers saved
  /// before customImageUrl existed.
  String? get effectiveCustomImageUrl {
    final custom = customImageUrl?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    final legacy = imageUrl?.trim();
    return legacy == null || legacy.isEmpty ? null : legacy;
  }

  /// Optional price for each selected product, or percentage discount.
  /// If both are set, offerPrice wins. Customer cart uses the lower
  /// effective price while the offer is live at the selected branch.
  double? offerPrice;
  double? discountPercent;

  bool get hasProducts => productIds.isNotEmpty;

  String get priceLabel {
    if (offerPrice != null) return money(offerPrice!);
    if (discountPercent != null && discountPercent! > 0) {
      final value = discountPercent!;
      final text = value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(1);
      return '$text% off';
    }
    return '';
  }

  double? priceForProduct(Product product) {
    if (!productIds.contains(product.id)) return null;
    if (offerPrice != null) {
      if (offerPrice! < 0) return null;
      return offerPrice! > product.price ? product.price : offerPrice;
    }
    if (discountPercent != null && discountPercent! > 0) {
      final percent = discountPercent! > 100 ? 100.0 : discountPercent!;
      return product.price * (1 - percent / 100);
    }
    return null;
  }

  /// Exact end moment. Legacy offers saved with a date only
  /// (midnight) remain inclusive through 11:59:59 PM that day.
  DateTime? get effectiveEndsAt {
    final end = endsAt;
    if (end == null) return null;
    if (end.hour == 0 && end.minute == 0 && end.second == 0) {
      return DateTime(end.year, end.month, end.day, 23, 59, 59);
    }
    return end;
  }

  bool inWindowAt(DateTime now) {
    if (startsAt != null && now.isBefore(startsAt!)) return false;
    final end = effectiveEndsAt;
    if (end != null && now.isAfter(end)) return false;
    return true;
  }

  bool get inWindow => inWindowAt(DateTime.now());

  /// Live for customers: switched on, at this branch, inside window.
  bool activeAt(String branchId, [DateTime? now]) =>
      isActive && branchIds.contains(branchId) && inWindowAt(now ?? DateTime.now());

  bool scheduledAt(String branchId, [DateTime? now]) {
    final at = now ?? DateTime.now();
    return isActive &&
        branchIds.contains(branchId) &&
        startsAt != null &&
        at.isBefore(startsAt!) &&
        (effectiveEndsAt == null || !at.isAfter(effectiveEndsAt!));
  }

  static String dateTimeLabel(DateTime value) {
    const months = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hour12 = value.hour % 12 == 0 ? 12 : value.hour % 12;
    final minute = value.minute.toString().padLeft(2, '0');
    final suffix = value.hour < 12 ? 'AM' : 'PM';
    return '${value.day} ${months[value.month - 1]} ${value.year}, '
        '$hour12:$minute $suffix';
  }

  String get endLabel => effectiveEndsAt == null
      ? 'End: no end time set'
      : 'Ends ${dateTimeLabel(effectiveEndsAt!)}';

  String get windowLabel => endLabel;

  static String countdownDurationLabel(Duration duration) {
    final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final days = totalSeconds ~/ Duration.secondsPerDay;
    final hours = (totalSeconds % Duration.secondsPerDay) ~/ Duration.secondsPerHour;
    final minutes = (totalSeconds % Duration.secondsPerHour) ~/ Duration.secondsPerMinute;
    final seconds = totalSeconds % Duration.secondsPerMinute;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${days}d ${two(hours)}h ${two(minutes)}m ${two(seconds)}s';
  }

  String countdownLabelAt(DateTime now) {
    if (!isActive) return 'Offer off';
    final end = effectiveEndsAt;
    if (end == null) return 'No end time set';
    if (now.isAfter(end)) return 'Ended';
    return 'Ends in ${countdownDurationLabel(end.difference(now))}';
  }

  String scheduleStatusLabelAt(DateTime now) {
    if (!isActive) return 'Off';
    if (startsAt != null && now.isBefore(startsAt!)) return 'Scheduled';
    if (!inWindowAt(now)) return 'Ended';
    return 'Live';
  }

  String get scheduleStatusLabel => scheduleStatusLabelAt(DateTime.now());

  Map<String, dynamic> toMap() => <String, dynamic>{
        'title': title,
        'detail': detail,
        'branchIds': branchIds,
        'isActive': isActive,
        'isSample': isSample,
        'startsAt': startsAt?.toUtc().toIso8601String(),
        'endsAt': endsAt?.toUtc().toIso8601String(),
        'productIds': productIds,
        'productNames': productNames,
        'imageUrl': imageUrl,
        'customImageUrl': customImageUrl,
        'imageAsset': imageAsset,
        'offerPrice': offerPrice,
        'discountPercent': discountPercent,
      };

  factory Offer.fromMap(String id, Map<String, dynamic> map) {
    DateTime? parseDate(Object? raw) {
      if (raw is String) return DateTime.tryParse(raw);
      try {
        final value = (raw as dynamic)?.toDate();
        if (value is DateTime) return value;
      } catch (_) {
        // Not a Timestamp-like value.
      }
      return null;
    }

    List<String> stringList(Object? raw) => raw is List
        ? raw
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList()
        : <String>[];
    double? numberValue(Object? raw) =>
        raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}');
    final rawImageUrl = map['imageUrl']?.toString().trim();
    final rawCustomImageUrl = map['customImageUrl']?.toString().trim();
    final rawImageAsset = map['imageAsset']?.toString().trim();
    return Offer(
      id: id,
      title: (map['title'] ?? 'Offer').toString(),
      detail: (map['detail'] ?? '').toString(),
      branchIds: branchIdsFromMap(map),
      isActive: map['isActive'] != false,
      isSample: map['isSample'] == true,
      startsAt: parseDate(map['startsAt']),
      endsAt: parseDate(map['endsAt']),
      productIds: stringList(map['productIds']),
      productNames: stringList(map['productNames']),
      imageUrl: rawImageUrl == null || rawImageUrl.isEmpty ? null : rawImageUrl,
      customImageUrl: rawCustomImageUrl == null || rawCustomImageUrl.isEmpty
          ? null
          : rawCustomImageUrl,
      imageAsset:
          rawImageAsset == null || rawImageAsset.isEmpty ? null : rawImageAsset,
      offerPrice: numberValue(map['offerPrice']),
      discountPercent: numberValue(map['discountPercent']),
    );
  }
}

/// Settings for ONE branch. Firestore: store_settings/cobblebank and
/// store_settings/delahey. The old single store_settings/main doc is
/// no longer read.
class StoreSettings {
  StoreSettings({
    this.branchId = kDefaultBranchId,
    this.isOpen = true,
    this.prepMinutes = 30,
    this.announcement = '',
    int? openHour,
    int? closeHour,
  })  : openHour = openHour ?? branchById(branchId).openHour,
        closeHour = closeHour ?? branchById(branchId).closeHour;

  factory StoreSettings.forBranch(String branchId) =>
      StoreSettings(branchId: branchId);

  final String branchId;
  bool isOpen;
  int prepMinutes;
  String announcement;
  int openHour;
  int closeHour;

  Branch get branch => branchById(branchId);

  bool get openNow {
    if (!isOpen) return false;
    final hour = DateTime.now().hour;
    return hour >= openHour && hour < closeHour;
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'branchId': branchId,
        'isOpen': isOpen,
        'prepMinutes': prepMinutes,
        'announcement': announcement,
        'openHour': openHour,
        'closeHour': closeHour,
      };

  factory StoreSettings.fromMap(String branchId, Map<String, dynamic> map) {
    final branch = branchById(branchId);
    return StoreSettings(
      branchId: branch.id,
      isOpen: map['isOpen'] != false,
      prepMinutes: (map['prepMinutes'] as num?)?.toInt() ?? 30,
      announcement: (map['announcement'] ?? '').toString(),
      openHour: (map['openHour'] as num?)?.toInt() ?? branch.openHour,
      closeHour: (map['closeHour'] as num?)?.toInt() ?? branch.closeHour,
    );
  }
}

/// One stock change, for the Admin stock history.
/// Firestore: stock_movements/{id}, staff read/create only, never
/// updated or deleted (see firestore.rules). Customers cannot read it.
class StockMovement {
  StockMovement({
    required this.id,
    required this.productId,
    required this.productName,
    required this.branchId,
    required this.change,
    required this.newStock,
    required this.reason,
    required this.createdAt,
    this.orderId,
    this.note,
    this.createdBy,
    this.isSample = false,
  });

  final String id;
  final String productId;
  final String productName;
  final String branchId;

  /// Signed change: +5 received, -2 sold on a completed order.
  final int change;

  /// Branch stock after this change. Never below zero.
  final int newStock;
  final String reason;
  final String? orderId;
  final String? note;
  final DateTime createdAt;
  final String? createdBy;
  final bool isSample;

  String get branchName => branchById(branchId).name;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'productName': productName,
        'branchId': branchId,
        'change': change,
        'newStock': newStock,
        'reason': reason,
        'orderId': orderId,
        'note': note,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'createdBy': createdBy,
        'isSample': isSample,
      };

  factory StockMovement.fromMap(String id, Map<String, dynamic> map) {
    DateTime created;
    final rawCreated = map['createdAt'];
    if (rawCreated is String) {
      created = DateTime.tryParse(rawCreated) ?? DateTime.now();
    } else {
      created = DateTime.now();
    }
    return StockMovement(
      id: id,
      productId: (map['productId'] ?? '').toString(),
      productName: (map['productName'] ?? 'Product').toString(),
      branchId: branchById(map['branchId']?.toString()).id,
      change: (map['change'] as num?)?.toInt() ?? 0,
      newStock: (map['newStock'] as num?)?.toInt() ?? 0,
      reason: (map['reason'] ?? 'Manual').toString(),
      orderId: map['orderId']?.toString(),
      note: map['note']?.toString(),
      createdAt: created,
      createdBy: map['createdBy']?.toString(),
      isSample: map['isSample'] == true,
    );
  }
}

/// Default settings for both branches, used in sample mode and as the
/// fallback until Firestore store_settings documents exist.
Map<String, StoreSettings> defaultBranchSettings() {
  return <String, StoreSettings>{
    for (final branch in kBranches)
      branch.id: StoreSettings.forBranch(branch.id),
  };
}

/// Loyalty program settings. Firestore: loyalty_settings/main
/// (public read, staff write). Defaults: earn 1 point per A$1 paid,
/// redeem 200 points = A$10, minimum redeem 200 points, loyalty
/// discount capped at 50% of the cart so an order always has a
/// counter payment and points cannot wipe out a whole basket.
class LoyaltySettings {
  LoyaltySettings({
    this.isEnabled = true,
    this.earnPointsPerDollar = 1,
    this.redeemPoints = 200,
    this.redeemValue = 10,
    this.minimumRedeemPoints = 200,
    this.maximumRedeemPercent = 50,
    this.silverLifetimePoints = 500,
    this.goldLifetimePoints = 1500,
  });

  bool isEnabled;
  double earnPointsPerDollar;
  int redeemPoints;
  double redeemValue;
  int minimumRedeemPoints;
  int maximumRedeemPercent;
  int silverLifetimePoints;
  int goldLifetimePoints;

  String get earnLabel => earnPointsPerDollar ==
          earnPointsPerDollar.roundToDouble()
      ? '${earnPointsPerDollar.toInt()}'
      : '$earnPointsPerDollar';

  /// Whole points earned for an amount actually paid (after discount).
  int pointsForAmount(double paid) {
    if (!isEnabled || paid <= 0) return 0;
    return (paid * earnPointsPerDollar).floor();
  }

  double discountForPoints(int points) {
    if (redeemPoints <= 0 || points <= 0) return 0;
    return points / redeemPoints * redeemValue;
  }

  /// Largest redeemable block for a cart: whole redeem blocks only,
  /// at least the minimum, never above the balance, and the discount
  /// never above maximumRedeemPercent of the cart (or the cart total).
  int maxRedeemPoints({required int balance, required double cartTotal}) {
    if (!isEnabled || redeemPoints <= 0 || redeemValue <= 0) return 0;
    if (balance < minimumRedeemPoints || cartTotal <= 0) return 0;
    final capValue = cartTotal * maximumRedeemPercent / 100;
    final byValue = (capValue / redeemValue).floor() * redeemPoints;
    final byBalance = (balance ~/ redeemPoints) * redeemPoints;
    final maxPoints = byValue < byBalance ? byValue : byBalance;
    return maxPoints >= minimumRedeemPoints ? maxPoints : 0;
  }

  String tierForLifetime(int lifetimePoints) {
    if (lifetimePoints >= goldLifetimePoints) return 'Gold';
    if (lifetimePoints >= silverLifetimePoints) return 'Silver';
    return 'Bronze';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'isEnabled': isEnabled,
        'earnPointsPerDollar': earnPointsPerDollar,
        'redeemPoints': redeemPoints,
        'redeemValue': redeemValue,
        'minimumRedeemPoints': minimumRedeemPoints,
        'maximumRedeemPercent': maximumRedeemPercent,
        'silverLifetimePoints': silverLifetimePoints,
        'goldLifetimePoints': goldLifetimePoints,
      };

  factory LoyaltySettings.fromMap(Map<String, dynamic> map) {
    return LoyaltySettings(
      isEnabled: map['isEnabled'] != false,
      earnPointsPerDollar:
          (map['earnPointsPerDollar'] as num?)?.toDouble() ?? 1,
      redeemPoints: (map['redeemPoints'] as num?)?.toInt() ?? 200,
      redeemValue: (map['redeemValue'] as num?)?.toDouble() ?? 10,
      minimumRedeemPoints:
          (map['minimumRedeemPoints'] as num?)?.toInt() ?? 200,
      maximumRedeemPercent:
          (map['maximumRedeemPercent'] as num?)?.toInt() ?? 50,
      silverLifetimePoints:
          (map['silverLifetimePoints'] as num?)?.toInt() ?? 500,
      goldLifetimePoints:
          (map['goldLifetimePoints'] as num?)?.toInt() ?? 1500,
    );
  }
}

/// One member loyalty account. Firestore: loyalty_accounts/{customerId}
/// where customerId is the Firebase UID for real members.
class LoyaltyAccount {
  LoyaltyAccount({
    required this.customerId,
    required this.memberId,
    required this.name,
    this.email = '',
    this.phone = '',
    this.homeBranchId = kDefaultBranchId,
    this.pointsBalance = 0,
    this.lifetimePoints = 0,
    this.isSample = false,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  final String customerId;

  /// Human member card number shown on the card / QR-like code,
  /// e.g. KF-M-1001. Staff can type it if scanning is unavailable.
  final String memberId;
  String name;
  String email;
  String phone;
  String homeBranchId;
  int pointsBalance;

  /// All points ever earned (plus positive adjustments). Drives tier;
  /// redeeming does not reduce lifetime points or tier.
  int lifetimePoints;
  final bool isSample;
  DateTime updatedAt;

  String tier(LoyaltySettings settings) =>
      settings.tierForLifetime(lifetimePoints);

  Map<String, dynamic> toMap() => <String, dynamic>{
        'memberId': memberId,
        'name': name,
        'email': email,
        'phone': phone,
        'homeBranchId': homeBranchId,
        'pointsBalance': pointsBalance,
        'lifetimePoints': lifetimePoints,
        'isSample': isSample,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory LoyaltyAccount.fromMap(String customerId, Map<String, dynamic> map) {
    final rawUpdated = map['updatedAt'];
    return LoyaltyAccount(
      customerId: customerId,
      memberId: (map['memberId'] ?? 'KF-M-$customerId').toString(),
      name: (map['name'] ?? 'Member').toString(),
      email: (map['email'] ?? '').toString(),
      phone: (map['phone'] ?? '').toString(),
      homeBranchId: branchById(map['homeBranchId']?.toString()).id,
      pointsBalance: (map['pointsBalance'] as num?)?.toInt() ?? 0,
      lifetimePoints: (map['lifetimePoints'] as num?)?.toInt() ?? 0,
      isSample: map['isSample'] == true,
      updatedAt: rawUpdated is String
          ? DateTime.tryParse(rawUpdated) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

/// One loyalty points movement. Firestore: loyalty_transactions/{id}.
/// Order-linked entries use deterministic ids (earn-<orderId>,
/// redeem-<orderId>, restore-<orderId>, reverse-<orderId>) so the
/// same order can never earn or redeem twice. Every entry is tagged
/// with the branch where it happened. Entries are never edited.
class LoyaltyTransaction {
  LoyaltyTransaction({
    required this.id,
    required this.customerId,
    required this.memberId,
    required this.type,
    required this.points,
    required this.balanceAfter,
    required this.branchId,
    required this.reason,
    required this.createdAt,
    this.orderId,
    this.createdBy,
    this.isSample = false,
  });

  final String id;
  final String customerId;
  final String memberId;

  /// earn | redeem | adjust | restore | reverse
  final String type;

  /// Signed points: positive adds, negative deducts.
  final int points;
  final int balanceAfter;
  final String branchId;
  final String reason;
  final String? orderId;
  final DateTime createdAt;
  final String? createdBy;
  final bool isSample;

  String get branchName => branchById(branchId).name;

  String get typeLabel {
    switch (type) {
      case 'earn':
        return 'Earned';
      case 'redeem':
        return 'Redeemed';
      case 'restore':
        return 'Restored';
      case 'reverse':
        return 'Reversed';
      default:
        return 'Adjustment';
    }
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'customerId': customerId,
        'memberId': memberId,
        'type': type,
        'points': points,
        'balanceAfter': balanceAfter,
        'branchId': branchId,
        'reason': reason,
        'orderId': orderId,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'createdBy': createdBy,
        'isSample': isSample,
      };

  factory LoyaltyTransaction.fromMap(
      String id, Map<String, dynamic> map) {
    final rawCreated = map['createdAt'];
    return LoyaltyTransaction(
      id: id,
      customerId: (map['customerId'] ?? '').toString(),
      memberId: (map['memberId'] ?? '').toString(),
      type: (map['type'] ?? 'adjust').toString(),
      points: (map['points'] as num?)?.toInt() ?? 0,
      balanceAfter: (map['balanceAfter'] as num?)?.toInt() ?? 0,
      branchId: branchById(map['branchId']?.toString()).id,
      reason: (map['reason'] ?? '').toString(),
      orderId: map['orderId']?.toString(),
      createdAt: rawCreated is String
          ? DateTime.tryParse(rawCreated) ?? DateTime.now()
          : DateTime.now(),
      createdBy: map['createdBy']?.toString(),
      isSample: map['isSample'] == true,
    );
  }
}

/// ---- POS terminal (v7, Admin app) ----
/// Firestore: pos_sales/{id}, staff only. A completed POS sale is a
/// paid in-store sale record (separate from pickup orders so packing
/// flow and dashboard order counts are not polluted). EFTPOS, Zeller
/// and Square are external-terminal records until the merchant API is
/// connected server-side: the app never taps/reads bank cards and it
/// never marks an API charge successful by itself.

double posRoundMoney(double value) => (value * 100).round() / 100;

/// Change due for cash tendered against an amount owing.
double posChangeDue({required double owing, required double tendered}) {
  final change = tendered - owing;
  return change <= 0 ? 0 : posRoundMoney(change);
}

/// True when payments cover the total (1 cent tolerance).
bool posPaymentsCover(double total, List<PosPayment> payments) {
  final paid = payments
      .where((payment) => payment.isApproved)
      .fold(0.0, (sum, payment) => sum + payment.amount);
  return paid + 0.001 >= total;
}

/// Payment providers available at the POS. IDs are stored in
/// pos_sales payments; labels are shown to staff/customers.
const Map<String, String> kPosPaymentProviders = <String, String>{
  'stripe': 'Stripe (online card)',
  'cash': 'Cash',
  'external_eftpos': 'External EFTPOS',
  'zeller': 'Zeller',
  'square': 'Square',
  'bank_transfer': 'Bank transfer',
  'other': 'Other',
};

String posProviderLabel(String provider) =>
    kPosPaymentProviders[provider] ??
    (provider == 'card_external' ? 'External EFTPOS' : provider);

String posNormaliseProvider(String? value) {
  final provider = (value ?? 'cash').trim();
  if (provider == 'card_external' || provider == 'card') {
    return 'external_eftpos';
  }
  return kPosPaymentProviders.containsKey(provider) ? provider : 'other';
}

/// Mask a terminal reference/auth code for receipts: keep last 4 only.
String posMaskReference(String? value) {
  final clean = (value ?? '').trim();
  if (clean.isEmpty) return '';
  if (clean.length <= 4) return '****';
  return '****${clean.substring(clean.length - 4)}';
}

/// Totals by provider for approved payments in completed/refunded
/// sales supplied by the caller. Keys use normalised provider IDs.
Map<String, double> posProviderTotals(Iterable<PosSale> sales) {
  final totals = <String, double>{};
  for (final sale in sales) {
    for (final payment in sale.payments.where((item) => item.isApproved)) {
      totals[payment.provider] =
          posRoundMoney((totals[payment.provider] ?? 0) + payment.amount);
    }
  }
  return totals;
}

/// Per-device POS provider setting. Credentials are deliberately not
/// stored here: Square/Zeller API keys and OAuth tokens belong on a
/// server, never in the Flutter app or Firestore client documents.
class PosProviderConfig {
  PosProviderConfig({
    required this.provider,
    this.enabled = true,
    this.terminalName = '',
    this.integrationMode = 'manual_external',
  });

  final String provider;
  bool enabled;
  String terminalName;

  /// manual_external | api_setup_required | api_connected
  /// v7 only creates manual_external records. api_connected is reserved
  /// for a future server integration and is never set by the client.
  String integrationMode;

  String get label => posProviderLabel(provider);
  bool get needsMerchantSetup =>
      provider == 'zeller' || provider == 'square' || provider == 'stripe';

  Map<String, dynamic> toMap() => <String, dynamic>{
        'provider': provider,
        'enabled': enabled,
        'terminalName': terminalName,
        'integrationMode': integrationMode,
      };

  factory PosProviderConfig.fromMap(Map<String, dynamic> map) =>
      PosProviderConfig(
        provider: posNormaliseProvider(map['provider']?.toString()),
        enabled: map['enabled'] != false,
        terminalName: (map['terminalName'] ?? '').toString(),
        integrationMode:
            (map['integrationMode'] ?? 'manual_external').toString(),
      );
}

List<PosProviderConfig> defaultPosProviderConfigs() =>
    <PosProviderConfig>[
      PosProviderConfig(
        provider: 'stripe',
        terminalName: 'Stripe test mode',
        integrationMode: 'api_setup_required',
      ),
      PosProviderConfig(provider: 'cash', terminalName: 'Cash drawer'),
      PosProviderConfig(
        provider: 'external_eftpos',
        terminalName: 'Counter EFTPOS',
      ),
      PosProviderConfig(provider: 'zeller', terminalName: 'Zeller Terminal'),
      PosProviderConfig(provider: 'square', terminalName: 'Square Terminal'),
      PosProviderConfig(provider: 'bank_transfer', terminalName: 'Bank account'),
      PosProviderConfig(provider: 'other', terminalName: 'Other method'),
    ];

class PosSaleItem {
  PosSaleItem({
    this.productId,
    required this.name,
    required this.unit,
    required this.unitPrice,
    required this.qty,
    this.isWeighed = false,
    this.isManual = false,
  });

  /// Null for weighed/manual lines with no catalog product.
  final String? productId;
  final String name;
  final String unit;
  final double unitPrice;

  /// Whole units, or kilograms for weighed lines (e.g. 0.75).
  double qty;
  final bool isWeighed;
  final bool isManual;

  double get lineTotal => posRoundMoney(unitPrice * qty);

  String get qtyLabel {
    if (isWeighed) return '${qty.toStringAsFixed(3)} kg';
    return qty == qty.roundToDouble() ? '${qty.toInt()}' : '$qty';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'productId': productId,
        'name': name,
        'unit': unit,
        'unitPrice': unitPrice,
        'qty': qty,
        'isWeighed': isWeighed,
        'isManual': isManual,
      };

  factory PosSaleItem.fromMap(Map<String, dynamic> map) => PosSaleItem(
        productId: map['productId']?.toString(),
        name: (map['name'] ?? 'Item').toString(),
        unit: (map['unit'] ?? '').toString(),
        unitPrice: (map['unitPrice'] as num?)?.toDouble() ?? 0,
        qty: (map['qty'] as num?)?.toDouble() ?? 1,
        isWeighed: map['isWeighed'] == true,
        isManual: map['isManual'] == true,
      );
}

class PosPayment {
  PosPayment({
    required String method,
    required this.amount,
    this.tendered,
    this.reference,
    this.authCode,
    this.status = 'approved',
    this.terminalName,
    this.integrationMode = 'manual_external',
    this.attempts = 1,
  }) : method = posNormaliseProvider(method);

  /// cash | external_eftpos | zeller | square | bank_transfer | other
  /// Legacy card_external is normalised to external_eftpos.
  final String method;

  String get provider => method;

  /// Amount applied to the sale total (change already excluded).
  final double amount;

  /// Cash handed over, when method is cash.
  final double? tendered;

  /// Terminal/bank receipt reference. Receipts show it masked.
  final String? reference;

  /// Terminal authorisation code, when supplied. Receipts mask it.
  final String? authCode;

  /// approved | declined | pending | cancelled
  final String status;
  final String? terminalName;

  /// manual_external until a merchant API is connected server-side.
  final String integrationMode;
  final int attempts;

  bool get isApproved => status == 'approved';
  bool get isCash => method == 'cash';
  String get maskedReference => posMaskReference(reference);
  String get maskedAuthCode => posMaskReference(authCode);

  double get change => tendered == null
      ? 0
      : posChangeDue(owing: amount, tendered: tendered!);

  String get methodLabel => posProviderLabel(method);

  Map<String, dynamic> toMap() => <String, dynamic>{
        'method': method,
        'provider': provider,
        'amount': amount,
        'tendered': tendered,
        'reference': reference,
        'authCode': authCode,
        'status': status,
        'terminalName': terminalName,
        'integrationMode': integrationMode,
        'attempts': attempts,
      };

  factory PosPayment.fromMap(Map<String, dynamic> map) => PosPayment(
        method: posNormaliseProvider(
          (map['provider'] ?? map['method'])?.toString(),
        ),
        amount: (map['amount'] as num?)?.toDouble() ?? 0,
        tendered: (map['tendered'] as num?)?.toDouble(),
        reference: map['reference']?.toString(),
        authCode: map['authCode']?.toString(),
        status: (map['status'] ?? 'approved').toString(),
        terminalName: map['terminalName']?.toString(),
        integrationMode:
            (map['integrationMode'] ?? 'manual_external').toString(),
        attempts: (map['attempts'] as num?)?.toInt() ?? 1,
      );
}

class PosSale {
  PosSale({
    required this.id,
    required this.receiptNo,
    required this.branchId,
    required this.items,
    required this.subtotal,
    required this.discountAmount,
    required this.loyaltyDiscount,
    required this.total,
    required this.payments,
    required this.createdAt,
    this.status = 'completed',
    this.customerId,
    this.memberId,
    this.memberName,
    this.loyaltyPointsRedeemed = 0,
    this.loyaltyPointsEarned = 0,
    this.loyaltyRedeemApplied = false,
    this.loyaltyRedeemRestored = false,
    this.loyaltyEarnApplied = false,
    this.loyaltyEarnReversed = false,
    this.stockDeducted = false,
    Map<String, int>? stockDeductedQty,
    this.cashier,
    this.isSample = false,
    this.isOffline = false,
    this.voidReason,
    this.voidedBy,
    this.voidedAt,
  }) : stockDeductedQty = stockDeductedQty ?? <String, int>{};

  final String id;
  final String receiptNo;
  final String branchId;
  final List<PosSaleItem> items;
  final double subtotal;
  final double discountAmount;
  final double loyaltyDiscount;
  final double total;
  final List<PosPayment> payments;
  final DateTime createdAt;

  /// completed | voided | refunded
  String status;
  final String? customerId;
  final String? memberId;
  final String? memberName;
  int loyaltyPointsRedeemed;
  int loyaltyPointsEarned;
  bool loyaltyRedeemApplied;
  bool loyaltyRedeemRestored;
  bool loyaltyEarnApplied;
  bool loyaltyEarnReversed;
  bool stockDeducted;
  Map<String, int> stockDeductedQty;
  final String? cashier;
  final bool isSample;

  /// Completed in sample/offline mode on this device only.
  final bool isOffline;
  String? voidReason;
  String? voidedBy;
  DateTime? voidedAt;

  Branch get branch => branchById(branchId);
  bool get isCompleted => status == 'completed';
  double get cashPaid => payments
      .where((payment) => payment.method == 'cash')
      .fold(0.0, (sum, payment) => sum + payment.amount);
  double get cardPaid => payments
      .where((payment) => payment.method != 'cash' && payment.isApproved)
      .fold(0.0, (sum, payment) => sum + payment.amount);
  Map<String, double> get providerTotals => posProviderTotals(<PosSale>[this]);
  double get changeGiven =>
      payments.fold(0.0, (sum, payment) => sum + payment.change);
  String get paymentLabel {
    final methods = payments.map((payment) => payment.method).toSet();
    if (methods.length > 1) return 'Split payment';
    return payments.isEmpty ? '-' : payments.first.methodLabel;
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'receiptNo': receiptNo,
        'branchId': branchId,
        'items': items.map((item) => item.toMap()).toList(),
        'subtotal': subtotal,
        'discountAmount': discountAmount,
        'loyaltyDiscount': loyaltyDiscount,
        'total': total,
        'payments': payments.map((payment) => payment.toMap()).toList(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        'status': status,
        'customerId': customerId,
        'memberId': memberId,
        'memberName': memberName,
        'loyaltyPointsRedeemed': loyaltyPointsRedeemed,
        'loyaltyPointsEarned': loyaltyPointsEarned,
        'loyaltyRedeemApplied': loyaltyRedeemApplied,
        'loyaltyRedeemRestored': loyaltyRedeemRestored,
        'loyaltyEarnApplied': loyaltyEarnApplied,
        'loyaltyEarnReversed': loyaltyEarnReversed,
        'stockDeducted': stockDeducted,
        'stockDeductedQty': stockDeductedQty,
        'cashier': cashier,
        'isSample': isSample,
        'isOffline': isOffline,
        'voidReason': voidReason,
        'voidedBy': voidedBy,
        'voidedAt': voidedAt?.toUtc().toIso8601String(),
      };

  factory PosSale.fromMap(String id, Map<String, dynamic> map) {
    final items = <PosSaleItem>[];
    final rawItems = map['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          items.add(PosSaleItem.fromMap(Map<String, dynamic>.from(raw)));
        }
      }
    }
    final payments = <PosPayment>[];
    final rawPayments = map['payments'];
    if (rawPayments is List) {
      for (final raw in rawPayments) {
        if (raw is Map) {
          payments.add(PosPayment.fromMap(Map<String, dynamic>.from(raw)));
        }
      }
    }
    final deductedQty = <String, int>{};
    final rawDeducted = map['stockDeductedQty'];
    if (rawDeducted is Map) {
      rawDeducted.forEach((key, value) {
        deductedQty[key.toString()] = (value as num?)?.toInt() ?? 0;
      });
    }
    DateTime parseDate(Object? raw) => raw is String
        ? DateTime.tryParse(raw) ?? DateTime.now()
        : DateTime.now();
    return PosSale(
      id: id,
      receiptNo: (map['receiptNo'] ?? id).toString(),
      branchId: branchById(map['branchId']?.toString()).id,
      items: items,
      subtotal: (map['subtotal'] as num?)?.toDouble() ?? 0,
      discountAmount: (map['discountAmount'] as num?)?.toDouble() ?? 0,
      loyaltyDiscount: (map['loyaltyDiscount'] as num?)?.toDouble() ?? 0,
      total: (map['total'] as num?)?.toDouble() ?? 0,
      payments: payments,
      createdAt: parseDate(map['createdAt']),
      status: (map['status'] ?? 'completed').toString(),
      customerId: map['customerId']?.toString(),
      memberId: map['memberId']?.toString(),
      memberName: map['memberName']?.toString(),
      loyaltyPointsRedeemed:
          (map['loyaltyPointsRedeemed'] as num?)?.toInt() ?? 0,
      loyaltyPointsEarned:
          (map['loyaltyPointsEarned'] as num?)?.toInt() ?? 0,
      loyaltyRedeemApplied: map['loyaltyRedeemApplied'] == true,
      loyaltyRedeemRestored: map['loyaltyRedeemRestored'] == true,
      loyaltyEarnApplied: map['loyaltyEarnApplied'] == true,
      loyaltyEarnReversed: map['loyaltyEarnReversed'] == true,
      stockDeducted: map['stockDeducted'] == true,
      stockDeductedQty: deductedQty,
      cashier: map['cashier']?.toString(),
      isSample: map['isSample'] == true,
      isOffline: map['isOffline'] == true,
      voidReason: map['voidReason']?.toString(),
      voidedBy: map['voidedBy']?.toString(),
      voidedAt:
          map['voidedAt'] == null ? null : parseDate(map['voidedAt']),
    );
  }
}


// ---- Delhi Nights parity: gift cards, promos, referral,
// notifications and reviews (v26). Stripe gift-card purchase is
// TEST simulation only until a server verifies PaymentIntent and
// creates the card; never store card numbers in the app/Firestore.
class GiftCard {
  GiftCard({required this.code, required this.initialAmount, required this.balance, this.ownerId='', this.ownerEmail='', this.recipientName='', this.branchId='both', this.isActive=true, this.source='admin', this.paymentStatus='admin_created', DateTime? createdAt, this.history=const <String>[]}) : createdAt=createdAt??DateTime.now();
  final String code; final double initialAmount; double balance; String ownerId; String ownerEmail; String recipientName; String branchId; bool isActive; String source; String paymentStatus; final DateTime createdAt; List<String> history;
  bool get usable => isActive && balance>0;
  Map<String,dynamic> toMap()=>{'code':code,'initialAmount':initialAmount,'balance':balance,'ownerId':ownerId,'ownerEmail':ownerEmail,'recipientName':recipientName,'branchId':branchId,'isActive':isActive,'source':source,'paymentStatus':paymentStatus,'createdAt':createdAt.toIso8601String(),'history':history};
  factory GiftCard.fromMap(String id,Map<String,dynamic> m)=>GiftCard(code:(m['code']??id).toString(),initialAmount:(m['initialAmount'] as num?)?.toDouble()??0,balance:(m['balance'] as num?)?.toDouble()??0,ownerId:(m['ownerId']??'').toString(),ownerEmail:(m['ownerEmail']??'').toString(),recipientName:(m['recipientName']??'').toString(),branchId:(m['branchId']??m['branch']??'both').toString(),isActive:m['isActive']!=false,source:(m['source']??'admin').toString(),paymentStatus:(m['paymentStatus']??'').toString(),createdAt:DateTime.tryParse((m['createdAt']??'').toString()),history:((m['history'] as List?)??[]).map((e)=>e.toString()).toList());
}
bool promoActiveValue(Map<String,dynamic> m){final v=m['isActive']??m['active']; if(v is bool) return v; if(v is num) return v!=0; if(v is String) return v.trim().toLowerCase()!='false' && v.trim()!='0'; return true;}
String normalizePromoCode(String raw) => raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
class PromoCode {
  PromoCode({required this.code,required this.title,this.percentOff=0,this.amountOff=0,this.minimumSpend=0,this.branchId='both',this.isActive=true,this.maxUses=0,this.usedCount=0,DateTime? expiresAt}) : expiresAt=expiresAt??DateTime.now().add(const Duration(days:365));
  final String code; String title; double percentOff; double amountOff; double minimumSpend; String branchId; bool isActive; int maxUses; int usedCount; DateTime expiresAt;
  bool validFor(double subtotal,String branch)=>isActive && DateTime.now().isBefore(expiresAt) && subtotal>=minimumSpend && (branchId=='both'||branchId==branch) && (maxUses==0||usedCount<maxUses);
  double discountFor(double subtotal){var d=amountOff+subtotal*percentOff/100; return d>subtotal?subtotal:d;}
  String get label=>percentOff>0?'${percentOff.toStringAsFixed(0)}% off':'A\$${amountOff.toStringAsFixed(2)} off';
  Map<String,dynamic> toMap()=>{'code':code,'title':title,'percentOff':percentOff,'amountOff':amountOff,'minimumSpend':minimumSpend,'branchId':branchId,'isActive':isActive,'active':isActive,'maxUses':maxUses,'usedCount':usedCount,'expiresAt':expiresAt.toIso8601String()};
  factory PromoCode.fromMap(String id,Map<String,dynamic> m)=>PromoCode(code:normalizePromoCode((m['code']??id).toString()),title:(m['title']??'Promo').toString(),percentOff:(m['percentOff'] as num?)?.toDouble()??0,amountOff:(m['amountOff'] as num?)?.toDouble()??0,minimumSpend:(m['minimumSpend'] as num?)?.toDouble()??0,branchId:(m['branchId']??m['branch']??'both').toString().trim().toLowerCase(),isActive:promoActiveValue(m),maxUses:(m['maxUses'] as num?)?.toInt()??0,usedCount:(m['usedCount'] as num?)?.toInt()??0,expiresAt:DateTime.tryParse((m['expiresAt']??m['endAt']??m['expiry']??'').toString()));
}
class ReferralRecord {
  ReferralRecord({required this.id,required this.referrerCode,required this.friendId,this.friendEmail='',this.status='pending',this.friendPoints=100,this.referrerPoints=200,DateTime? createdAt}) : createdAt=createdAt??DateTime.now();
  final String id; final String referrerCode; final String friendId; String friendEmail; String status; int friendPoints; int referrerPoints; final DateTime createdAt;
  Map<String,dynamic> toMap()=>{'referrerCode':referrerCode,'friendId':friendId,'friendEmail':friendEmail,'status':status,'friendPoints':friendPoints,'referrerPoints':referrerPoints,'createdAt':createdAt.toIso8601String()};
  factory ReferralRecord.fromMap(String id,Map<String,dynamic> m)=>ReferralRecord(id:id,referrerCode:(m['referrerCode']??'').toString(),friendId:(m['friendId']??'').toString(),friendEmail:(m['friendEmail']??'').toString(),status:(m['status']??'pending').toString(),friendPoints:(m['friendPoints'] as num?)?.toInt()??100,referrerPoints:(m['referrerPoints'] as num?)?.toInt()??200,createdAt:DateTime.tryParse((m['createdAt']??'').toString()));
}
class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    this.branchId = 'both',
    this.isActive = true,
    this.customerId = '',
    this.type = 'announcement',
    this.productId = '',
    this.productName = '',
    this.requestId = '',
    this.promoCode = '',
    this.minimumSpend = 0,
    this.expiresAt,
    this.isRead = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();
  final String id;
  String title;
  String body;
  String branchId;
  bool isActive;

  /// Empty for a public announcement. Targeted back-in-stock alerts
  /// live in customer_notifications and carry the customer's uid.
  String customerId;
  String type;
  String productId;
  String productName;
  String requestId;
  String promoCode;
  double minimumSpend;
  DateTime? expiresAt;
  bool isRead;
  final DateTime createdAt;

  bool get isBackInStock => type == 'back_in_stock';
  bool get isPromo => type == 'promo' && promoCode.isNotEmpty;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'title': title,
        'body': body,
        'branchId': branchId,
        'isActive': isActive,
        'customerId': customerId,
        'type': type,
        'productId': productId,
        'productName': productName,
        'requestId': requestId,
        'promoCode': promoCode,
        'minimumSpend': minimumSpend,
        'expiresAt': expiresAt?.toUtc().toIso8601String(),
        'isRead': isRead,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory AppNotification.fromMap(String id, Map<String, dynamic> m) =>
      AppNotification(
        id: id,
        title: (m['title'] ?? '').toString(),
        body: (m['body'] ?? '').toString(),
        branchId: (m['branchId'] ?? m['branch'] ?? 'both').toString(),
        isActive: m['isActive'] != false,
        customerId: (m['customerId'] ?? '').toString(),
        type: (m['type'] ?? 'announcement').toString(),
        productId: (m['productId'] ?? '').toString(),
        productName: (m['productName'] ?? '').toString(),
        requestId: (m['requestId'] ?? '').toString(),
        promoCode: normalizePromoCode((m['promoCode'] ?? '').toString()),
        minimumSpend: (m['minimumSpend'] as num?)?.toDouble() ?? 0,
        expiresAt: DateTime.tryParse((m['expiresAt'] ?? '').toString()),
        isRead: m['isRead'] == true,
        createdAt: DateTime.tryParse((m['createdAt'] ?? '').toString()),
      );
}
class ShopReview {
  ShopReview({required this.id,required this.customerId,required this.customerName,required this.rating,required this.text,this.branchId=kDefaultBranchId,this.status='approved',this.adminReply='',DateTime? createdAt}) : createdAt=createdAt??DateTime.now();
  final String id; final String customerId; String customerName; int rating; String text; String branchId; String status; String adminReply; final DateTime createdAt;
  Map<String,dynamic> toMap()=>{'customerId':customerId,'customerName':customerName,'rating':rating,'text':text,'branchId':branchId,'status':status,'adminReply':adminReply,'createdAt':createdAt.toIso8601String()};
  factory ShopReview.fromMap(String id,Map<String,dynamic> m)=>ShopReview(id:id,customerId:(m['customerId']??'').toString(),customerName:(m['customerName']??'Customer').toString(),rating:(m['rating'] as num?)?.toInt()??5,text:(m['text']??'').toString(),branchId:(m['branchId']??kDefaultBranchId).toString(),status:(m['status']??'approved').toString(),adminReply:(m['adminReply']??'').toString(),createdAt:DateTime.tryParse((m['createdAt']??'').toString()));
}


// ---- Shelf label + loyalty Wallet helpers (v27) ----
// Shelf style from Ramesh photo: huge dollars, cents superscript,
// black unit-price strip, name/unit centre, barcode right.

String shelfPriceDollars(double price) =>
    price.abs().floor().toString();
String shelfPriceCents(double price) =>
    ((price.abs() * 100).round() % 100).toString().padLeft(2, '0');

/// Unit price for shelf strip. Parses unit first, then product name
/// (e.g. "567gram", "10 kg", "5 pc"). Returns '' if not parseable.
String unitPriceLabel(double price, String unit, {String name = ''}) {
  if (price <= 0) return '';
  final sources = <String>[unit, name];
  for (final source in sources) {
    final text = source.toLowerCase().replaceAll(',', '');
    final match = RegExp(
      r'(\d+(?:\.\d+)?)\s*(kg|g|gram|grams|ml|l|litre|litres|liter|liters|pc|pcs|piece|pieces|pack|each)\b',
    ).firstMatch(text);
    if (match == null) continue;
    final qty = double.tryParse(match.group(1)!) ?? 0;
    if (qty <= 0) continue;
    final kind = match.group(2)!;
    if (kind == 'g' || kind == 'gram' || kind == 'grams') {
      return '\$${(price / qty * 100).toStringAsFixed(2)} per 100g';
    }
    if (kind == 'kg') {
      return qty < 1
          ? '\$${(price / (qty * 1000) * 100).toStringAsFixed(2)} per 100g'
          : '\$${(price / qty).toStringAsFixed(2)} per kg';
    }
    if (kind == 'ml') {
      return '\$${(price / qty * 100).toStringAsFixed(2)} per 100ml';
    }
    if (kind == 'l' || kind.startsWith('lit')) {
      return qty < 1
          ? '\$${(price / (qty * 1000) * 100).toStringAsFixed(2)} per 100ml'
          : '\$${(price / qty).toStringAsFixed(2)} per litre';
    }
    // pc / piece / pack / each
    if (qty > 1) {
      return '\$${(price / qty).toStringAsFixed(2)} each';
    }
    return '\$${price.toStringAsFixed(2)} each';
  }
  final u = unit.trim().toLowerCase();
  if (u == 'kg') return '\$${price.toStringAsFixed(2)} per kg';
  if (u == 'each' || u == 'pack' || u == 'pc') {
    return '\$${price.toStringAsFixed(2)} each';
  }
  return '';
}

/// Deterministic member barcode (in-store EAN-13, prefix 29 so it
/// never collides with product labels prefix 20). Same code in
/// Customer Wallet, Apple Wallet pass and Admin POS scan lookup.
String memberBarcodeCode(String memberId) {
  var hash = 0x811c9dc5;
  for (final unit in 'member:$memberId'.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final body = '29${hash.toString().padLeft(10, '0')}';
  return '$body${ean13CheckDigit(body)}';
}

/// Short redemption code shown in Wallet (like Flybuys). Derived
/// from member id; staff still verify points balance in POS/Admin.
String memberRedemptionCode(String memberId) {
  var hash = 0;
  for (final unit in 'redeem:$memberId'.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return (1000 + hash % 9000).toString();
}

double loyaltyPointsWorth(int points, LoyaltySettings settings) =>
    settings.discountForPoints(points);

/// Apple Wallet pass data (pass.json shape). Real .pkpass must be
/// signed on a server with Pass Type ID certificate + WWDR cert;
/// never sign in app or store cert/private key in app/Firestore.
class AppleWalletConfig {
  const AppleWalletConfig();
  static const String passTypeIdentifier = ''; // e.g. pass.com.kisaanfoods.loyalty
  static const String teamIdentifier = ''; // Apple Developer Team ID
  static const String passEndpoint = ''; // https server returning signed .pkpass
  static bool get isConfigured =>
      passTypeIdentifier.isNotEmpty &&
      teamIdentifier.isNotEmpty &&
      passEndpoint.isNotEmpty;
}

Map<String, dynamic> appleWalletPassPayload(
  LoyaltyAccount account,
  LoyaltySettings settings,
) {
  final barcode = memberBarcodeCode(account.memberId);
  return <String, dynamic>{
    'formatVersion': 1,
    'passTypeIdentifier': AppleWalletConfig.passTypeIdentifier,
    'teamIdentifier': AppleWalletConfig.teamIdentifier,
    'organizationName': 'Kisaan Foods',
    'description': 'Kisaan Foods loyalty card',
    'serialNumber': account.memberId,
    'logoText': 'Kisaan Foods',
    'foregroundColor': 'rgb(255,255,255)',
    'backgroundColor': 'rgb(23,61,42)',
    'labelColor': 'rgb(243,232,200)',
    'storeCard': <String, dynamic>{
      'primaryFields': <Map<String, dynamic>>[
        <String, dynamic>{
          'key': 'points',
          'label': 'POINTS',
          'value': account.pointsBalance,
        },
      ],
      'secondaryFields': <Map<String, dynamic>>[
        <String, dynamic>{
          'key': 'member',
          'label': 'MEMBER',
          'value': account.name,
        },
        <String, dynamic>{
          'key': 'worth',
          'label': 'WORTH',
          'value': money(loyaltyPointsWorth(account.pointsBalance, settings)),
        },
      ],
      'auxiliaryFields': <Map<String, dynamic>>[
        <String, dynamic>{
          'key': 'memberId',
          'label': 'MEMBER NUMBER',
          'value': account.memberId,
        },
        <String, dynamic>{
          'key': 'redemption',
          'label': 'REDEMPTION CODE',
          'value': memberRedemptionCode(account.memberId),
        },
      ],
    },
    'barcodes': <Map<String, dynamic>>[
      <String, dynamic>{
        'format': 'PKBarcodeFormatCode128',
        'message': barcode,
        'messageEncoding': 'iso-8859-1',
        'altText': barcode,
      },
    ],
    'barcode': <String, dynamic>{
      'format': 'PKBarcodeFormatCode128',
      'message': barcode,
      'messageEncoding': 'iso-8859-1',
      'altText': barcode,
    },
  };
}
