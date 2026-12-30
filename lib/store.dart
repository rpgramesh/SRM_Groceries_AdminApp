// Admin app state. Sample mode until Kisaan Foods Firebase is configured
// (see firebase_options.dart). When configured, entry requires Google sign-in
// plus a staff/{uid} document with role "manager" or "staff" - the gate is
// enforced here and again by firestore.rules. Sample mode is clearly
// labelled and must never be treated as secure.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'bill_parser.dart';
import 'desktop_support.dart';
import 'firebase_options.dart';
import 'models.dart';
import 'new_order_alert.dart';
import 'operations_models.dart';
import 'payment_config.dart';
import 'product_images.dart';
import 'sample_data.dart';

class AdminStore extends ChangeNotifier {
  AdminStore() {
    if (!kFirebaseConfigured) {
      products = sampleProducts();
      offers = sampleOffers();
      orders = sampleOrders();
      stockMovements = sampleStockMovements();
      loyaltyAccounts = sampleLoyaltyAccounts();
      loyaltyTransactions = sampleLoyaltyTransactions();
      posSales = samplePosSales();
      _seedSampleOperations();
    }
    _loadPaymentProviderSettings();
    _loadNewOrderSoundSetting();
    _loadTrustedTerminal();
    _restoreSession();
    if (kFirebaseConfigured) {
      _startFirestore();
    }
  }

  List<Product> products = <Product>[];
  List<Offer> offers = <Offer>[];

  /// Built-in defaults merged with live Firestore `categories`.
  List<ShopCategory> categories = defaultShopCategories();
  bool categoriesFromFirestore = false;
  String? categoriesError;

  List<ShopCategory> get activeCategories =>
      categories.where((category) => category.isActive).toList();

  List<String> get activeCategoryNames =>
      categoryNamesFromCategoriesAndProducts(categories, products);

  /// Every category Admin may filter by: active, disabled and any
  /// product category that has no category document yet.
  List<String> get allCategoryNames =>
      categoryNamesFromCategoriesAndProducts(
        categories,
        products,
        includeDisabled: true,
      );

  /// Dropdown choices for Add/Edit product: active categories, plus the
  /// product's current category if it was disabled/unknown so editing
  /// an existing product never breaks or silently recategorises it.
  List<String> categoryNamesForProduct(String? current) {
    final names = activeCategoryNames;
    final value = (current ?? '').trim();
    if (value.isNotEmpty &&
        !names.any((name) =>
            normalizeCategoryName(name) == normalizeCategoryName(value))) {
      return <String>[value, ...names];
    }
    return names;
  }

  ShopCategory? categoryByName(String name) {
    for (final category in categories) {
      if (normalizeCategoryName(category.name) ==
          normalizeCategoryName(name)) {
        return category;
      }
    }
    return null;
  }

  String categoryEmojiFor(String name) =>
      categoryIconEmoji(name, categoryByName(name)?.emoji);

  int productCountForCategory(String name) => products
      .where((product) =>
          normalizeCategoryName(product.category) ==
          normalizeCategoryName(name))
      .length;

  /// Add/edit/disable a category. Editing a built-in default writes a
  /// Firestore override document. Renaming updates only the category
  /// label on products in that category; price/stock/barcodes and all
  /// other product data stay unchanged. Returns an error or null.
  Future<String?> saveCategory(
    ShopCategory category, {
    String? previousName,
  }) async {
    final name = category.name.trim();
    if (name.isEmpty) return 'Enter a category name.';
    if (normalizeCategoryName(name) == 'all') {
      return 'All is reserved for the filter chip.';
    }
    final duplicate = categories.any((item) =>
        item.id != category.id &&
        normalizeCategoryName(item.name) == normalizeCategoryName(name));
    if (duplicate) return 'A category with this name already exists.';

    var id = category.id.trim();
    if (id.isEmpty) id = categorySlug(name);
    if (previousName == null &&
        categories.any((item) => item.id == id)) {
      var suffix = 2;
      while (categories.any((item) => item.id == '$id-$suffix')) {
        suffix++;
      }
      id = '$id-$suffix';
    }
    final saved = category.copyWith(
      id: id,
      name: name,
      emoji: category.emoji.trim().isEmpty ? '🛒' : category.emoji.trim(),
    );
    final oldName = (previousName ?? '').trim();
    final renamed = oldName.isNotEmpty &&
        normalizeCategoryName(oldName) != normalizeCategoryName(name);
    final affected = renamed
        ? products
            .where((product) =>
                normalizeCategoryName(product.category) ==
                normalizeCategoryName(oldName))
            .toList()
        : <Product>[];

    final beforeCategories = List<ShopCategory>.from(categories);
    final beforeProductCategories = <String, String>{
      for (final product in affected) product.id: product.category,
    };
    final index = categories.indexWhere((item) => item.id == saved.id);
    if (index >= 0) {
      categories[index] = saved;
    } else {
      categories = <ShopCategory>[...categories, saved];
    }
    categories.sort(compareShopCategories);
    for (final product in affected) {
      product.category = name;
    }
    notifyListeners();

    if (!kFirebaseConfigured) return null;
    try {
      final db = FirebaseFirestore.instance;
      // Category first, then product labels in safe batch chunks.
      await db.collection('categories').doc(saved.id).set(saved.toMap());
      for (var start = 0; start < affected.length; start += 400) {
        final batch = db.batch();
        for (final product in affected.skip(start).take(400)) {
          batch.set(
            db.collection('products').doc(product.id),
            <String, dynamic>{'category': name},
            SetOptions(merge: true),
          );
        }
        await batch.commit();
      }
      categoriesFromFirestore = true;
      categoriesError = null;
      notifyListeners();
      return null;
    } catch (error) {
      categories = beforeCategories;
      for (final product in affected) {
        product.category = beforeProductCategories[product.id] ?? oldName;
      }
      categoriesError = 'Category save failed: $error';
      lastError = categoriesError;
      notifyListeners();
      return 'Category could not save. Publish the updated '
          'firestore.rules (categories: public read, staff write), '
          'then try again. $error';
    }
  }

  Future<String?> setCategoryActive(
          ShopCategory category, bool isActive) =>
      saveCategory(category.copyWith(isActive: isActive),
          previousName: category.name);

  /// Optional one-time seed so defaults also exist as Firestore docs.
  /// Merge-only by category id; existing overrides are kept.
  Future<String?> saveDefaultCategoriesToFirestore() async {
    if (!kFirebaseConfigured) {
      return 'Firebase is not configured in this build.';
    }
    try {
      final db = FirebaseFirestore.instance;
      final existing = await db.collection('categories').get();
      final existingIds = existing.docs.map((doc) => doc.id).toSet();
      final batch = db.batch();
      var added = 0;
      for (final category in defaultShopCategories()) {
        if (existingIds.contains(category.id)) continue;
        batch.set(
            db.collection('categories').doc(category.id), category.toMap());
        added++;
      }
      if (added > 0) await batch.commit();
      return added == 0
          ? 'Default categories already exist in Firestore.'
          : 'Saved $added default categories to Firestore.';
    } catch (error) {
      return 'Could not save default categories. Publish the updated '
          'firestore.rules first. $error';
    }
  }

  List<ShopOrder> orders = <ShopOrder>[];

  /// Live Orders & Fulfilment state. The orders listener is kept
  /// separate from the other staff listeners so a permission error
  /// on a non-critical collection can never stop new customer
  /// orders arriving, and so it can retry by itself after an error
  /// instead of needing a page refresh.
  bool ordersLive = false;
  bool ordersReconnecting = false;
  String? ordersError;
  DateTime? ordersLastUpdatedAt;

  /// New orders that arrived after the first snapshot of this
  /// sign-in and have not been viewed yet. Drives the banner and
  /// the Orders badge; deduped by Firestore document id.
  final List<ShopOrder> unseenNewOrders = <ShopOrder>[];
  ShopOrder? get latestUnseenNewOrder =>
      unseenNewOrders.isEmpty ? null : unseenNewOrders.last;
  int get unseenNewOrderCount => unseenNewOrders.length;

  final NewOrderAlertSound _newOrderSound = NewOrderAlertSound();
  bool newOrderSoundEnabled = true;
  bool get newOrderSoundUnlocked => _newOrderSound.unlocked;
  bool newOrderSoundBlocked = false;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _ordersSub;
  Timer? _ordersRetryTimer;
  int _ordersRetryAttempt = 0;
  int _ordersListenerGeneration = 0;
  String? _ordersListenersUid;
  bool _ordersBaselineReady = false;
  final Set<String> _knownOrderIds = <String>{};
  final Set<String> _alertedOrderIds = <String>{};

  static const String _newOrderSoundKey = 'kisaan_admin_new_order_sound';

  Future<void> _loadNewOrderSoundSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      newOrderSoundEnabled = prefs.getBool(_newOrderSoundKey) ?? true;
      notifyListeners();
    } catch (_) {}
  }

  /// Browsers only allow sound after a user gesture. The shell
  /// calls this on the first tap/key press; the Orders sound button
  /// calls it with test=true so staff can hear the chime once.
  Future<bool> unlockNewOrderSound({bool test = false}) async {
    if (!newOrderSoundEnabled && !test) return false;
    final ready = await _newOrderSound.unlock(test: test);
    newOrderSoundBlocked = !ready;
    notifyListeners();
    return ready;
  }

  Future<void> setNewOrderSoundEnabled(bool enabled) async {
    newOrderSoundEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_newOrderSoundKey, enabled);
    } catch (_) {}
    if (enabled) {
      await unlockNewOrderSound(test: true);
    }
    notifyListeners();
  }

  void markUnseenNewOrdersSeen({String? orderId}) {
    if (orderId == null) {
      unseenNewOrders.clear();
    } else {
      unseenNewOrders.removeWhere((order) => order.id == orderId);
    }
    notifyListeners();
  }

  /// Called when Orders opens and when the app resumes. If the
  /// listener died (permission-denied, token refresh, sleep), this
  /// restarts it immediately; a healthy listener is left alone.
  void ensureOrdersLive() {
    final uid = _authUid;
    if (!kFirebaseConfigured || _disposed || uid == null) return;
    if (staffRole == null) return;
    if (_ordersSub == null || _ordersListenersUid != uid) {
      _startOrdersListener(uid);
    }
  }

  void retryOrdersNow() {
    _ordersRetryTimer?.cancel();
    _ordersRetryTimer = null;
    _ordersRetryAttempt = 0;
    final uid = _authUid;
    if (uid != null && staffRole != null) {
      _startOrdersListener(uid, force: true);
    }
  }

  /// POS terminal sales (v6), newest first. Firestore pos_sales
  /// (staff only) when configured; labelled sample sales otherwise.
  List<PosSale> posSales = <PosSale>[];

  /// Stock history, newest first. Firestore stock_movements when
  /// configured (staff only); labelled sample entries in sample mode.
  List<StockMovement> stockMovements = <StockMovement>[];

  // ---- Loyalty points (v5) ----
  LoyaltySettings loyaltySettings = LoyaltySettings();
  List<LoyaltyAccount> loyaltyAccounts = <LoyaltyAccount>[];
  List<LoyaltyTransaction> loyaltyTransactions = <LoyaltyTransaction>[];
  // Parity v26
  List<GiftCard> giftCards = <GiftCard>[];
  // Firebase mode starts empty until the live promo_codes stream
  // loads: Admin must show exactly what Customer sees, never
  // hardcoded defaults that were never published to Firestore.
  List<PromoCode> promoCodes = kFirebaseConfigured ? <PromoCode>[] : defaultPromoCodes();
  bool promoCodesFromFirestore = false;
  String? promoLoadError;
  bool _promoAutoRepairTried = false;
  String? promoSaveError;
  List<AppNotification> notifications = <AppNotification>[];

  /// Targeted in-app alerts Admin created for named customers
  /// (back in stock). Push/email are setup pending, never faked.
  List<AppNotification> customerNotifications = <AppNotification>[];
  List<ShopReview> reviews = <ShopReview>[];
  List<ReferralRecord> referrals = <ReferralRecord>[];
  static List<PromoCode> defaultPromoCodes() => <PromoCode>[PromoCode(code:'KISAAN10',title:'10% off groceries',percentOff:10,minimumSpend:30),PromoCode(code:'WELCOME5',title:'A\$5 off first pickup',amountOff:5,minimumSpend:25)];
  /// Default promos with no Firestore document yet. Admin used to
  /// show KISAAN10/WELCOME5 from local defaults while Customer
  /// correctly reported the document missing, so these are now
  /// surfaced explicitly with a Publish action until written.
  List<PromoCode> get missingDefaultPromos => defaultPromoCodes()
      .where((d) => !promoCodes
          .any((p) => normalizePromoCode(p.code) == normalizePromoCode(d.code)))
      .toList();
  // Visible whenever a default doc is missing from the live list,
  // even if the stream is still loading or errored (rules not
  // published). publishDefaultPromos re-checks the server first,
  // so tapping it early can never overwrite an existing doc.
  bool get hasUnpublishedDefaultPromos =>
      kFirebaseConfigured && missingDefaultPromos.isNotEmpty;
  Future<String?> publishDefaultPromos({bool notifyCustomers = false}) async {
    for (final promo in defaultPromoCodes()) {
      if (promoCodes.any(
          (p) => normalizePromoCode(p.code) == normalizePromoCode(promo.code))) {
        continue;
      }
      // Server check first: a doc that exists (even disabled) must
      // never be overwritten back to active by publishing defaults.
      if (kFirebaseConfigured && !enteredSampleMode && user != null) {
        try {
          final doc = await FirebaseFirestore.instance
              .collection('promo_codes')
              .doc(normalizePromoCode(promo.code))
              .get(const GetOptions(source: Source.server));
          if (doc.exists && doc.data() != null) {
            promoCodes = <PromoCode>[
              PromoCode.fromMap(doc.id, doc.data()!),
              ...promoCodes
            ];
            promoCodesFromFirestore = true;
            notifyListeners();
            continue;
          }
        } catch (_) {
          // Fall through to savePromo, which reports the exact
          // error (sample mode / sign-in / permission-denied).
        }
      }
      final error = await savePromo(promo, notifyCustomers: notifyCustomers);
      if (error != null) return error;
    }
    return null;
  }

  /// Auto-repair: a signed-in manager opening Admin publishes any
  /// missing default promo docs once, so Customer never hits
  /// "No promo_codes/KISAAN10 document" for a promo Admin shows.
  /// Toggling a promo off keeps its document, so a missing doc
  /// only means it was never published. Staff (non-manager) use
  /// the visible Publish button instead.
  Future<void> maybeAutoRepairDefaultPromos() async {
    if (_promoAutoRepairTried ||
        !kFirebaseConfigured ||
        enteredSampleMode ||
        user == null ||
        !authenticatedIsManager ||
        !promoCodesFromFirestore ||
        missingDefaultPromos.isEmpty) {
      return;
    }
    _promoAutoRepairTried = true;
    await publishDefaultPromos();
  }
  double get giftCardOutstanding => giftCards.where((c)=>c.isActive).fold(0,(sum,c)=>sum+c.balance);
  Future<String?> saveGiftCard(GiftCard card) async {
    if (!card.balance.isFinite || card.balance < 0 ||
        !card.initialAmount.isFinite || card.initialAmount < 0) {
      return 'Gift card amount cannot be negative.';
    }
    final i = giftCards.indexWhere((c) => c.code == card.code);
    final previous = i >= 0 ? giftCards[i] : null;
    if (i >= 0) {
      giftCards[i] = card;
    } else {
      giftCards = <GiftCard>[card, ...giftCards];
    }
    notifyListeners();
    final error = await _write(() => FirebaseFirestore.instance
        .collection('gift_cards')
        .doc(card.code)
        .set(card.toMap()));
    if (error != null) {
      // Roll back so a failed save never looks saved. When the
      // caller mutated the same object in place (enable/disable
      // toggle, cancel restore) it reverts its own field on
      // error, so only new/replaced entries are rolled back here.
      if (previous == null) {
        giftCards.removeWhere((c) => c.code == card.code);
      } else if (!identical(previous, card)) {
        final j = giftCards.indexWhere((c) => c.code == card.code);
        if (j >= 0) giftCards[j] = previous;
      }
      notifyListeners();
    }
    return error;
  }
  Future<String?> savePromo(PromoCode promo, {bool notifyCustomers = true}) async {
    final branch = promo.branchId.trim().toLowerCase();
    final clean = PromoCode(
      code: normalizePromoCode(promo.code),
      title: promo.title,
      percentOff: promo.percentOff,
      amountOff: promo.amountOff,
      minimumSpend: promo.minimumSpend,
      branchId: branch.isEmpty ? 'both' : branch,
      isActive: promo.isActive,
      maxUses: promo.maxUses,
      usedCount: promo.usedCount,
      expiresAt: promo.expiresAt,
    );
    if (clean.code.isEmpty) return 'Enter a promo code.';
    if (!<String>['both', 'cobblebank', 'delahey'].contains(clean.branchId)) {
      return 'Branch must be both, cobblebank or delahey.';
    }
    if (!clean.percentOff.isFinite ||
        clean.percentOff < 0 ||
        clean.percentOff > 100) {
      return 'Percent off must be between 0 and 100.';
    }
    if (!clean.amountOff.isFinite || clean.amountOff < 0) {
      return 'Amount off cannot be negative.';
    }
    if (!clean.minimumSpend.isFinite || clean.minimumSpend < 0) {
      return 'Minimum spend cannot be negative.';
    }
    if (clean.maxUses < 0) {
      return 'Maximum uses cannot be negative.';
    }
    if (clean.percentOff <= 0 && clean.amountOff <= 0) {
      return 'Enter percent off or amount off greater than zero.';
    }
    // Sample/local mode can never persist: say so plainly instead of
    // showing the promo until refresh and then losing it.
    if (!kFirebaseConfigured || enteredSampleMode) {
      promoSaveError =
          'NOT saved: Admin is in sample/local mode, so this promo '
          'exists only on this screen and disappears on refresh. '
          'Open Admin on web (port 7361), sign in with Google as '
          'manager/staff, then create the promo again.';
      notifyListeners();
      return promoSaveError;
    }
    if (user == null || staffRole == null) {
      promoSaveError =
          'NOT saved: no signed-in staff account. Sign in with '
          'Google as manager/staff (staff/{uid} role manager or '
          'staff in Firestore), then create the promo again.';
      notifyListeners();
      return promoSaveError;
    }
    final before = List<PromoCode>.from(promoCodes);
    final i = promoCodes
        .indexWhere((c) => normalizePromoCode(c.code) == clean.code);
    if (i >= 0) {
      promoCodes[i] = clean;
    } else {
      promoCodes = <PromoCode>[clean, ...promoCodes];
    }
    promoSaveError = null;
    notifyListeners();
    try {
      final db = FirebaseFirestore.instance;
      final ref = db.collection('promo_codes').doc(clean.code);
      final previousDoc =
          await ref.get(const GetOptions(source: Source.server));
      final previous = previousDoc.exists && previousDoc.data() != null
          ? PromoCode.fromMap(previousDoc.id, previousDoc.data()!)
          : null;
      final shouldNotify = notifyCustomers &&
          clean.isActive &&
          (previous == null || !previous.isActive);
      AppNotification? promoNotification;
      if (shouldNotify) {
        final branchLabel = clean.branchId == 'both'
            ? 'Cobblebank and Delahey'
            : branchById(clean.branchId).name;
        final expiry = clean.expiresAt.toLocal();
        final expiryLabel =
            '${expiry.day}/${expiry.month}/${expiry.year}';
        promoNotification = AppNotification(
          id: 'promo-${clean.code.toLowerCase()}-'
              '${DateTime.now().millisecondsSinceEpoch}',
          title: 'New promotion: ${clean.code}',
          body: '${clean.title} - ${clean.label}. '
              'Minimum spend ${money(clean.minimumSpend)} at '
              '$branchLabel. Expires $expiryLabel. '
              'Tap to apply in Cart or shop first.',
          branchId: clean.branchId,
          type: 'promo',
          promoCode: clean.code,
          minimumSpend: clean.minimumSpend,
          expiresAt: clean.expiresAt,
        );
      }
      final batch = db.batch();
      batch.set(ref, clean.toMap(), SetOptions(merge: true));
      if (promoNotification != null) {
        batch.set(
          db.collection('notifications').doc(promoNotification.id),
          promoNotification.toMap(),
        );
      }
      await batch.commit();
      if (promoNotification != null) {
        notifications = <AppNotification>[
          promoNotification,
          ...notifications.where((item) => item.id != promoNotification!.id),
        ];
      }
      // Read back from the server, not the local cache, so a queued
      // or rejected write can never look saved.
      final doc = await ref.get(const GetOptions(source: Source.server));
      final data = doc.data();
      if (!doc.exists || data == null) {
        throw StateError(
            'promo_codes/${clean.code} missing on Firestore server after save');
      }
      final saved = PromoCode.fromMap(doc.id, data);
      if (saved.code != clean.code ||
          saved.isActive != clean.isActive ||
          saved.branchId != clean.branchId) {
        throw StateError(
            'verification mismatch active=${saved.isActive} branch=${saved.branchId}');
      }
      promoCodesFromFirestore = true;
      promoSaveError = null;
      notifyListeners();
      return null;
    } catch (error) {
      // Roll back the optimistic local copy: a failed save must not
      // sit in the list looking saved until the next refresh.
      promoCodes = before;
      final text = error.toString();
      promoSaveError = text.contains('permission-denied') ||
              text.contains('PERMISSION_DENIED')
          ? 'Promo NOT saved (permission-denied). Publish the updated '
              'firestore.rules in Firebase project groceriesapps '
              '(Firestore > Rules > Publish), confirm staff/{your uid} '
              'has role manager or staff, then create it again. $error'
          : 'Promo NOT saved. $error';
      lastError = promoSaveError;
      notifyListeners();
      return promoSaveError;
    }
  }
  Future<String?> saveNotification(AppNotification n) async { final i=notifications.indexWhere((c)=>c.id==n.id); if(i>=0) notifications[i]=n; else notifications=<AppNotification>[n,...notifications]; notifyListeners(); return _write(()=>FirebaseFirestore.instance.collection('notifications').doc(n.id).set(n.toMap())); }
  Future<String?> saveReview(ShopReview r) async { final i=reviews.indexWhere((c)=>c.id==r.id); if(i>=0) reviews[i]=r; else reviews=<ShopReview>[r,...reviews]; notifyListeners(); return _write(()=>FirebaseFirestore.instance.collection('reviews').doc(r.id).set(r.toMap(),SetOptions(merge:true))); }
  Future<String> approveReferral(ReferralRecord rec) async {
    if(rec.status=='approved') return 'Already approved.';
    final friend=loyaltyAccountFor(rec.friendId);
    if(friend!=null){ await adjustLoyaltyPoints(friend,rec.friendPoints,reason:'Referral welcome points ${rec.referrerCode}',branchId:kDefaultBranchId); }
    rec.status='approved'; notifyListeners();
    await _write(()=>FirebaseFirestore.instance.collection('referrals').doc(rec.id).set(rec.toMap(),SetOptions(merge:true)));
    return friend==null?'Referral approved. Friend loyalty account not found yet; referrer 200 pts to credit when account identified.':'Referral approved: friend +${rec.friendPoints} pts. Referrer +${rec.referrerPoints} pts when referrer account identified by code.';
  }



  // ---- Operations (v27): suppliers, purchase orders, expiry batches,
  // price history, audit log, back-in-stock requests, staff view ----
  List<Supplier> suppliers = <Supplier>[];
  List<PurchaseOrder> purchaseOrders = <PurchaseOrder>[];
  List<StockBatch> stockBatches = <StockBatch>[];
  List<PriceHistoryEntry> priceHistory = <PriceHistoryEntry>[];
  List<AuditEntry> auditLog = <AuditEntry>[];
  List<BackInStockRequest> backInStockRequests = <BackInStockRequest>[];
  List<StaffMemberView> staffMembers = <StaffMemberView>[];

  /// Set when an operations collection cannot load (usually the updated
  /// firestore.rules for these collections are not published yet).
  String? operationsError;

  String get _actor {
    final email = activeOperator?.email.trim() ?? staffEmail?.trim();
    if (email != null && email.isNotEmpty && email != 'Sample mode') {
      return email;
    }
    return accountName;
  }

  int _opsCounter = 0;
  String _opsId(String prefix) {
    _opsCounter++;
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}-$_opsCounter';
  }

  AuditEntry _auditEntry(String action, String details, String branchId) =>
      AuditEntry(
        id: _opsId('audit'),
        action: action,
        details: details,
        actor: _actor,
        branchId: branchId,
      );

  void _seedSampleOperations() {
    final now = DateTime.now();
    suppliers = <Supplier>[
      Supplier(
          id: 'sample-supplier-1',
          name: 'Sample Wholesale Foods',
          phone: '0400 000 000',
          email: 'orders@sample-wholesale.example'),
      Supplier(
          id: 'sample-supplier-2',
          name: 'Sample Dairy Co',
          phone: '0400 000 001',
          active: false),
    ];
    stockBatches = <StockBatch>[
      StockBatch(
        id: 'sample-batch-1',
        productId: 'ext-aashirvaad-atta',
        productName: 'Aashirvaad Atta (sample)',
        branchId: 'cobblebank',
        batchCode: 'SAMPLE-EXP-SOON',
        expiryDate: now.add(const Duration(days: 6)),
        qty: 8,
      ),
      StockBatch(
        id: 'sample-batch-2',
        productId: 'ext-daawat-biryani',
        productName: 'Daawat Biryani Basmati Rice (sample)',
        branchId: 'delahey',
        batchCode: 'SAMPLE-EXPIRED',
        expiryDate: now.subtract(const Duration(days: 2)),
        qty: 3,
      ),
    ];
    purchaseOrders = <PurchaseOrder>[
      PurchaseOrder(
        id: 'sample-po-1',
        supplier: 'Sample Wholesale Foods',
        branchId: 'cobblebank',
        items: <PurchaseOrderItem>[
          PurchaseOrderItem(
              productId: 'ext-aashirvaad-atta',
              name: 'Aashirvaad Atta',
              qty: 10,
              cost: 15.40),
        ],
      ),
    ];
    backInStockRequests = <BackInStockRequest>[
      BackInStockRequest(
        id: 'sample-bis-1',
        productId: 'ext-aashirvaad-atta',
        productName: 'Aashirvaad Atta (sample)',
        branchId: 'cobblebank',
        customerId: 'sample-customer',
        email: 'sample.customer@example.com',
      ),
    ];
  }

  Future<String?> saveSupplier(Supplier supplier,
      {required bool isNew}) async {
    if (supplier.name.trim().isEmpty) return 'Enter a supplier name.';
    supplier.name = supplier.name.trim();
    supplier.phone = supplier.phone.trim();
    supplier.email = supplier.email.trim();
    final index = suppliers.indexWhere((item) => item.id == supplier.id);
    if (index >= 0) {
      suppliers[index] = supplier;
    } else {
      suppliers = <Supplier>[supplier, ...suppliers];
    }
    notifyListeners();
    await _write(() => FirebaseFirestore.instance
        .collection('suppliers')
        .doc(supplier.id)
        .set(supplier.toMap()));
    return null;
  }

  Future<void> deleteSupplier(Supplier supplier) async {
    suppliers.removeWhere((item) => item.id == supplier.id);
    notifyListeners();
    await _write(() => FirebaseFirestore.instance
        .collection('suppliers')
        .doc(supplier.id)
        .delete());
  }

  Future<String?> createPurchaseOrder(PurchaseOrder order) async {
    if (order.supplier.trim().isEmpty) return 'Choose or enter a supplier.';
    final items =
        order.items.where((item) => item.qty > 0 && item.cost >= 0).toList();
    if (items.isEmpty) return 'Add at least one item with quantity.';
    order.items = items;
    order.supplier = order.supplier.trim();
    final audit = _auditEntry(
      'purchase_order_created',
      'PO for ${order.supplier}: ${order.totalQty} units, '
          '${money(order.total)} to ${branchById(order.branchId).name}',
      order.branchId,
    );
    purchaseOrders = <PurchaseOrder>[order, ...purchaseOrders];
    auditLog = <AuditEntry>[audit, ...auditLog];
    notifyListeners();
    await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(
          db.collection('purchase_orders').doc(order.id), order.toMap());
      batch.set(db.collection('audit_log').doc(audit.id), audit.toMap());
      await batch.commit();
    });
    return null;
  }

  /// Receive a purchase order: branch stock goes up ONCE. In Firebase
  /// mode a transaction re-reads the PO document, so a second receive
  /// (double tap, another device) sees status received and adds nothing.
  /// Returns a message for the snackbar.
  Future<String> receivePurchaseOrder(PurchaseOrder order) async {
    if (order.isReceived) return 'Already received - stock not added again.';
    if (order.status == 'cancelled') return 'This PO is cancelled.';
    final branchId = order.branchId;
    final receivedAt = DateTime.now();
    final audit = _auditEntry(
      'purchase_order_received',
      'Received PO from ${order.supplier}: ${order.totalQty} units, '
          '${money(order.total)} into ${branchById(branchId).name}',
      branchId,
    );

    // Local products that will change (missing products are reported,
    // never invented).
    final missing = <String>[];
    final localMovements = <StockMovement>[];
    void applyLocal() {
      for (final item in order.items) {
        final product = productById(item.productId);
        if (product == null) {
          missing.add(item.name);
          continue;
        }
        final newStock = product.stockAt(branchId) + item.qty;
        product.stockByBranch[branchId] = newStock;
        localMovements.add(_movement(
          product: product,
          branchId: branchId,
          change: item.qty,
          newStock: newStock,
          reason: 'Stock received',
          note: 'Purchase order ${order.id} (${order.supplier})',
        ));
      }
      order.status = 'received';
      order.receivedAt = receivedAt;
      stockMovements = <StockMovement>[...localMovements, ...stockMovements];
      auditLog = <AuditEntry>[audit, ...auditLog];
      notifyListeners();
    }

    if (!kFirebaseConfigured) {
      applyLocal();
      await _notifyBackInStockForMovements(localMovements);
      return missing.isEmpty
          ? 'Received: stock added at ${branchById(branchId).name}.'
          : 'Received, but not in catalog (stock skipped): '
              '${missing.join(', ')}';
    }

    try {
      final db = FirebaseFirestore.instance;
      var alreadyReceived = false;
      final movements = <StockMovement>[];
      await db.runTransaction((tx) async {
        // Transaction callbacks can retry: reset accumulators each run.
        alreadyReceived = false;
        movements.clear();
        missing.clear();
        final poRef = db.collection('purchase_orders').doc(order.id);
        final poSnap = await tx.get(poRef);
        if (poSnap.exists && poSnap.data()?['status'] == 'received') {
          alreadyReceived = true;
          return;
        }
        // Read every product first (transactions need reads before writes).
        final productSnaps = <String, DocumentSnapshot<Map<String, dynamic>>>{};
        for (final item in order.items) {
          if (item.productId.isEmpty ||
              productSnaps.containsKey(item.productId)) {
            continue;
          }
          productSnaps[item.productId] =
              await tx.get(db.collection('products').doc(item.productId));
        }
        final newStockByProduct = <String, Map<String, int>>{};
        for (final item in order.items) {
          final snap = productSnaps[item.productId];
          final local = productById(item.productId);
          if (snap == null || !snap.exists) {
            if (local == null) missing.add(item.name);
            continue;
          }
          final stock = newStockByProduct.putIfAbsent(item.productId, () {
            final raw = snap.data()?['stockByBranch'];
            return <String, int>{
              for (final branch in kAllBranchIds)
                branch: raw is Map
                    ? (raw[branch] as num?)?.toInt() ?? 0
                    : local?.stockAt(branch) ?? 0,
            };
          });
          stock[branchId] = (stock[branchId] ?? 0) + item.qty;
          if (local != null) {
            movements.add(_movement(
              product: local,
              branchId: branchId,
              change: item.qty,
              newStock: stock[branchId]!,
              reason: 'Stock received',
              note: 'Purchase order ${order.id} (${order.supplier})',
            ));
          }
        }
        order.status = 'received';
        order.receivedAt = receivedAt;
        tx.set(poRef, order.toMap());
        newStockByProduct.forEach((productId, stock) {
          tx.set(
            db.collection('products').doc(productId),
            <String, dynamic>{
              'stockByBranch': stock,
              'stock': stock.values.fold(0, (sum, value) => sum + value),
            },
            SetOptions(merge: true),
          );
        });
        for (final movement in movements) {
          tx.set(db.collection('stock_movements').doc(movement.id),
              movement.toMap());
        }
        tx.set(db.collection('audit_log').doc(audit.id), audit.toMap());
      });
      if (alreadyReceived) {
        order.status = 'received';
        notifyListeners();
        return 'Already received on another device - stock not added again.';
      }
      // Reflect the committed stock locally (Firestore stream will agree).
      for (final movement in movements) {
        productById(movement.productId)?.stockByBranch[branchId] =
            movement.newStock;
      }
      stockMovements = <StockMovement>[...movements, ...stockMovements];
      auditLog = <AuditEntry>[audit, ...auditLog];
      notifyListeners();
      await _notifyBackInStockForMovements(movements);
      return missing.isEmpty
          ? 'Received: stock added at ${branchById(branchId).name}.'
          : 'Received, but not in catalog (stock skipped): '
              '${missing.join(', ')}';
    } catch (error) {
      order.status = 'ordered';
      order.receivedAt = null;
      lastError = 'PO receive failed: $error';
      notifyListeners();
      return 'Receive failed - nothing was added. $error';
    }
  }

  Future<String?> cancelPurchaseOrder(PurchaseOrder order) async {
    if (order.isReceived) return 'Received PO cannot be cancelled.';
    order.status = 'cancelled';
    notifyListeners();
    await _write(() => FirebaseFirestore.instance
        .collection('purchase_orders')
        .doc(order.id)
        .set(order.toMap(), SetOptions(merge: true)));
    return null;
  }

  /// Add an expiry batch. Tracking only: branch stock is NOT changed
  /// (stock goes up when a PO is received / stock is set by hand), so a
  /// batch never double-counts units already on the shelf.
  Future<String?> addStockBatch(StockBatch batch) async {
    if (batch.productId.isEmpty) return 'Choose a product.';
    if (batch.qty <= 0) return 'Enter a quantity above zero.';
    if (batch.batchCode.trim().isEmpty) {
      batch.batchCode = 'BATCH-${opsDateOnly(batch.expiryDate)}';
    }
    final audit = _auditEntry(
      'stock_batch_added',
      'Batch ${batch.batchCode}: ${batch.qty} x ${batch.productName} at '
          '${branchById(batch.branchId).name}, expires '
          '${opsDateLabel(batch.expiryDate)}',
      batch.branchId,
    );
    stockBatches = <StockBatch>[batch, ...stockBatches]
      ..sort((a, b) => a.expiryDate.compareTo(b.expiryDate));
    auditLog = <AuditEntry>[audit, ...auditLog];
    notifyListeners();
    await _write(() async {
      final db = FirebaseFirestore.instance;
      final writeBatch = db.batch();
      writeBatch.set(
          db.collection('stock_batches').doc(batch.id), batch.toMap());
      writeBatch.set(db.collection('audit_log').doc(audit.id), audit.toMap());
      await writeBatch.commit();
    });
    return null;
  }

  Future<void> deleteStockBatch(StockBatch batch) async {
    stockBatches.removeWhere((item) => item.id == batch.id);
    notifyListeners();
    await _write(() => FirebaseFirestore.instance
        .collection('stock_batches')
        .doc(batch.id)
        .delete());
  }

  /// Manual retry/send from Operations. This creates the real
  /// targeted in-app notification; it does not merely flip a flag.
  Future<String?> markBackInStockNotified(
      BackInStockRequest request) async {
    final product = productById(request.productId);
    final stock = product?.stockAt(request.branchId) ?? 0;
    if (stock <= 0) {
      return '${request.productName} is still sold out at '
          '${branchById(request.branchId).name}. Add stock first; '
          'customers will then be notified automatically.';
    }
    return _sendBackInStockNotifications(
      <BackInStockRequest>[request],
      stockByRequestId: <String, int>{request.id: stock},
    );
  }

  String _backInStockNotificationId(BackInStockRequest request) {
    final cycle = request.createdAt.toUtc().millisecondsSinceEpoch;
    final safeRequest = request.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'back-in-stock-$safeRequest-$cycle';
  }

  /// Create one targeted in-app notification per waiting customer and
  /// move each request waiting -> notified in the same Firestore
  /// batch. Deterministic notification ids make a retry idempotent
  /// for the same request cycle. No push/email is sent: those are
  /// setup pending until FCM/email provider credentials exist.
  Future<String?> _sendBackInStockNotifications(
    List<BackInStockRequest> requests, {
    required Map<String, int> stockByRequestId,
  }) async {
    final waiting = requests
        .where((request) =>
            request.isPending && request.customerId.trim().isNotEmpty)
        .toList();
    if (waiting.isEmpty) return null;
    final now = DateTime.now();
    final created = <AppNotification>[];
    final audits = <AuditEntry>[];
    for (final request in waiting) {
      final branch = branchById(request.branchId);
      final stock = stockByRequestId[request.id] ?? 0;
      final notification = AppNotification(
        id: _backInStockNotificationId(request),
        title: 'Back in stock: ${request.productName}',
        body: '${request.productName} is back in stock at '
            '${branch.name} ($stock available). Order now before '
            'it sells out again.',
        branchId: request.branchId,
        customerId: request.customerId,
        type: 'back_in_stock',
        productId: request.productId,
        productName: request.productName,
        requestId: request.id,
        createdAt: now,
      );
      created.add(notification);
      audits.add(_auditEntry(
        'back_in_stock_notified',
        '${request.productName} at ${branch.name}: in-app '
            'notification sent to ${request.email} '
            '(push/email setup pending)',
        request.branchId,
      ));
    }

    if (!kFirebaseConfigured || enteredSampleMode) {
      for (var i = 0; i < waiting.length; i++) {
        waiting[i].status = 'notified';
        waiting[i].notifiedAt = now;
        waiting[i].notificationId = created[i].id;
      }
      customerNotifications = <AppNotification>[
        ...created,
        ...customerNotifications.where(
            (item) => !created.any((next) => next.id == item.id)),
      ];
      auditLog = <AuditEntry>[...audits, ...auditLog];
      notifyListeners();
      return null;
    }

    final error = await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      for (var i = 0; i < waiting.length; i++) {
        final request = waiting[i];
        final notification = created[i];
        batch.set(
          db.collection('customer_notifications').doc(notification.id),
          notification.toMap(),
          SetOptions(merge: true),
        );
        batch.set(
          db.collection('back_in_stock_requests').doc(request.id),
          <String, dynamic>{
            'status': 'notified',
            'notifiedAt': now.toUtc().toIso8601String(),
            'notificationId': notification.id,
            'stockAtNotification': stockByRequestId[request.id] ?? 0,
            'updatedAt': now.toUtc().toIso8601String(),
          },
          SetOptions(merge: true),
        );
        batch.set(
            db.collection('audit_log').doc(audits[i].id), audits[i].toMap());
      }
      await batch.commit();
    });
    if (error != null) {
      // Keep requests waiting so Operations can retry; never show a
      // customer as notified when Firestore rejected the alert.
      lastError = 'Back-in-stock notification NOT sent. Publish the '
          'updated firestore.rules in groceriesapps, then use '
          'Operations > Back in stock > Send notification. $error';
      notifyListeners();
      return lastError;
    }
    for (var i = 0; i < waiting.length; i++) {
      waiting[i].status = 'notified';
      waiting[i].notifiedAt = now;
      waiting[i].notificationId = created[i].id;
    }
    customerNotifications = <AppNotification>[
      ...created,
      ...customerNotifications.where(
          (item) => !created.any((next) => next.id == item.id)),
    ];
    auditLog = <AuditEntry>[...audits, ...auditLog];
    notifyListeners();
    return null;
  }

  /// Auto-notify after a saved stock increase that crosses sold-out
  /// (0 or below -> above 0) at the request branch. Requests are
  /// re-read from Firestore as well as the live Admin list, so a
  /// request created moments earlier is not missed.
  Future<void> _notifyBackInStockForMovements(
      List<StockMovement> movements) async {
    final crossings = movements.where((movement) {
      final before = movement.newStock - movement.change;
      return movement.change > 0 && before <= 0 && movement.newStock > 0;
    }).toList();
    if (crossings.isEmpty) return;
    final byKey = <String, StockMovement>{};
    for (final movement in crossings) {
      byKey['${movement.productId}|${movement.branchId}'] = movement;
    }
    final requests = <String, BackInStockRequest>{};
    for (final request in backInStockRequests) {
      if (request.isPending &&
          byKey.containsKey('${request.productId}|${request.branchId}')) {
        requests[request.id] = request;
      }
    }
    if (kFirebaseConfigured && !enteredSampleMode) {
      try {
        final db = FirebaseFirestore.instance;
        for (final movement in byKey.values) {
          final snap = await db
              .collection('back_in_stock_requests')
              .where('productId', isEqualTo: movement.productId)
              .get();
          for (final doc in snap.docs) {
            final request = BackInStockRequest.fromMap(doc.id, doc.data());
            if (request.isPending &&
                request.branchId == movement.branchId) {
              requests[request.id] = request;
            }
          }
        }
      } catch (error) {
        lastError = 'Stock saved, but back-in-stock requests could '
            'not be checked. Publish the updated firestore.rules in '
            'groceriesapps, then send from Operations. $error';
        notifyListeners();
      }
    }
    if (requests.isEmpty) return;
    await _sendBackInStockNotifications(
      requests.values.toList(),
      stockByRequestId: <String, int>{
        for (final request in requests.values)
          request.id:
              byKey['${request.productId}|${request.branchId}']!.newStock,
      },
    );
  }

  List<StockBatch> batchesFor(String branchFilter) => stockBatches
      .where((batch) =>
          branchFilter == 'all' || batch.branchId == branchFilter)
      .toList()
    ..sort((a, b) => a.expiryDate.compareTo(b.expiryDate));

  int expiryAlertCountFor(String branchFilter) =>
      batchesFor(branchFilter).where((batch) => batch.needsAlert).length;

  List<PurchaseOrder> purchaseOrdersFor(String branchFilter) =>
      purchaseOrders
          .where((order) =>
              branchFilter == 'all' || order.branchId == branchFilter)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<BackInStockRequest> backInStockFor(String branchFilter) =>
      backInStockRequests
          .where((request) =>
              branchFilter == 'all' || request.branchId == branchFilter)
          .toList()
        ..sort((a, b) {
          if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
          return b.createdAt.compareTo(a.createdAt);
        });

  List<PriceHistoryEntry> priceHistoryFor(String branchFilter) =>
      priceHistory
          .where((entry) =>
              branchFilter == 'all' ||
              entry.branchId == 'all' ||
              entry.branchId == branchFilter)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<AuditEntry> auditLogFor(String branchFilter) => auditLog
      .where((entry) =>
          branchFilter == 'all' ||
          entry.branchId == 'all' ||
          entry.branchId == branchFilter)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));


  LoyaltyAccount? loyaltyAccountFor(String customerId) {
    for (final account in loyaltyAccounts) {
      if (account.customerId == customerId) return account;
    }
    return null;
  }

  int get loyaltyPointsOutstanding => loyaltyAccounts.fold(
      0, (sum, account) => sum + account.pointsBalance);

  int loyaltyPointsForBranch(String branchFilter, String type) {
    return loyaltyTransactions
        .where((tx) =>
            tx.type == type &&
            (branchFilter == 'all' || tx.branchId == branchFilter))
        .fold(0, (sum, tx) => sum + tx.points.abs());
  }

  List<LoyaltyTransaction> loyaltyTransactionsFor(String branchFilter) =>
      loyaltyTransactions
          .where((tx) =>
              branchFilter == 'all' || tx.branchId == branchFilter)
          .toList();


  /// Per-branch settings: store_settings/cobblebank and
  /// store_settings/delahey in Firestore.
  Map<String, StoreSettings> settingsByBranch = defaultBranchSettings();

  StoreSettings settingsFor(String branchId) =>
      settingsByBranch[branchId] ?? StoreSettings.forBranch(branchId);
  bool enteredSampleMode = false;

  /// True until Firebase Auth has reported the restored web session
  /// and the staff role check has finished. The shell shows a
  /// restoring screen (never the login page) while this is true, so
  /// a hot restart / page refresh keeps a signed-in manager on Home.
  bool authRestoring = kFirebaseConfigured;
  String? _authUid;
  bool _disposed = false;
  String? staffRole;
  String? staffName;
  String? staffEmail;
  List<String> staffBranchIds = <String>[];
  bool? staffActive;

  /// Manager-session PIN operator. Firebase Auth remains the
  /// manager/super_admin account; PIN unlock only switches the
  /// terminal operator identity. Standalone PIN login would need
  /// a trusted server to verify PIN and mint a Firebase token.
  StaffMemberView? activeOperator;
  bool operatorLocked = false;

  /// Trusted terminal: a Manager/Super Admin signs in once on this
  /// device. While that Firebase manager session remains valid,
  /// reopening/refreshing Admin shows the front Staff PIN page and
  /// PINs are verified against manager-only Firestore credentials.
  /// No PIN or PIN hash is stored on the device; only manager and
  /// staff display metadata are cached for the front page.
  bool trustedTerminal = false;
  String? trustedManagerUid;
  String? trustedManagerName;
  String? trustedManagerEmail;
  bool trustedSessionExpired = false;
  List<StaffMemberView> trustedStaffMembers = <StaffMemberView>[];
  bool _terminalUnlockedThisSession = false;
  bool _initialAuthRestorePending = true;

  List<StaffMemberView> get trustedPinStaff {
    final source = authenticatedIsManager && staffMembers.isNotEmpty
        ? staffMembers
        : trustedStaffMembers;
    return source.where((member) => member.active && member.pinSet).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  String get trustedManagerLabel {
    final name = trustedManagerName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final email = trustedManagerEmail?.trim();
    if (email != null && email.isNotEmpty) return email;
    return 'Manager';
  }
  /// Standalone front-page PIN login directory (server-verified).
  /// Anyone can select their name and enter PIN on the first page;
  /// the trusted server checks the hash and mints a custom token.
  List<StaffMemberView> pinDirectory = <StaffMemberView>[];
  bool pinDirectoryLoading = false;
  bool pinLoginConfigured = false;
  String? pinDirectoryError;

  final Map<String, int> _pinFailedAttempts = <String, int>{};
  final Map<String, DateTime> _pinLockedUntil = <String, DateTime>{};
  final Map<String, Map<String, dynamic>> _samplePinCredentials =
      <String, Map<String, dynamic>>{};

  String get accountName {
    final operatorName = activeOperator?.name.trim();
    if (operatorName != null && operatorName.isNotEmpty) {
      return operatorName;
    }
    final name = staffName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final displayName = user?.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) return displayName;
    return enteredSampleMode ? 'Sample manager' : 'Kisaan staff';
  }

  String get accountEmail =>
      activeOperator?.email ??
      staffEmail ??
      user?.email ??
      (enteredSampleMode ? 'Sample mode' : '');

  String get effectiveRole => activeOperator?.role ?? staffRole ?? 'staff';

  String get effectiveRoleLabel => switch (effectiveRole) {
        'super_admin' => 'Super Admin',
        'manager' => 'Manager',
        _ => 'Staff',
      };

  String get accountProvider {
    final providers = user?.providerData
            .map((info) => info.providerId)
            .toList() ??
        <String>[];
    if (providers.contains('google.com')) return 'Google';
    if (providers.contains('facebook.com')) return 'Facebook';
    if (providers.contains('password')) return 'Email';
    switch (authProviderLabel) {
      case 'google':
        return 'Google';
      case 'facebook':
        return 'Facebook';
      case 'email':
        return 'Email';
      default:
        return enteredSampleMode ? 'Sample' : authProviderLabel;
    }
  }

  String get accountBranchAccess {
    final branchIds = activeOperator?.branchIds ?? staffBranchIds;
    if (branchIds.isEmpty) return 'Cobblebank + Delahey';
    return branchIds
        .map((id) => branchById(id).name)
        .toSet()
        .join(' + ');
  }

  /// google | facebook | email | sample
  String authProviderLabel = 'sample';

  /// Payment provider settings shown on Admin Payments page and
  /// shared with POS defaults. No credentials are stored here.
  List<PosProviderConfig> paymentProviders = defaultPosProviderConfigs();

  PosProviderConfig paymentProviderConfig(String provider) {
    for (final config in paymentProviders) {
      if (config.provider == provider) return config;
    }
    final created = PosProviderConfig(provider: provider);
    paymentProviders = <PosProviderConfig>[...paymentProviders, created];
    return created;
  }

  Future<void> _loadPaymentProviderSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('kisaan_payment_providers');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final loaded = decoded
            .whereType<Map<dynamic, dynamic>>()
            .map((map) => PosProviderConfig.fromMap(
                Map<String, dynamic>.from(map)))
            .toList();
        // Keep every known provider present, in standard order.
        paymentProviders = <PosProviderConfig>[
          for (final provider in kPosPaymentProviders.keys)
            loaded.firstWhere(
              (config) => config.provider == provider,
              orElse: () => defaultPosProviderConfigs()
                  .firstWhere((config) => config.provider == provider),
            ),
        ];
        notifyListeners();
      }
    } catch (_) {
      // Defaults stay if local settings cannot be read.
    }
  }

  Future<void> savePaymentProviderSettings() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'kisaan_payment_providers',
        jsonEncode(paymentProviders.map((c) => c.toMap()).toList()),
      );
    } catch (_) {}
    if (kFirebaseConfigured) {
      await _write(() async {
        await FirebaseFirestore.instance
            .collection('payment_settings')
            .doc('main')
            .set(<String, dynamic>{
          'providers': paymentProviders.map((c) => c.toMap()).toList(),
          'stripeTestMode': kStripeTestMode,
          'stripeConfigured': stripeConfigured,
          'updatedAt': DateTime.now().toIso8601String(),
          'updatedBy': user?.uid ?? '',
        }, SetOptions(merge: true));
      });
    }
  }

  /// Refund a pickup order. Stripe orders are refunded for real
  /// (test mode) through the Kisaan payment server with the manager
  /// Firebase token; counter orders are recorded as money returned.
  Future<String?> refundOrder(ShopOrder order,
      {required double amount, required String reason}) async {
    if (reason.trim().isEmpty) return 'Enter a refund reason.';
    if (amount <= 0) return 'Enter a refund amount.';
    final remaining = order.total - order.refundAmount;
    if (amount > remaining + 0.001) {
      return 'Refund is more than remaining ${money(remaining)}.';
    }
    if (order.paymentProvider == 'stripe') {
      final paymentIntentId = order.stripePaymentIntentId ?? '';
      if (!paymentIntentId.startsWith('pi_')) {
        return 'This Stripe order has no PaymentIntent yet. '
            'It cannot be refunded until payment is verified.';
      }
      try {
        final token = await user?.getIdToken();
        final response = await http
            .post(
              Uri.parse('$kPaymentServerBaseUrl/admin/refunds'),
              headers: <String, String>{
                'Content-Type': 'application/json',
                if (token != null && token.isNotEmpty)
                  'Authorization': 'Bearer $token',
                'Idempotency-Key':
                    'refund-${order.id}-${(amount * 100).round()}-${order.refundAmount}',
              },
              body: jsonEncode(<String, dynamic>{
                'paymentIntentId': paymentIntentId,
                'amountCents': (amount * 100).round(),
                'reason': reason.trim(),
              }),
            )
            .timeout(const Duration(seconds: 30));
        final decoded = jsonDecode(response.body);
        final data = decoded is Map<String, dynamic>
            ? decoded
            : <String, dynamic>{};
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return data['error']?.toString() ?? 'Stripe refund failed.';
        }
      } catch (error) {
        return 'Stripe refund could not reach the payment server: $error';
      }
    }
    order.refundAmount = posRoundMoney(order.refundAmount + amount);
    order.refundStatus = 'processed';
    order.paymentStatus = order.refundAmount >= order.total - 0.001
        ? 'refunded'
        : 'partially_refunded';
    order.paymentUpdatedAt = DateTime.now();
    notifyListeners();
    if (kFirebaseConfigured) {
      await _write(() async {
        await FirebaseFirestore.instance
            .collection('orders')
            .doc(order.id)
            .set(order.toMap(), SetOptions(merge: true));
      });
    }
    return null;
  }
  String? lastError;
  bool checkingAccess = false;
  bool catalogLoading = kFirebaseConfigured;
  bool catalogFromFirestore = false;
  bool offersFromFirestore = false;
  bool settingsFromFirestore = false;
  bool ordersFromFirestore = false;
  bool importingCatalog = false;
  String? catalogError;

  bool get catalogIsEmptyInFirestore =>
      catalogFromFirestore && products.isEmpty;
  bool get canImportCatalog =>
      kFirebaseConfigured &&
      isManager &&
      catalogFromFirestore &&
      !importingCatalog;

  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];

  /// Staff-only Firestore listeners. These must not start in the
  /// constructor: on a fresh Windows login they would be created
  /// before Firebase Auth has a user, receive permission-denied,
  /// and never restart after the manager signs in.
  final List<StreamSubscription<dynamic>> _staffSubs =
      <StreamSubscription<dynamic>>[];
  String? _staffListenersUid;

  bool get firebaseReady => kFirebaseConfigured;

  User? get user {
    if (!kFirebaseConfigured) return null;
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  bool get hasAccess {
    if (!kFirebaseConfigured) return enteredSampleMode;
    final current = user;
    return current != null &&
        staffRole != null &&
        (_authUid == null || _authUid == current.uid);
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  static const String _staffCacheKey = 'kisaan_admin_staff_cache';
  static const String _sampleModeKey = 'kisaan_admin_sample_mode';
  static const String _trustedTerminalKey = 'kisaan_admin_trusted_terminal';
  static const String _pinLoginUidKey = 'kisaan_admin_pin_login_uid';
  static const String _manualOperatorLockUidKey =
      'kisaan_admin_manual_operator_lock_uid';

  /// Web sessions must survive refresh and browser reopen for PIN,
  /// email, Google and Facebook alike. Set LOCAL immediately before
  /// every sign-in as well as at startup, so a session created after
  /// any persistence change is never session-only.
  Future<void> _ensurePersistentAuth() async {
    if (!kIsWeb || !kFirebaseConfigured) return;
    await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
  }

  Map<String, dynamic> _trustedStaffMap(StaffMemberView member) =>
      <String, dynamic>{
        'id': member.id,
        'name': member.name,
        'email': member.email,
        'role': member.role,
        'branchIds': member.branchIds,
        'active': member.active,
        'pinSet': member.pinSet,
        'pinLength': member.pinLength,
      };

  Future<void> _loadTrustedTerminal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_trustedTerminalKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final record = Map<String, dynamic>.from(decoded);
      trustedManagerUid = record['managerUid']?.toString();
      trustedManagerName = record['managerName']?.toString();
      trustedManagerEmail = record['managerEmail']?.toString();
      final staff = record['staff'];
      trustedStaffMembers = staff is List
          ? staff
              .whereType<Map<dynamic, dynamic>>()
              .map((item) {
                final map = Map<String, dynamic>.from(item);
                return StaffMemberView.fromMap(
                    map['id']?.toString() ?? '', map);
              })
              .where((member) => member.id.isNotEmpty)
              .toList()
          : <StaffMemberView>[];
      trustedTerminal = trustedManagerUid != null &&
          trustedManagerUid!.isNotEmpty;
      final current = user;
      trustedSessionExpired =
          trustedTerminal && (current == null || current.uid != trustedManagerUid);
      if (prefs.getString(_manualOperatorLockUidKey) != null) {
        operatorLocked = true;
      }
      // Refresh/reopen keeps the signed-in manager session open.
      // Only an explicit manual Lock (persisted separately) locks.
      notifyListeners();
    } catch (_) {
      // A damaged local record must never grant access; manager
      // sign-in can authorize the terminal again.
    }
  }

  Future<void> _saveTrustedTerminal() async {
    if (!trustedTerminal || trustedManagerUid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _trustedTerminalKey,
        jsonEncode(<String, dynamic>{
          'managerUid': trustedManagerUid,
          'managerName': trustedManagerName,
          'managerEmail': trustedManagerEmail,
          'authorizedAt': DateTime.now().toUtc().toIso8601String(),
          'staff': trustedStaffMembers.map(_trustedStaffMap).toList(),
        }),
      );
    } catch (_) {}
  }

  Future<void> _clearTrustedTerminalRecord() async {
    trustedTerminal = false;
    trustedManagerUid = null;
    trustedManagerName = null;
    trustedManagerEmail = null;
    trustedSessionExpired = false;
    trustedStaffMembers = <StaffMemberView>[];
    _terminalUnlockedThisSession = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_trustedTerminalKey);
    } catch (_) {}
  }

  void _maybeLockTrustedTerminal() {
    // Deliberately no auto-lock on refresh/reopen: maintaining the
    // session is the requested behaviour. Manual Lock still works
    // and is persisted until a staff PIN unlocks it.
  }

  Future<void> _authorizeTrustedTerminal({required bool freshSignIn}) async {
    if (!authenticatedIsManager || _authUid == null) return;
    trustedTerminal = true;
    trustedManagerUid = _authUid;
    trustedManagerName = staffName ?? user?.displayName;
    trustedManagerEmail = staffEmail ?? user?.email;
    trustedSessionExpired = false;
    if (staffMembers.isNotEmpty) {
      trustedStaffMembers = List<StaffMemberView>.from(staffMembers);
    }
    _terminalUnlockedThisSession = true;
    if (freshSignIn) {
      operatorLocked = false;
      SharedPreferences.getInstance()
          .then((prefs) => prefs.remove(_manualOperatorLockUidKey))
          .catchError((Object _) => false);
    }
    await _saveTrustedTerminal();
    notifyListeners();
  }

  /// Remove this device's trusted-terminal authorization. If a
  /// Firebase session is still active it is signed out too, so the
  /// next person must use email/password sign-in.
  Future<void> clearTrustedTerminal() async {
    if (user != null || enteredSampleMode) {
      await signOut();
    } else {
      await _clearTrustedTerminalRecord();
      operatorLocked = false;
      activeOperator = null;
      notifyListeners();
    }
  }

  String _providerForUser(User authUser) {
    final providers =
        authUser.providerData.map((info) => info.providerId).toList();
    if (providers.contains('google.com')) return 'google';
    if (providers.contains('facebook.com')) return 'facebook';
    if (providers.contains('password')) return 'email';
    if (authProviderLabel == 'pin') return 'pin';
    return authProviderLabel == 'sample' ? 'google' : authProviderLabel;
  }

  Future<void> _cacheStaffProfile(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _staffCacheKey,
        jsonEncode(<String, dynamic>{
          'uid': uid,
          'role': staffRole,
          'name': staffName,
          'email': staffEmail,
          'branchIds': staffBranchIds,
          'active': staffActive,
          'provider': authProviderLabel,
        }),
      );
    } catch (_) {}
  }

  Future<void> _clearStaffCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_staffCacheKey);
    } catch (_) {}
  }

  /// Apply the last verified staff profile for this exact uid so Home
  /// shows immediately after hot restart. Firestore still re-checks
  /// the role right after; an invalid/removed role signs out.
  Future<bool> _applyCachedStaffProfile(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_staffCacheKey);
      if (raw == null || raw.isEmpty) return false;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final cache = Map<String, dynamic>.from(decoded);
      final role = cache['role']?.toString();
      if (cache['uid']?.toString() != uid ||
          (!<String>['super_admin', 'manager', 'staff'].contains(role))) {
        return false;
      }
      staffRole = role;
      staffName = cache['name']?.toString();
      staffEmail = cache['email']?.toString();
      final branches = cache['branchIds'];
      staffBranchIds = branches is List
          ? branches.map((value) => value.toString()).toList()
          : <String>[];
      staffActive = cache['active'] is bool ? cache['active'] as bool : null;
      authProviderLabel = cache['provider']?.toString() ?? 'google';
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _clearStaffFields() {
    staffRole = null;
    staffName = null;
    staffEmail = null;
    staffBranchIds = <String>[];
    staffActive = null;
  }

  /// Restore the persisted Firebase session on startup / hot restart.
  /// authStateChanges first event is definitive: a user means the
  /// browser session survived, null means really signed out. Until
  /// that first event (and the staff check) authRestoring stays true
  /// and the shell must not show the login page.
  void _restoreSession() {
    if (!kFirebaseConfigured) {
      authRestoring = false;
      SharedPreferences.getInstance().then((prefs) {
        if (prefs.getBool(_sampleModeKey) == true && !_disposed) {
          enterSampleMode();
        }
      }, onError: (Object _) {});
      return;
    }
    try {
      _subs.add(
        FirebaseAuth.instance.authStateChanges().listen(
          (authUser) async {
            final restoredSession = _initialAuthRestorePending;
            _initialAuthRestorePending = false;
            if (authUser == null) {
              _stopStaffFirestore();
              _authUid = null;
              activeOperator = null;
              operatorLocked = false;
              _terminalUnlockedThisSession = false;
              if (trustedTerminal) trustedSessionExpired = true;
              if (!enteredSampleMode) _clearStaffFields();
              authRestoring = false;
              checkingAccess = false;
              notifyListeners();
              return;
            }
            if (restoredSession) {
              // Maintain every signed-in session across refresh and
              // reopen: standalone PIN, email, Google and Facebook
              // all restore straight to Admin. The only exception
              // is an explicit manual Lock by that same manager,
              // which stays locked until a staff PIN unlocks it.
              operatorLocked = false;
              _terminalUnlockedThisSession = true;
              try {
                final prefs = await SharedPreferences.getInstance();
                if (prefs.getString(_manualOperatorLockUidKey) ==
                    authUser.uid) {
                  operatorLocked = true;
                  _terminalUnlockedThisSession = false;
                }
              } catch (_) {}
            }
            final sameUser = _authUid == authUser.uid && staffRole != null;
            _authUid = authUser.uid;
            enteredSampleMode = false;
            if (sameUser) {
              // Token refresh / auth re-emit must never leave a
              // dead orders listener behind: revive it if needed.
              ensureOrdersLive();
              authRestoring = false;
              notifyListeners();
              return;
            }
            checkingAccess = true;
            notifyListeners();
            await _applyCachedStaffProfile(authUser.uid);
            var error = await _checkStaffRole(
              _providerForUser(authUser),
              restored: restoredSession,
            );
            // A transient Firestore failure during restore must not
            // drop a signed-in staff member onto sign-in. Keep the
            // restoring screen and retry; definitive no-access is
            // handled inside _checkStaffRole (it signs out).
            for (var attempt = 0;
                restoredSession &&
                    error != null &&
                    staffRole == null &&
                    FirebaseAuth.instance.currentUser?.uid ==
                        authUser.uid &&
                    attempt < 4;
                attempt++) {
              authRestoring = true;
              notifyListeners();
              await Future<void>.delayed(
                  Duration(seconds: 2 * (attempt + 1)));
              if (_disposed) return;
              error = await _checkStaffRole(
                _providerForUser(authUser),
                restored: true,
              );
            }
            if (error != null && staffRole != null) {
              // Transient Firestore failure with a verified cache:
              // stay on Home, surface the error, retry next restart.
              lastError = error;
            }
            checkingAccess = false;
            authRestoring = false;
            notifyListeners();
          },
          onError: (Object error) {
            authRestoring = false;
            checkingAccess = false;
            lastError = 'Session restore failed: $error';
            notifyListeners();
          },
        ),
      );
    } catch (error) {
      authRestoring = false;
      lastError = 'Session restore failed: $error';
    }
  }

  /// Branch filter helpers. branchFilter is 'all', 'cobblebank' or
  /// 'delahey'. Orders saved before v2 have no branch and count as
  /// Cobblebank (see ShopOrder.fromMap).
  bool _orderInBranch(ShopOrder order, String branchFilter) =>
      branchFilter == 'all' || order.branchId == branchFilter;

  double todaySalesFor(String branchFilter) {
    final now = DateTime.now();
    return orders
        .where(
          (order) =>
              _orderInBranch(order, branchFilter) &&
              order.createdAt.year == now.year &&
              order.createdAt.month == now.month &&
              order.createdAt.day == now.day &&
              order.status != 'cancelled',
        )
        .fold(0.0, (sum, order) => sum + order.total) +
        posSales
            .where(
              (sale) =>
                  sale.isCompleted &&
                  (branchFilter == 'all' ||
                      sale.branchId == branchFilter) &&
                  sale.createdAt.year == now.year &&
                  sale.createdAt.month == now.month &&
                  sale.createdAt.day == now.day,
            )
            .fold(0.0, (sum, sale) => sum + sale.total);
  }

  bool get authenticatedIsManager =>
      staffRole == 'manager' || staffRole == 'super_admin';
  bool get isSuperAdmin =>
      staffRole == 'super_admin' &&
      (activeOperator == null || activeOperator!.role == 'super_admin');
  bool get isManager =>
      authenticatedIsManager &&
      (activeOperator == null ||
          activeOperator!.role == 'manager' ||
          activeOperator!.role == 'super_admin');
  bool get canManageStaff => isManager;
  bool get hasSuperAdmin =>
      staffMembers.any((member) => member.role == 'super_admin' && member.active);
  bool get canLockOperator =>
      authenticatedIsManager &&
      staffMembers.any((member) => member.active && member.pinSet);

  /// Sample-mode manager PIN for void/refund checking only. In
  /// Firebase mode void/refund requires the manager role instead;
  /// this PIN is never a real credential.
  static const String sampleManagerPin = '1234';

  bool managerPinOk(String pin) =>
      isManager || (!kFirebaseConfigured && pin.trim() == sampleManagerPin);

  int newOrdersFor(String branchFilter) => orders
      .where(
        (order) =>
            _orderInBranch(order, branchFilter) && order.status == 'new',
      )
      .length;

  int get newOrders => newOrdersFor('all');

  int productCountFor(String branchFilter) {
    if (branchFilter == 'all') return products.length;
    return products
        .where((product) => product.availableAt(branchFilter))
        .length;
  }

  /// Low-stock rows are per branch: the same product can be low at one
  /// branch and healthy at the other.
  List<({Product product, String branchId})> lowStockFor(
    String branchFilter,
  ) {
    final rows = <({Product product, String branchId})>[];
    for (final branch in kBranches) {
      if (branchFilter != 'all' && branchFilter != branch.id) continue;
      for (final product in products) {
        if (product.availableAt(branch.id) &&
            product.stockAt(branch.id) <= 5) {
          rows.add((product: product, branchId: branch.id));
        }
      }
    }
    return rows;
  }

  /// Stock summary for the Stock page. branchFilter is 'all',
  /// 'cobblebank' or 'delahey'; 'all' counts both branches.
  List<String> _stockBranches(String branchFilter) =>
      branchFilter == 'all' ? kAllBranchIds : <String>[branchFilter];

  int totalUnitsFor(String branchFilter) {
    var total = 0;
    for (final branchId in _stockBranches(branchFilter)) {
      for (final product in products) {
        if (product.availableAt(branchId)) {
          total += product.stockAt(branchId);
        }
      }
    }
    return total;
  }

  int lowStockCountFor(String branchFilter) {
    var count = 0;
    for (final branchId in _stockBranches(branchFilter)) {
      for (final product in products) {
        if (product.lowAt(branchId)) count++;
      }
    }
    return count;
  }

  int outOfStockCountFor(String branchFilter) {
    var count = 0;
    for (final branchId in _stockBranches(branchFilter)) {
      for (final product in products) {
        if (product.availableAt(branchId) &&
            product.stockAt(branchId) <= 0) {
          count++;
        }
      }
    }
    return count;
  }

  List<StockMovement> movementsFor(String branchFilter) =>
      stockMovements
          .where((movement) =>
              branchFilter == 'all' || movement.branchId == branchFilter)
          .toList();

  void enterSampleMode() {
    enteredSampleMode = true;
    authRestoring = false;
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_sampleModeKey, true))
        .catchError((Object _) => false);
    staffRole = 'manager';
    staffName = 'Sample manager';
    staffEmail = 'Sample mode';
    staffBranchIds = <String>[];
    staffActive = true;
    authProviderLabel = 'sample';
    notifyListeners();
  }

  String _authSetupMessage(Object error, String provider) {
    final text = error.toString();
    if (text.contains('operation-not-allowed')) {
      return '$provider sign-in setup is pending: enable $provider in '
          'Firebase Console > Authentication > Sign-in method.';
    }
    if (text.contains('unauthorized-domain')) {
      final host = kIsWeb ? Uri.base.host : 'this app domain';
      return '$provider sign-in setup is pending: add $host to '
          'Firebase project groceriesapps > Authentication > Settings > '
          'Authorized domains, then wait a few minutes and retry.';
    }
    if (text.contains('popup-blocked')) {
      return '$provider sign-in popup was blocked. Allow popups for '
          'this site in Chrome, then tap Continue with $provider again.';
    }
    if (text.contains('popup-closed-by-user')) {
      return '$provider sign-in popup closed before it finished. '
          'Tap Continue with $provider again, select the account, and '
          'keep the popup open until it closes by itself. If it repeats, '
          'allow popups for this site and wait 5-10 minutes after any '
          'domain change.';
    }
    if (text.contains('cancelled-popup-request')) {
      return 'Another $provider sign-in popup is already open. '
          'Finish that popup or close it, then try again.';
    }
    if (text.contains('network-request-failed')) {
      return '$provider sign-in could not reach Firebase. Check the '
          'internet connection, disable VPN/ad-block for this site, '
          'then retry.';
    }
    if (text.contains('account-exists-with-different-credential')) {
      return 'This email already uses another sign-in method.';
    }
    if (text.contains('cancelled') || text.contains('canceled')) {
      return 'Sign-in cancelled.';
    }
    if (text.contains('wrong-password') ||
        text.contains('invalid-credential') ||
        text.contains('user-not-found')) {
      return 'Email or password is not correct.';
    }
    return '$provider sign-in failed: $error';
  }

  /// Staff role check shared by Google/Facebook/email. Nobody gets
  /// Admin access without staff/{uid} role manager or staff.
  Future<String?> _checkStaffRole(String provider,
      {bool restored = false}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return 'Sign-in failed. Try again.';
    Map<String, dynamic>? data;
    try {
      final staffDoc =
          await FirebaseFirestore.instance.collection('staff').doc(uid).get();
      data = staffDoc.data();
    } catch (error) {
      // Do not sign out on a transient read failure during restore;
      // the cached verified profile (if any) keeps Home usable.
      if (restored && staffRole != null) {
        return 'Staff check could not refresh: $error';
      }
      return 'Staff check failed: $error';
    }
    final role = data?['role']?.toString();
    final activeRaw = data?['active'];
    final inactive = activeRaw == false ||
        activeRaw?.toString().toLowerCase() == 'false';
    if (!<String>['super_admin', 'manager', 'staff'].contains(role) || inactive) {
      _stopStaffFirestore();
      _clearStaffFields();
      _authUid = null;
      activeOperator = null;
      operatorLocked = false;
      if (trustedManagerUid == uid) {
        await _clearTrustedTerminalRecord();
      }
      await _clearStaffCache();
      await FirebaseAuth.instance.signOut();
      return 'No staff access for this account. Ask the manager to '
          'create staff/$uid with role manager or staff in Firestore.';
    }
    staffRole = role;
    staffName = data?['name']?.toString();
    staffEmail = data?['email']?.toString();
    final branches = data?['branchIds'] ?? data?['branches'];
    staffBranchIds = branches is List
        ? branches.map((value) => value.toString()).toList()
        : <String>[];
    final active = data?['active'];
    staffActive = active is bool
        ? active
        : active?.toString().toLowerCase() == 'true'
            ? true
            : active?.toString().toLowerCase() == 'false'
                ? false
                : null;
    authProviderLabel = provider;
    _authUid = uid;
    authRestoring = false;
    _startStaffFirestore(uid);
    _autoBackfillInternalBarcodes();
    await _cacheStaffProfile(uid);
    if (authenticatedIsManager) {
      await _authorizeTrustedTerminal(freshSignIn: !restored);
    } else if (trustedTerminal && trustedManagerUid != uid) {
      trustedSessionExpired = true;
    }
    notifyListeners();
    // Promo stream may have loaded before sign-in finished.
    maybeAutoRepairDefaultPromos();
    return null;
  }

  Future<String?> signInAndCheckRole() => signInWithGoogle();

  Future<String?> signInWithGoogle() async {
    if (!kFirebaseConfigured) {
      enterSampleMode();
      return null;
    }
    if (!googleSignInSupported) {
      return 'Google sign-in is not available on Windows yet. '
          'Use email sign-in on this Windows terminal, or '
          'Mac/web/mobile Admin.';
    }
    checkingAccess = true;
    notifyListeners();
    try {
      await _ensurePersistentAuth();
      if (kIsWeb) {
        // Web: Firebase popup uses the Firebase project's Google
        // provider directly. google_sign_in on web would need a
        // separate OAuth web Client ID in index.html, which caused
        // 'ClientID not set'; do not use it on web.
        final provider = GoogleAuthProvider()
          ..addScope('email')
          ..addScope('profile')
          ..setCustomParameters(
              <String, String>{'prompt': 'select_account'});
        await FirebaseAuth.instance.signInWithPopup(provider);
      } else {
        final googleUser = await GoogleSignIn().signIn();
        if (googleUser == null) return 'Sign-in cancelled.';
        final googleAuth = await googleUser.authentication;
        final credential = GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        await FirebaseAuth.instance.signInWithCredential(credential);
      }
      return await _checkStaffRole('google');
    } catch (error) {
      return _authSetupMessage(error, 'Google');
    } finally {
      checkingAccess = false;
      notifyListeners();
    }
  }

  Future<String?> signInWithFacebook() async {
    if (isWindows) {
      return 'Facebook sign-in is not available on Windows. '
          'Use staff email sign-in on this Windows terminal.';
    }
    if (!kFirebaseConfigured) {
      return 'Facebook sign-in setup is pending: create the Meta app, '
          'enable Facebook in Firebase Authentication with the Meta '
          'App ID/secret (secret only in Firebase, never in chat), '
          'and add the Firebase config. Sample Admin works now.';
    }
    checkingAccess = true;
    notifyListeners();
    try {
      await _ensurePersistentAuth();
      final provider = FacebookAuthProvider()
        ..addScope('email')
        ..addScope('public_profile');
      if (kIsWeb) {
        await FirebaseAuth.instance.signInWithPopup(provider);
      } else {
        await FirebaseAuth.instance.signInWithProvider(provider);
      }
      return await _checkStaffRole('facebook');
    } catch (error) {
      return _authSetupMessage(error, 'Facebook');
    } finally {
      checkingAccess = false;
      notifyListeners();
    }
  }

  Future<String?> signInWithEmail(String email, String password) async {
    if (!kFirebaseConfigured) {
      return 'Email sign-in setup is pending: add the Kisaan Foods '
          'Firebase config and enable Email/Password in Firebase '
          'Authentication. Sample Admin works now.';
    }
    checkingAccess = true;
    notifyListeners();
    try {
      await _ensurePersistentAuth();
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      return await _checkStaffRole('email');
    } catch (error) {
      return _authSetupMessage(error, 'Email');
    } finally {
      checkingAccess = false;
      notifyListeners();
    }
  }



  // ---- Standalone front-page PIN login (trusted server) ----

  Future<void> loadPinDirectory() async {
    if (!kFirebaseConfigured || pinDirectoryLoading) return;
    pinDirectoryLoading = true;
    pinDirectoryError = null;
    notifyListeners();
    try {
      final response = await http
          .get(Uri.parse('$kPaymentServerBaseUrl/staff-pin/directory'))
          .timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(response.body);
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      pinLoginConfigured = map['configured'] == true;
      if (response.statusCode != 200) {
        pinDirectory = <StaffMemberView>[];
        pinDirectoryError = map['error']?.toString() ??
            'Staff PIN list could not load. Email sign-in below still works.';
      } else {
        final staff = map['staff'];
        pinDirectory = staff is List
            ? staff
                .whereType<Map<dynamic, dynamic>>()
                .map((item) {
                  final entry = Map<String, dynamic>.from(item);
                  return StaffMemberView(
                    id: entry['uid']?.toString() ?? '',
                    name: entry['name']?.toString() ?? '',
                    email: '',
                    role: entry['role']?.toString() ?? 'staff',
                    branchIds: entry['branchIds'] is List
                        ? (entry['branchIds'] as List)
                            .map((value) => value.toString())
                            .toList()
                        : <String>[],
                    active: true,
                    pinSet: true,
                    pinLength: (entry['pinLength'] as num?)?.toInt() !=
                                null &&
                            (entry['pinLength'] as num).toInt() >= 4 &&
                            (entry['pinLength'] as num).toInt() <= 6
                        ? (entry['pinLength'] as num).toInt()
                        : null,
                  );
                })
                .where((member) => member.id.isNotEmpty && member.name.isNotEmpty)
                .toList()
            : <StaffMemberView>[];
        if (pinDirectory.isEmpty) {
          pinDirectoryError =
              'No active staff PIN is set yet. Manager sign in below, '
              'then Settings > Staff accounts > Set PIN.';
        }
      }
    } catch (error) {
      pinLoginConfigured = false;
      pinDirectoryError =
          'Staff PIN list could not load ($error). Email sign-in below still works.';
    } finally {
      pinDirectoryLoading = false;
      notifyListeners();
    }
  }

  /// Anyone selects their name + PIN on the first page. The trusted
  /// server verifies the PIN hash in groceriesapps, enforces lockout,
  /// and mints a Firebase custom token for that staff uid.
  Future<String?> signInWithPin(StaffMemberView member, String pin) async {
    if (!kFirebaseConfigured) {
      return 'PIN sign-in needs Firebase mode.';
    }
    if (!_validStaffPin(pin)) return 'Enter the 4 to 6 digit PIN.';
    checkingAccess = true;
    notifyListeners();
    try {
      final response = await http
          .post(
            Uri.parse('$kPaymentServerBaseUrl/staff-pin/login'),
            headers: const <String, String>{
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{
              'uid': member.id,
              'pin': pin.trim(),
            }),
          )
          .timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(response.body);
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      final customToken = map['customToken']?.toString() ?? '';
      if (response.statusCode != 200 || customToken.isEmpty) {
        return map['error']?.toString() ?? 'PIN sign-in failed. Try again.';
      }
      authProviderLabel = 'pin';
      activeOperator = null;
      operatorLocked = false;
      await _ensurePersistentAuth();
      await FirebaseAuth.instance.signInWithCustomToken(customToken);
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_pinLoginUidKey, uid);
        } catch (_) {}
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_manualOperatorLockUidKey);
      } catch (_) {}
      return await _checkStaffRole('pin');
    } catch (error) {
      return 'PIN sign-in failed: $error';
    } finally {
      checkingAccess = false;
      notifyListeners();
    }
  }

  // ---- Staff accounts + PIN management ----

  bool _validStaffPin(String pin) =>
      RegExp(r'^\d{4,6}$').hasMatch(pin.trim());

  Map<String, dynamic> _pinCredential(String uid, String pin) {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    const iterations = 20000;
    var digest = sha256.convert(<int>[
      ...salt,
      ...utf8.encode('$uid:${pin.trim()}'),
    ]).bytes;
    for (var i = 1; i < iterations; i++) {
      digest = sha256.convert(<int>[...digest, ...salt]).bytes;
    }
    return <String, dynamic>{
      'algorithm': 'sha256-iterated',
      'iterations': iterations,
      // Length only, so the keypad can auto-verify on the last
      // digit. The PIN itself is never stored.
      'pinLength': pin.trim().length,
      'salt': base64Encode(salt),
      'hash': base64Encode(digest),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'updatedBy': user?.uid ?? 'sample-manager',
    };
  }

  bool _pinMatches(String uid, String pin, Map<String, dynamic> credential) {
    try {
      final salt = base64Decode(credential['salt']?.toString() ?? '');
      final expected = base64Decode(credential['hash']?.toString() ?? '');
      final iterations =
          (credential['iterations'] as num?)?.toInt() ?? 20000;
      var digest = sha256.convert(<int>[
        ...salt,
        ...utf8.encode('$uid:${pin.trim()}'),
      ]).bytes;
      for (var i = 1; i < iterations; i++) {
        digest = sha256.convert(<int>[...digest, ...salt]).bytes;
      }
      if (digest.length != expected.length) return false;
      var difference = 0;
      for (var i = 0; i < digest.length; i++) {
        difference |= digest[i] ^ expected[i];
      }
      return difference == 0;
    } catch (_) {
      return false;
    }
  }

  String? _staffManagementGuard(String role) {
    if (!canManageStaff) {
      return 'Only Super Admin or Manager can manage staff accounts.';
    }
    if (!<String>['super_admin', 'manager', 'staff'].contains(role)) {
      return 'Choose Super Admin, Manager or Staff role.';
    }
    if (role != 'staff' && !isSuperAdmin) {
      return 'Only Super Admin can create or edit Manager/Super Admin accounts.';
    }
    return null;
  }

  Future<String?> createStaffAccount({
    required String name,
    required String email,
    required String temporaryPassword,
    required String role,
    required List<String> branchIds,
    required bool active,
    String pin = '',
    String existingUid = '',
  }) async {
    final guard = _staffManagementGuard(role);
    if (guard != null) return guard;
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    if (cleanName.isEmpty) return 'Enter staff name.';
    if (!cleanEmail.contains('@')) return 'Enter a valid staff email.';
    if (pin.isNotEmpty && !_validStaffPin(pin)) {
      return 'PIN must be 4 to 6 digits.';
    }
    if (enteredSampleMode || !kFirebaseConfigured) {
      final uid = existingUid.trim().isEmpty
          ? 'sample-staff-${DateTime.now().millisecondsSinceEpoch}'
          : existingUid.trim();
      final member = StaffMemberView(
        id: uid,
        name: cleanName,
        email: cleanEmail,
        role: role,
        branchIds: branchIds,
        active: active,
        pinSet: pin.isNotEmpty,
        pinLength: pin.isEmpty ? null : pin.trim().length,
      );
      staffMembers = <StaffMemberView>[
        member,
        ...staffMembers.where((item) => item.id != uid),
      ];
      if (pin.isNotEmpty) {
        _samplePinCredentials[uid] = _pinCredential(uid, pin);
      }
      notifyListeners();
      return null;
    }
    var uid = existingUid.trim();
    FirebaseApp? secondaryApp;
    try {
      if (uid.isEmpty) {
        if (temporaryPassword.length < 6) {
          return 'Temporary password must be at least 6 characters.';
        }
        secondaryApp = await Firebase.initializeApp(
          name: 'staff-account-creator-'
              '${DateTime.now().millisecondsSinceEpoch}',
          options: DefaultFirebaseOptions.currentPlatform,
        );
        final credential =
            await FirebaseAuth.instanceFor(app: secondaryApp)
                .createUserWithEmailAndPassword(
          email: cleanEmail,
          password: temporaryPassword,
        );
        uid = credential.user?.uid ?? '';
        await FirebaseAuth.instanceFor(app: secondaryApp).signOut();
        if (uid.isEmpty) return 'Firebase did not return a staff UID.';
      }
      return saveStaffProfile(
        uid: uid,
        name: cleanName,
        email: cleanEmail,
        role: role,
        branchIds: branchIds,
        active: active,
        pin: pin,
        isNew: true,
      );
    } on FirebaseAuthException catch (error) {
      if (error.code == 'email-already-in-use') {
        return 'Email already exists in Firebase Auth. Enter the existing '
            'UID from Firebase Console > Authentication > Users, or use '
            'password reset for that account.';
      }
      return 'Staff account could not be created: ${error.message ?? error.code}';
    } catch (error) {
      return 'Staff account could not be created: $error';
    } finally {
      try {
        await secondaryApp?.delete();
      } catch (_) {}
    }
  }

  Future<String?> saveStaffProfile({
    required String uid,
    required String name,
    required String email,
    required String role,
    required List<String> branchIds,
    required bool active,
    String pin = '',
    bool isNew = false,
  }) async {
    final guard = _staffManagementGuard(role);
    if (guard != null) return guard;
    if (uid.trim().isEmpty || name.trim().isEmpty || !email.contains('@')) {
      return 'Enter staff name and valid email.';
    }
    if (pin.isNotEmpty && !_validStaffPin(pin)) {
      return 'PIN must be 4 to 6 digits.';
    }
    StaffMemberView? existing;
    for (final member in staffMembers) {
      if (member.id == uid) existing = member;
    }
    if (existing != null &&
        existing.role != 'staff' &&
        role != existing.role &&
        !isSuperAdmin) {
      return 'Only Super Admin can change Manager/Super Admin roles.';
    }
    final member = StaffMemberView(
      id: uid,
      name: name.trim(),
      email: email.trim().toLowerCase(),
      role: role,
      branchIds: branchIds.where(kAllBranchIds.contains).toList(),
      active: active,
      pinSet: pin.isNotEmpty || (existing?.pinSet ?? false),
      pinLength: pin.isNotEmpty
          ? pin.trim().length
          : existing?.pinLength,
    );
    if (enteredSampleMode || !kFirebaseConfigured) {
      staffMembers = <StaffMemberView>[
        member,
        ...staffMembers.where((item) => item.id != uid),
      ];
      if (pin.isNotEmpty) {
        _samplePinCredentials[uid] = _pinCredential(uid, pin);
      }
      notifyListeners();
      return null;
    }
    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(
        db.collection('staff').doc(uid),
        <String, dynamic>{
          'name': member.name,
          'email': member.email,
          'role': member.role,
          'branchIds': member.branchIds,
          'active': member.active,
          'pinSet': member.pinSet,
          if (member.pinLength != null) 'pinLength': member.pinLength,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
          'updatedBy': user?.uid ?? '',
          if (isNew) 'createdAt': DateTime.now().toUtc().toIso8601String(),
          if (isNew) 'createdBy': user?.uid ?? '',
        },
        SetOptions(merge: true),
      );
      if (pin.isNotEmpty) {
        batch.set(
          db.collection('staff_pin_credentials').doc(uid),
          _pinCredential(uid, pin),
        );
      }
      final audit = _auditEntry(
        isNew ? 'staff_created' : 'staff_updated',
        '${member.name} (${member.email}) role ${member.role}, '
            'branches ${member.branchLabel}, active ${member.active}'
            '${pin.isEmpty ? '' : ', PIN reset'}',
        member.branchIds.length == 1 ? member.branchIds.first : 'all',
      );
      batch.set(db.collection('audit_log').doc(audit.id), audit.toMap());
      await batch.commit();
      staffMembers = <StaffMemberView>[
        member,
        ...staffMembers.where((item) => item.id != uid),
      ]..sort((a, b) => a.name.compareTo(b.name));
      notifyListeners();
      return null;
    } catch (error) {
      return 'Staff profile NOT saved. Publish the latest firestore.rules '
          'in groceriesapps, then retry. $error';
    }
  }

  Future<String?> setStaffPin(StaffMemberView member, String pin) =>
      saveStaffProfile(
        uid: member.id,
        name: member.name,
        email: member.email,
        role: member.role,
        branchIds: member.branchIds,
        active: member.active,
        pin: pin,
      );

  Future<String?> sendStaffPasswordReset(String email) async {
    if (!canManageStaff) return 'Only Super Admin or Manager can do this.';
    if (!kFirebaseConfigured || enteredSampleMode) {
      return 'Password reset email needs Firebase mode.';
    }
    try {
      await FirebaseAuth.instance
          .sendPasswordResetEmail(email: email.trim().toLowerCase());
      return null;
    } catch (error) {
      return 'Password reset email failed: $error';
    }
  }

  Future<String?> claimSuperAdmin() async {
    if (staffRole != 'manager' || hasSuperAdmin) {
      return 'Super Admin can only be claimed by the first Manager '
          'when no Super Admin exists.';
    }
    final uid = user?.uid;
    if (uid == null) return 'Sign in as Manager first.';
    StaffMemberView? current;
    for (final member in staffMembers) {
      if (member.id == uid) current = member;
    }
    // Temporarily use the manager guard path by writing directly;
    // rules allow this only while no super_admin document exists
    // is not enforceable by a simple rule, so the UI guard above
    // and audit log are the control for this one-time bootstrap.
    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(
        db.collection('staff').doc(uid),
        <String, dynamic>{
          'role': 'super_admin',
          'name': current?.name ?? staffName ?? accountName,
          'email': current?.email ?? staffEmail ?? user?.email ?? '',
          'branchIds': current?.branchIds ?? staffBranchIds,
          'active': true,
          'pinSet': current?.pinSet ?? false,
          if (current?.pinLength != null)
            'pinLength': current!.pinLength,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
          'updatedBy': uid,
        },
        SetOptions(merge: true),
      );
      final audit = _auditEntry(
        'super_admin_claimed',
        '${accountName} claimed first Super Admin role',
        'all',
      );
      batch.set(db.collection('audit_log').doc(audit.id), audit.toMap());
      await batch.commit();
      staffRole = 'super_admin';
      notifyListeners();
      return null;
    } catch (error) {
      return 'Super Admin claim failed. Publish latest rules. $error';
    }
  }

  String? lockOperator() {
    if (!authenticatedIsManager) {
      return 'PIN lock is available only in a Manager/Super Admin session. '
          'Staff email sign-in remains available.';
    }
    if (!canLockOperator) {
      return 'Set a PIN for at least one active staff member first.';
    }
    _terminalUnlockedThisSession = false;
    operatorLocked = true;
    final uid = _authUid;
    if (uid != null) {
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_manualOperatorLockUidKey, uid))
          .catchError((Object _) => false);
    }
    notifyListeners();
    return null;
  }

  Future<String?> unlockOperator(StaffMemberView member, String pin) async {
    if (!authenticatedIsManager) {
      return 'Manager/Super Admin must sign in first on this terminal.';
    }
    if (!member.active) return '${member.name} is inactive.';
    if (!member.pinSet) return 'No PIN set for ${member.name}.';
    if (!_validStaffPin(pin)) return 'Enter the 4 to 6 digit PIN.';
    final lockedUntil = _pinLockedUntil[member.id];
    if (lockedUntil != null && DateTime.now().isBefore(lockedUntil)) {
      return 'Too many wrong PIN attempts. Try again after '
          '${lockedUntil.hour.toString().padLeft(2, '0')}:'
          '${lockedUntil.minute.toString().padLeft(2, '0')}.';
    }
    Map<String, dynamic>? credential;
    if (enteredSampleMode || !kFirebaseConfigured) {
      credential = _samplePinCredentials[member.id];
    } else {
      try {
        final doc = await FirebaseFirestore.instance
            .collection('staff_pin_credentials')
            .doc(member.id)
            .get(const GetOptions(source: Source.server));
        credential = doc.data();
      } catch (error) {
        return 'PIN check failed. Publish latest firestore.rules. $error';
      }
    }
    if (credential == null || !_pinMatches(member.id, pin, credential)) {
      final attempts = (_pinFailedAttempts[member.id] ?? 0) + 1;
      _pinFailedAttempts[member.id] = attempts;
      if (attempts >= 5) {
        _pinLockedUntil[member.id] =
            DateTime.now().add(const Duration(minutes: 5));
        _pinFailedAttempts[member.id] = 0;
        return 'Wrong PIN. Locked for 5 minutes after 5 attempts.';
      }
      return 'Wrong PIN. ${5 - attempts} attempt(s) left.';
    }
    _pinFailedAttempts.remove(member.id);
    _pinLockedUntil.remove(member.id);
    // Backfill the exact PIN length for PINs set before lengths
    // were stored, so the next unlock auto-verifies on the last
    // digit. Best effort only; never block a correct unlock.
    if (member.pinLength != pin.trim().length &&
        kFirebaseConfigured &&
        !enteredSampleMode) {
      try {
        final db = FirebaseFirestore.instance;
        final batch = db.batch();
        batch.set(
          db.collection('staff_pin_credentials').doc(member.id),
          <String, dynamic>{'pinLength': pin.trim().length},
          SetOptions(merge: true),
        );
        batch.set(
          db.collection('staff').doc(member.id),
          <String, dynamic>{'pinLength': pin.trim().length},
          SetOptions(merge: true),
        );
        await batch.commit();
      } catch (_) {}
    }
    activeOperator = StaffMemberView(
      id: member.id,
      name: member.name,
      email: member.email,
      role: member.role,
      branchIds: member.branchIds,
      active: member.active,
      pinSet: member.pinSet,
      pinLength: pin.trim().length,
    );
    operatorLocked = false;
    _terminalUnlockedThisSession = true;
    trustedSessionExpired = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_manualOperatorLockUidKey);
    } catch (_) {}
    await _authorizeTrustedTerminal(freshSignIn: true);
    notifyListeners();
    return null;
  }

  void clearOperator() {
    activeOperator = null;
    operatorLocked = false;
    SharedPreferences.getInstance()
        .then((prefs) => prefs.remove(_manualOperatorLockUidKey))
        .catchError((Object _) => false);
    notifyListeners();
  }

  Future<void> signOut() async {
    _stopStaffFirestore();
    enteredSampleMode = false;
    authRestoring = false;
    _authUid = null;
    activeOperator = null;
    operatorLocked = false;
    _clearStaffFields();
    authProviderLabel = 'sample';
    await _clearTrustedTerminalRecord();
    await _clearStaffCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_sampleModeKey);
      await prefs.remove(_pinLoginUidKey);
      await prefs.remove(_manualOperatorLockUidKey);
    } catch (_) {}
    if (kFirebaseConfigured) {
      try {
        if (!kIsWeb && googleSignInSupported) {
          await GoogleSignIn().signOut();
        }
        await FirebaseAuth.instance.signOut();
      } catch (_) {
        // Ignore sign-out errors.
      }
    }
    notifyListeners();
  }

  int _movementCounter = 0;

  String _movementId(String productId, String branchId) {
    _movementCounter++;
    return 'movement-${DateTime.now().microsecondsSinceEpoch}'
        '-$_movementCounter-$branchId-$productId';
  }

  StockMovement _movement({
    required Product product,
    required String branchId,
    required int change,
    required int newStock,
    required String reason,
    String? orderId,
    String? note,
  }) {
    return StockMovement(
      id: _movementId(product.id, branchId),
      productId: product.id,
      productName: product.name,
      branchId: branchId,
      change: change,
      newStock: newStock,
      reason: reason,
      orderId: orderId,
      note: note,
      createdAt: DateTime.now(),
      createdBy: user?.uid ?? 'sample-admin',
      isSample: !kFirebaseConfigured,
    );
  }

  /// Persist changed products + new movement entries (+ order stock
  /// flags) in one Firestore batch. No-op in sample/local mode, where
  /// the in-memory lists above are the record.
  Future<void> _persistStock(
    List<Product> changedProducts,
    List<StockMovement> newMovements, {
    ShopOrder? order,
  }) async {
    final error = await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      for (final product in changedProducts) {
        batch.set(
          db.collection('products').doc(product.id),
          <String, dynamic>{
            'stockByBranch': product.stockByBranch,
            'stock': product.totalStock,
          },
          SetOptions(merge: true),
        );
      }
      for (final movement in newMovements) {
        batch.set(
          db.collection('stock_movements').doc(movement.id),
          movement.toMap(),
        );
      }
      if (order != null) {
        batch.update(
          db.collection('orders').doc(order.id),
          _orderStatusMap(order),
        );
        final account = loyaltyAccountFor(order.customerId);
        if (account != null && _loyaltyTouchedOrderIds.contains(order.id)) {
          batch.set(
            db.collection('loyalty_accounts').doc(account.customerId),
            account.toMap(),
          );
          for (final tx in loyaltyTransactions.where(
            (tx) => tx.orderId == order.id,
          )) {
            batch.set(
              db.collection('loyalty_transactions').doc(tx.id),
              tx.toMap(),
            );
          }
        }
      }
      await batch.commit();
    });
    if (error == null) {
      await _notifyBackInStockForMovements(newMovements);
    }
  }

  final Set<String> _loyaltyTouchedOrderIds = <String>{};

  Map<String, dynamic> _orderStatusMap(ShopOrder order) =>
      <String, dynamic>{
        'status': order.status,
        'stockDeducted': order.stockDeducted,
        'stockDeductedQty': order.stockDeductedQty,
        'loyaltyPointsEarned': order.loyaltyPointsEarned,
        'loyaltyRedeemApplied': order.loyaltyRedeemApplied,
        'loyaltyRedeemRestored': order.loyaltyRedeemRestored,
        'loyaltyEarnApplied': order.loyaltyEarnApplied,
        'loyaltyEarnReversed': order.loyaltyEarnReversed,
        'giftCardRestored': order.giftCardRestored,
        'deductionsRestored': order.deductionsRestored,
        'pickingOverrideReason': order.pickingOverrideReason,
        'pickingOverrideBy': order.pickingOverrideBy,
        'pickingOverrideAt': order.pickingOverrideAt,
      };

  /// Record a manager picking override on the order itself, so the
  /// reason survives refresh and is visible to other staff.
  Future<String?> savePickingOverride(
    ShopOrder order, {
    required String reason,
    required int pickedUnits,
    required int totalUnits,
  }) async {
    order.pickingOverrideReason = reason.trim();
    order.pickingOverrideBy = _actor;
    order.pickingOverrideAt = DateTime.now().toIso8601String();
    notifyListeners();
    return _write(
      () => FirebaseFirestore.instance
          .collection('orders')
          .doc(order.id)
          .set(<String, dynamic>{
        'pickingOverrideReason': order.pickingOverrideReason,
        'pickingOverrideBy': order.pickingOverrideBy,
        'pickingOverrideAt': order.pickingOverrideAt,
        'pickingPickedUnits': pickedUnits,
        'pickingTotalUnits': totalUnits,
      }, SetOptions(merge: true)),
    );
  }

  /// Record that the customer pickup QR was scanned and verified
  /// (or a manager override) before completing pickup, so the
  /// verification survives refresh and other staff can see it.
  Future<String?> savePickupVerification(
    ShopOrder order, {
    String? overrideReason,
  }) async {
    order.pickupVerifiedAt = DateTime.now().toIso8601String();
    order.pickupVerifiedBy = overrideReason == null
        ? _actor
        : 'Manager override by $_actor: ${overrideReason.trim()}';
    notifyListeners();
    return _write(
      () => FirebaseFirestore.instance
          .collection('orders')
          .doc(order.id)
          .set(<String, dynamic>{
        'pickupVerifiedAt': order.pickupVerifiedAt,
        'pickupVerifiedBy': order.pickupVerifiedBy,
      }, SetOptions(merge: true)),
    );
  }

  /// Apply loyalty for an order status change, once only per step:
  /// completed credits earn points (1 per A$1 paid by default);
  /// cancelled restores redeemed points and reverses earned points
  /// if the order had already been completed. Deterministic
  /// transaction ids (earn-/restore-/reverse-<orderId>) plus the
  /// order flags stop double earn/redeem on repeated taps.
  void _applyLoyaltyForStatus(ShopOrder order, String status) {
    final account = loyaltyAccountFor(order.customerId);
    if (account == null) return;
    void addTx(String id, String type, int points, String reason) {
      if (loyaltyTransactions.any((tx) => tx.id == id)) return;
      loyaltyTransactions = <LoyaltyTransaction>[
        LoyaltyTransaction(
          id: id,
          customerId: account.customerId,
          memberId: account.memberId,
          type: type,
          points: points,
          balanceAfter: account.pointsBalance,
          branchId: order.branchId,
          reason: reason,
          orderId: order.id,
          createdAt: DateTime.now(),
          createdBy: user?.uid ?? 'sample-admin',
          isSample: account.isSample,
        ),
        ...loyaltyTransactions,
      ];
      _loyaltyTouchedOrderIds.add(order.id);
    }

    if (status == 'completed' &&
        (!order.loyaltyEarnApplied || order.loyaltyEarnReversed)) {
      final earned = loyaltySettings.pointsForAmount(order.total);
      order.loyaltyPointsEarned = earned;
      if (earned > 0) {
        account.pointsBalance += earned;
        account.lifetimePoints += earned;
        account.updatedAt = DateTime.now();
        // Re-completing after a reversal reuses the earn id; remove
        // the old entry first so history shows the live credit once.
        loyaltyTransactions.removeWhere(
          (tx) => tx.id == 'earn-${order.id}',
        );
        addTx(
          'earn-${order.id}',
          'earn',
          earned,
          'Earned on completed pickup ${order.pickupCode} '
              'at ${order.branchName}',
        );
      }
      order.loyaltyEarnApplied = true;
      order.loyaltyEarnReversed = false;
    } else if (status == 'cancelled') {
      if (order.loyaltyEarnApplied && !order.loyaltyEarnReversed) {
        final earned = order.loyaltyPointsEarned;
        if (earned > 0) {
          final actual =
              earned > account.pointsBalance ? account.pointsBalance : earned;
          account.pointsBalance -= actual;
          account.lifetimePoints -= earned;
          if (account.lifetimePoints < 0) account.lifetimePoints = 0;
          account.updatedAt = DateTime.now();
          addTx(
            'reverse-${order.id}',
            'reverse',
            -actual,
            'Earned points reversed, pickup ${order.pickupCode} '
                'cancelled at ${order.branchName}',
          );
        }
        order.loyaltyEarnReversed = true;
      }
      if (order.loyaltyRedeemApplied &&
          !order.loyaltyRedeemRestored &&
          !order.deductionsRestored) {
        final redeemed = order.loyaltyPointsRedeemed;
        if (redeemed > 0) {
          account.pointsBalance += redeemed;
          account.updatedAt = DateTime.now();
          addTx(
            'restore-${order.id}',
            'restore',
            redeemed,
            'Redeemed points restored, pickup ${order.pickupCode} '
                'cancelled at ${order.branchName}',
          );
        }
        order.loyaltyRedeemRestored = true;
      }
    }
  }

  /// Manual Admin points adjustment with a required reason, tagged
  /// with the branch. Balance never goes below zero.
  Future<String?> adjustLoyaltyPoints(
    LoyaltyAccount account,
    int delta, {
    required String reason,
    required String branchId,
  }) async {
    if (delta == 0) return 'Enter points to add or remove.';
    if (reason.trim().isEmpty) return 'Enter a reason for the adjustment.';
    if (account.pointsBalance + delta < 0) {
      return 'Balance cannot go below zero '
          '(current ${account.pointsBalance} points).';
    }
    account.pointsBalance += delta;
    if (delta > 0) account.lifetimePoints += delta;
    account.updatedAt = DateTime.now();
    final tx = LoyaltyTransaction(
      id: 'adjust-${DateTime.now().microsecondsSinceEpoch}',
      customerId: account.customerId,
      memberId: account.memberId,
      type: 'adjust',
      points: delta,
      balanceAfter: account.pointsBalance,
      branchId: branchById(branchId).id,
      reason: reason.trim(),
      createdAt: DateTime.now(),
      createdBy: user?.uid ?? 'sample-admin',
      isSample: account.isSample,
    );
    loyaltyTransactions = <LoyaltyTransaction>[tx, ...loyaltyTransactions];
    notifyListeners();
    await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(
        db.collection('loyalty_accounts').doc(account.customerId),
        account.toMap(),
      );
      batch.set(db.collection('loyalty_transactions').doc(tx.id), tx.toMap());
      await batch.commit();
    });
    return null;
  }

  Future<void> saveLoyaltySettings() async {
    notifyListeners();
    await _write(
      () => FirebaseFirestore.instance
          .collection('loyalty_settings')
          .doc('main')
          .set(loyaltySettings.toMap()),
    );
  }

  /// Quick +/- or Set stock for one product at one branch. Stock never
  /// goes below zero. Every real change writes a movement entry.
  Future<void> adjustStock(
    Product product,
    String branchId,
    int delta, {
    String reason = 'Manual',
  }) async {
    await setStock(
      product,
      branchId,
      product.stockAt(branchId) + delta,
      reason: reason,
    );
  }

  Future<void> setStock(
    Product product,
    String branchId,
    int newQty, {
    required String reason,
  }) async {
    final clamped = newQty < 0 ? 0 : newQty;
    final oldQty = product.stockAt(branchId);
    if (clamped == oldQty) return;
    product.stockByBranch[branchId] = clamped;
    final movement = _movement(
      product: product,
      branchId: branchId,
      change: clamped - oldQty,
      newStock: clamped,
      reason: reason,
    );
    stockMovements = <StockMovement>[movement, ...stockMovements];
    notifyListeners();
    await _persistStock(<Product>[product], <StockMovement>[movement]);
  }

  /// Log a movement for a stock change already saved another way
  /// (product edit form), so history stays complete.
  Future<void> recordStockMovement(
    Product product,
    String branchId,
    int change,
    int newStock,
    String reason,
  ) async {
    if (change == 0) return;
    final movement = _movement(
      product: product,
      branchId: branchId,
      change: change,
      newStock: newStock,
      reason: reason,
    );
    stockMovements = <StockMovement>[movement, ...stockMovements];
    notifyListeners();
    await _persistStock(<Product>[], <StockMovement>[movement]);
  }

  /// Move an order through packing. Completing deducts the ordered
  /// quantity from the pickup branch stock ONCE (stockDeducted flag);
  /// cancelling after deduction restocks what was actually deducted,
  /// also once. Insufficient stock deducts down to zero and notes the
  /// shortfall instead of crashing or going negative.
  Future<void> setOrderStatus(ShopOrder order, String status) async {
    if (order.status == status) return;
    final changedProducts = <Product>[];
    final newMovements = <StockMovement>[];

    if (status == 'completed' && !order.stockDeducted) {
      final wanted = <String, int>{};
      final names = <String, String>{};
      for (final item in order.items) {
        wanted[item.productId] = (wanted[item.productId] ?? 0) + item.qty;
        names[item.productId] = item.name;
      }
      final deducted = <String, int>{};
      wanted.forEach((productId, qty) {
        final index = products.indexWhere((item) => item.id == productId);
        if (index < 0) {
          deducted[productId] = 0;
          newMovements.add(
            StockMovement(
              id: _movementId(productId, order.branchId),
              productId: productId,
              productName: names[productId] ?? productId,
              branchId: order.branchId,
              change: 0,
              newStock: 0,
              reason: 'Order completed',
              orderId: order.id,
              note: 'Product not found in catalog; nothing deducted.',
              createdAt: DateTime.now(),
              createdBy: user?.uid ?? 'sample-admin',
              isSample: !kFirebaseConfigured,
            ),
          );
          return;
        }
        final product = products[index];
        final before = product.stockAt(order.branchId);
        final actual = qty > before ? before : qty;
        final after = before - actual;
        product.stockByBranch[order.branchId] = after;
        deducted[productId] = actual;
        changedProducts.add(product);
        newMovements.add(
          _movement(
            product: product,
            branchId: order.branchId,
            change: -actual,
            newStock: after,
            reason: 'Order completed',
            orderId: order.id,
            note: actual < qty
                ? 'Only $before in stock for $qty ordered; '
                    'deducted $actual.'
                : null,
          ),
        );
      });
      order.stockDeducted = true;
      order.stockDeductedQty = deducted;
    } else if (status == 'cancelled' && order.stockDeducted) {
      order.stockDeductedQty.forEach((productId, qty) {
        if (qty <= 0) return;
        final index = products.indexWhere((item) => item.id == productId);
        if (index < 0) return;
        final product = products[index];
        final after = product.stockAt(order.branchId) + qty;
        product.stockByBranch[order.branchId] = after;
        changedProducts.add(product);
        newMovements.add(
          _movement(
            product: product,
            branchId: order.branchId,
            change: qty,
            newStock: after,
            reason: 'Order cancelled restock',
            orderId: order.id,
          ),
        );
      });
      order.stockDeducted = false;
      order.stockDeductedQty = <String, int>{};
    }

    if (status == 'cancelled' && !order.deductionsRestored && !order.giftCardRestored && order.giftCardCode != null && order.giftCardAmount > 0) {
      for (final card in giftCards) {
        if (card.code == order.giftCardCode) {
          card.balance += order.giftCardAmount;
          card.history = <String>['Restored ${money(order.giftCardAmount)} - order ${order.pickupCode} cancelled', ...card.history];
          saveGiftCard(card);
        }
      }
      order.giftCardRestored = true;
    }
    _applyLoyaltyForStatus(order, status);
    if (status == 'cancelled' && !order.deductionsRestored) {
      // Promo use is restored here too, then the flag stops the
      // Customer Stripe-cancel path (or a second Admin cancel)
      // from restoring gift/loyalty/promo again.
      if (order.promoCode != null && order.promoDiscount > 0) {
        for (final promo in promoCodes) {
          if (normalizePromoCode(promo.code) ==
                  normalizePromoCode(order.promoCode!) &&
              promo.usedCount > 0) {
            promo.usedCount -= 1;
          }
        }
        await _write(() => FirebaseFirestore.instance
            .collection('promo_codes')
            .doc(order.promoCode)
            .set(
              <String, dynamic>{
                'usedCount': FieldValue.increment(-1),
              },
              SetOptions(merge: true),
            ));
      }
      order.deductionsRestored = true;
    }
    order.status = status;
    if (newMovements.isNotEmpty) {
      stockMovements = <StockMovement>[...newMovements, ...stockMovements];
    }
    notifyListeners();
    if (changedProducts.isEmpty && newMovements.isEmpty) {
      // _persistStock also writes order + loyalty account/transactions.
      await _persistStock(
        <Product>[],
        <StockMovement>[],
        order: order,
      );
    } else {
      await _persistStock(changedProducts, newMovements, order: order);
    }
  }



  // ---- POS terminal (v7 providers) ----

  LoyaltyAccount? loyaltyByLookup(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return null;
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    for (final account in loyaltyAccounts) {
      if (account.memberId.toLowerCase() == q ||
          memberBarcodeCode(account.memberId) == digits ||
          barcodeCodesMatch(memberBarcodeCode(account.memberId), q) ||
          account.email.toLowerCase() == q ||
          (digits.length >= 6 &&
              account.phone.replaceAll(RegExp(r'[^0-9]'), '') == digits)) {
        return account;
      }
    }
    for (final account in loyaltyAccounts) {
      if (account.name.toLowerCase().contains(q) ||
          account.memberId.toLowerCase().contains(q)) {
        return account;
      }
    }
    return null;
  }

  /// Complete a paid POS sale ONCE: creates the pos_sales record,
  /// deducts branch stock once (whole units; weighed/manual lines
  /// have no catalog stock), deducts redeemed loyalty points and
  /// credits earned points with deterministic transaction ids
  /// (redeem-pos-<id> / earn-pos-<id>) so a double tap cannot
  /// double-deduct or double-earn. EFTPOS/Zeller/Square payments are
  /// manual external-terminal confirmations until merchant API setup
  /// is connected server-side; no card is read by the app.
  Future<PosSale> completePosSale(PosSale sale) async {
    final existing = posSales.where((item) => item.id == sale.id);
    if (existing.isNotEmpty) return existing.first;
    if (!posPaymentsCover(sale.total, sale.payments) ||
        sale.payments.any((payment) => !payment.isApproved)) {
      throw StateError(
        'POS sale cannot complete until every payment part is approved '
        'and the approved total covers the sale.',
      );
    }

    final changedProducts = <Product>[];
    final newMovements = <StockMovement>[];
    final wanted = <String, int>{};
    final names = <String, String>{};
    for (final item in sale.items) {
      final productId = item.productId;
      if (productId == null || item.isWeighed || item.isManual) continue;
      wanted[productId] = (wanted[productId] ?? 0) + item.qty.round();
      names[productId] = item.name;
    }
    final deducted = <String, int>{};
    wanted.forEach((productId, qty) {
      final index = products.indexWhere((item) => item.id == productId);
      if (index < 0) {
        deducted[productId] = 0;
        return;
      }
      final product = products[index];
      final before = product.stockAt(sale.branchId);
      final actual = qty > before ? before : qty;
      final after = before - actual;
      product.stockByBranch[sale.branchId] = after;
      deducted[productId] = actual;
      changedProducts.add(product);
      newMovements.add(
        _movement(
          product: product,
          branchId: sale.branchId,
          change: -actual,
          newStock: after,
          reason: 'POS sale',
          orderId: sale.id,
          note: actual < qty
              ? 'Only $before in stock for $qty sold; deducted $actual.'
              : 'Receipt ${sale.receiptNo}',
        ),
      );
    });
    sale.stockDeducted = true;
    sale.stockDeductedQty = deducted;

    final account = sale.customerId == null
        ? null
        : loyaltyAccountFor(sale.customerId!);
    final newTxs = <LoyaltyTransaction>[];
    if (account != null) {
      if (sale.loyaltyPointsRedeemed > 0 && !sale.loyaltyRedeemApplied) {
        final redeem = sale.loyaltyPointsRedeemed > account.pointsBalance
            ? account.pointsBalance
            : sale.loyaltyPointsRedeemed;
        account.pointsBalance -= redeem;
        sale.loyaltyPointsRedeemed = redeem;
        account.updatedAt = DateTime.now();
        sale.loyaltyRedeemApplied = true;
        newTxs.add(
          LoyaltyTransaction(
            id: 'redeem-pos-${sale.id}',
            customerId: account.customerId,
            memberId: account.memberId,
            type: 'redeem',
            points: -redeem,
            balanceAfter: account.pointsBalance,
            branchId: sale.branchId,
            reason: 'Redeemed at POS ${sale.receiptNo} '
                'at ${sale.branch.name}',
            orderId: sale.id,
            createdAt: DateTime.now(),
            createdBy: user?.uid ?? 'sample-admin',
            isSample: account.isSample,
          ),
        );
      }
      final earned = loyaltySettings.pointsForAmount(sale.total);
      sale.loyaltyPointsEarned = earned;
      if (earned > 0 && !sale.loyaltyEarnApplied) {
        account.pointsBalance += earned;
        account.lifetimePoints += earned;
        account.updatedAt = DateTime.now();
        sale.loyaltyEarnApplied = true;
        newTxs.add(
          LoyaltyTransaction(
            id: 'earn-pos-${sale.id}',
            customerId: account.customerId,
            memberId: account.memberId,
            type: 'earn',
            points: earned,
            balanceAfter: account.pointsBalance,
            branchId: sale.branchId,
            reason: 'Earned at POS ${sale.receiptNo} '
                'at ${sale.branch.name}',
            orderId: sale.id,
            createdAt: DateTime.now(),
            createdBy: user?.uid ?? 'sample-admin',
            isSample: account.isSample,
          ),
        );
      }
    }

    posSales = <PosSale>[sale, ...posSales];
    if (newMovements.isNotEmpty) {
      stockMovements = <StockMovement>[...newMovements, ...stockMovements];
    }
    if (newTxs.isNotEmpty) {
      loyaltyTransactions = <LoyaltyTransaction>[
        ...newTxs.reversed,
        ...loyaltyTransactions,
      ];
    }
    notifyListeners();
    await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(db.collection('pos_sales').doc(sale.id), sale.toMap());
      for (final product in changedProducts) {
        batch.set(
          db.collection('products').doc(product.id),
          <String, dynamic>{
            'stockByBranch': product.stockByBranch,
            'stock': product.totalStock,
          },
          SetOptions(merge: true),
        );
      }
      for (final movement in newMovements) {
        batch.set(
          db.collection('stock_movements').doc(movement.id),
          movement.toMap(),
        );
      }
      if (account != null && newTxs.isNotEmpty) {
        batch.set(
          db.collection('loyalty_accounts').doc(account.customerId),
          account.toMap(),
        );
        for (final tx in newTxs) {
          batch.set(
            db.collection('loyalty_transactions').doc(tx.id),
            tx.toMap(),
          );
        }
      }
      await batch.commit();
    });
    return sale;
  }

  /// Void or refund a completed POS sale (manager PIN/role checked
  /// by the caller and again by firestore.rules update rule).
  /// Restocks what was deducted once, restores redeemed points once
  /// and reverses earned points once. Cash/card refund itself is
  /// handed back / processed on the external EFTPOS terminal; this
  /// records it for daily provider totals and reconciliation.
  Future<String?> voidPosSale(
    PosSale sale, {
    required bool refund,
    required String reason,
  }) async {
    if (!sale.isCompleted) return 'Sale is already ${sale.status}.';
    if (reason.trim().isEmpty) return 'Enter a void/refund reason.';
    final changedProducts = <Product>[];
    final newMovements = <StockMovement>[];
    if (sale.stockDeducted) {
      sale.stockDeductedQty.forEach((productId, qty) {
        if (qty <= 0) return;
        final index = products.indexWhere((item) => item.id == productId);
        if (index < 0) return;
        final product = products[index];
        final after = product.stockAt(sale.branchId) + qty;
        product.stockByBranch[sale.branchId] = after;
        changedProducts.add(product);
        newMovements.add(
          _movement(
            product: product,
            branchId: sale.branchId,
            change: qty,
            newStock: after,
            reason: refund ? 'POS refund restock' : 'POS void restock',
            orderId: sale.id,
            note: 'Receipt ${sale.receiptNo}: ${reason.trim()}',
          ),
        );
      });
      sale.stockDeducted = false;
      sale.stockDeductedQty = <String, int>{};
    }

    final account = sale.customerId == null
        ? null
        : loyaltyAccountFor(sale.customerId!);
    final newTxs = <LoyaltyTransaction>[];
    if (account != null) {
      if (sale.loyaltyEarnApplied && !sale.loyaltyEarnReversed) {
        final earned = sale.loyaltyPointsEarned;
        if (earned > 0) {
          final actual =
              earned > account.pointsBalance ? account.pointsBalance : earned;
          account.pointsBalance -= actual;
          account.lifetimePoints -= earned;
          if (account.lifetimePoints < 0) account.lifetimePoints = 0;
          account.updatedAt = DateTime.now();
          newTxs.add(
            LoyaltyTransaction(
              id: 'reverse-pos-${sale.id}',
              customerId: account.customerId,
              memberId: account.memberId,
              type: 'reverse',
              points: -actual,
              balanceAfter: account.pointsBalance,
              branchId: sale.branchId,
              reason: 'POS ${refund ? 'refund' : 'void'} '
                  '${sale.receiptNo} at ${sale.branch.name}',
              orderId: sale.id,
              createdAt: DateTime.now(),
              createdBy: user?.uid ?? 'sample-admin',
              isSample: account.isSample,
            ),
          );
        }
        sale.loyaltyEarnReversed = true;
      }
      if (sale.loyaltyRedeemApplied && !sale.loyaltyRedeemRestored) {
        final redeemed = sale.loyaltyPointsRedeemed;
        if (redeemed > 0) {
          account.pointsBalance += redeemed;
          account.updatedAt = DateTime.now();
          newTxs.add(
            LoyaltyTransaction(
              id: 'restore-pos-${sale.id}',
              customerId: account.customerId,
              memberId: account.memberId,
              type: 'restore',
              points: redeemed,
              balanceAfter: account.pointsBalance,
              branchId: sale.branchId,
              reason: 'Redeemed points restored, POS '
                  '${refund ? 'refund' : 'void'} ${sale.receiptNo}',
              orderId: sale.id,
              createdAt: DateTime.now(),
              createdBy: user?.uid ?? 'sample-admin',
              isSample: account.isSample,
            ),
          );
        }
        sale.loyaltyRedeemRestored = true;
      }
    }

    sale.status = refund ? 'refunded' : 'voided';
    sale.voidReason = reason.trim();
    sale.voidedBy = user?.uid ?? 'sample-manager';
    sale.voidedAt = DateTime.now();
    if (newMovements.isNotEmpty) {
      stockMovements = <StockMovement>[...newMovements, ...stockMovements];
    }
    if (newTxs.isNotEmpty) {
      loyaltyTransactions = <LoyaltyTransaction>[
        ...newTxs.reversed,
        ...loyaltyTransactions,
      ];
    }
    notifyListeners();
    final writeError = await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(
        db.collection('pos_sales').doc(sale.id),
        sale.toMap(),
        SetOptions(merge: true),
      );
      for (final product in changedProducts) {
        batch.set(
          db.collection('products').doc(product.id),
          <String, dynamic>{
            'stockByBranch': product.stockByBranch,
            'stock': product.totalStock,
          },
          SetOptions(merge: true),
        );
      }
      for (final movement in newMovements) {
        batch.set(
          db.collection('stock_movements').doc(movement.id),
          movement.toMap(),
        );
      }
      if (account != null && newTxs.isNotEmpty) {
        batch.set(
          db.collection('loyalty_accounts').doc(account.customerId),
          account.toMap(),
        );
        for (final tx in newTxs) {
          batch.set(
            db.collection('loyalty_transactions').doc(tx.id),
            tx.toMap(),
          );
        }
      }
      await batch.commit();
    });
    if (writeError == null) {
      await _notifyBackInStockForMovements(newMovements);
    }
    return writeError;
  }

  // ---- Bill import + barcode scan (v4) ----

  /// POS / stock scan lookup: Kisaan internal label code AND the
  /// manufacturer pack barcode both find the product (UPC-A and its
  /// EAN-13 form count as the same code).
  Product? productById(String id) {
    for (final product in products) {
      if (product.id == id) return product;
    }
    return null;
  }

  Product? productByBarcode(String barcode) {
    if (normalizeBarcodeCode(barcode).isEmpty) return null;
    for (final product in products) {
      if (barcodeCodesMatch(product.effectiveInternalBarcode, barcode) ||
          barcodeCodesMatch(product.barcode, barcode)) {
        return product;
      }
    }
    return null;
  }

  /// Carton receiving lookup: exact ITF-14/GTIN-14 carton barcode.
  Product? productByCartonBarcode(String barcode) {
    final carton = cartonBarcodeCode(barcode);
    if (carton == null) return null;
    for (final product in products) {
      if (cartonBarcodeCode(product.cartonBarcode) == carton) {
        return product;
      }
    }
    return null;
  }

  String _uniqueInternalBarcode(Product product) {
    final taken = products
        .where((item) => item.id != product.id)
        .map((item) => normalizeBarcodeCode(item.effectiveInternalBarcode))
        .toSet();
    var salt = 0;
    var code = generateInternalBarcode(product.id);
    while (taken.contains(code)) {
      salt++;
      code = generateInternalBarcode(product.id, salt: salt);
    }
    return code;
  }

  /// Give every product missing one a Kisaan internal barcode and
  /// save to Firestore (merge update of the barcode fields only, so
  /// prices/stock/manufacturer barcode are never overwritten).
  /// Returns a message for the manager.
  bool _barcodeBackfillRunning = false;

  /// Automatic backfill: whenever the catalog loads and a manager
  /// is signed in, any product missing a stored KF barcode gets
  /// one generated and saved, without waiting for a manual
  /// "Generate all" tap. Display/scan already use the effective
  /// generated code, so this only persists it.
  void _autoBackfillInternalBarcodes() {
    if (_barcodeBackfillRunning || !isManager) return;
    final missing = products
        .where((product) => !product.hasStoredInternalBarcode)
        .toList();
    if (missing.isEmpty) return;
    _barcodeBackfillRunning = true;
    ensureInternalBarcodes().whenComplete(() {
      _barcodeBackfillRunning = false;
    });
  }

  Future<String> ensureInternalBarcodes() async {
    final missing =
        products.where((product) => !product.hasStoredInternalBarcode).toList();
    if (missing.isEmpty) {
      return 'All ${products.length} products already have a Kisaan '
          'barcode label code.';
    }
    if (kFirebaseConfigured && !isManager) {
      return 'Only a manager can generate barcodes for all products.';
    }
    for (final product in missing) {
      product.internalBarcode = _uniqueInternalBarcode(product);
    }
    notifyListeners();
    var saved = true;
    try {
      if (kFirebaseConfigured) await (() async {
      final db = FirebaseFirestore.instance;
      for (var start = 0; start < missing.length; start += 400) {
        final batch = db.batch();
        final end =
            start + 400 > missing.length ? missing.length : start + 400;
        for (var i = start; i < end; i++) {
          final product = missing[i];
          batch.set(
            db.collection('products').doc(product.id),
            <String, dynamic>{
              'internalBarcode': product.internalBarcode,
              'manufacturerBarcode': product.barcode,
              'updatedAt': FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );
        }
        await batch.commit();
      }
      })();
    } catch (error) {
      saved = false;
      // Clear so Generate can be retried (same codes regenerate).
      for (final product in missing) {
        product.internalBarcode = null;
      }
      notifyListeners();
      lastError = 'Barcode save failed: $error';
      notifyListeners();
    }
    return saved
        ? 'Generated Kisaan barcodes for ${missing.length} products'
            '${kFirebaseConfigured ? ' and saved to Firestore' : ' (sample mode)'}. '
            'Manufacturer barcodes were kept separate.'
        : 'Barcodes generated on screen but Firestore save failed. '
            'Check connection and tap Generate again.';
  }

  Product? matchForBillLine({String? barcode, required String name}) =>
      matchProduct(products, barcode: barcode, name: name);

  int _importCounter = 0;

  String _newProductId(String name) {
    _importCounter++;
    final slug = normalizeProductName(name).replaceAll(' ', '-');
    final trimmed = slug.length > 40 ? slug.substring(0, 40) : slug;
    return 'import-$trimmed-'
        '${DateTime.now().millisecondsSinceEpoch}-$_importCounter';
  }

  /// Import reviewed bill lines into ONE branch. Existing products get
  /// stock added (selling price kept unless updatePrices is true);
  /// new products are created sold at that branch with the reviewed
  /// selling price. Every line writes a stock movement.
  Future<BillImportSummary> importBillLines(
    List<BillImportLine> lines, {
    required String branchId,
    required bool updatePrices,
  }) async {
    var created = 0;
    var updated = 0;
    var units = 0;
    final changedProducts = <Product>[];
    final newMovements = <StockMovement>[];

    for (final line in lines) {
      if (line.qty <= 0 || line.name.trim().isEmpty) continue;
      var product = matchForBillLine(barcode: line.barcode, name: line.name);
      if (product == null) {
        product = Product(
          id: _newProductId(line.name),
          name: line.name.trim(),
          category: line.category,
          unit: line.unit,
          price: line.sellingPrice,
          stockByBranch: <String, int>{'cobblebank': 0, 'delahey': 0},
          branchIds: <String>[branchId],
          barcode: normalizeBarcodeCode(line.barcode).isEmpty
              ? null
              : normalizeBarcodeCode(line.barcode),
          costPrice: line.costPrice > 0 ? line.costPrice : null,
        );
        product.internalBarcode = _uniqueInternalBarcode(product);
        products = <Product>[product, ...products];
        created++;
      } else {
        updated++;
        if (line.costPrice > 0) product.costPrice = line.costPrice;
        final code = normalizeBarcodeCode(line.barcode);
        if (code.isNotEmpty &&
            !barcodeCodesMatch(product.internalBarcode, code)) {
          product.barcode = code;
        }
        if (!product.hasStoredInternalBarcode) {
          product.internalBarcode = _uniqueInternalBarcode(product);
        }
        if (updatePrices && line.sellingPrice > 0) {
          product.price = line.sellingPrice;
        }
        if (!product.branchIds.contains(branchId)) {
          product.branchIds = <String>[...product.branchIds, branchId];
        }
      }
      final after = product.stockAt(branchId) + line.qty;
      product.stockByBranch[branchId] = after;
      units += line.qty;
      if (!changedProducts.contains(product)) {
        changedProducts.add(product);
      }
      newMovements.add(
        _movement(
          product: product,
          branchId: branchId,
          change: line.qty,
          newStock: after,
          reason: 'Stock received - bill import',
          note: line.costPrice > 0
              ? 'Cost ${money(line.costPrice)} each'
              : null,
        ),
      );
    }

    if (newMovements.isNotEmpty) {
      stockMovements = <StockMovement>[...newMovements, ...stockMovements];
    }
    notifyListeners();
    await _persistImportedProducts(changedProducts, newMovements);
    return BillImportSummary(
      created: created,
      updated: updated,
      units: units,
    );
  }

  /// Add scanned stock to an existing product at one branch.
  Future<String?> addStockFromScan(
    Product product,
    String branchId,
    int qty,
  ) async {
    if (qty <= 0) return 'Quantity must be at least 1.';
    final wasSoldAtBranch = product.branchIds.contains(branchId);
    final beforeStock = product.stockAt(branchId);
    if (!wasSoldAtBranch) {
      product.branchIds = <String>[...product.branchIds, branchId];
    }
    final after = product.stockAt(branchId) + qty;
    product.stockByBranch[branchId] = after;
    final movement = _movement(
      product: product,
      branchId: branchId,
      change: qty,
      newStock: after,
      reason: 'Stock received - barcode scan',
    );
    stockMovements = <StockMovement>[movement, ...stockMovements];
    notifyListeners();
    final error = await _persistImportedProducts(
      <Product>[product],
      <StockMovement>[movement],
    );
    if (error != null) {
      product.stockByBranch[branchId] = beforeStock;
      if (!wasSoldAtBranch) {
        product.branchIds =
            product.branchIds.where((id) => id != branchId).toList();
      }
      stockMovements =
          stockMovements.where((item) => item.id != movement.id).toList();
      notifyListeners();
    }
    return error;
  }

  /// Receive supplier cartons into one branch: stock goes up by
  /// cartons x unitsPerCarton retail units, carton barcode/pack size
  /// are saved on the product so the next scan of the same carton is
  /// a quick receive, and an expiry batch is recorded when a date is
  /// given. Rolls back local state if the Firestore write fails.
  Future<String?> receiveCarton({
    required Product product,
    required String branchId,
    required String cartonBarcode,
    required int cartons,
    required int unitsPerCarton,
    String? cartonPackLabel,
    double? costPerCarton,
    DateTime? expiryDate,
    StoreLocation? location,
  }) async {
    if (cartons <= 0) return 'Cartons received must be at least 1.';
    if (unitsPerCarton <= 0) return 'Units per carton must be at least 1.';
    final carton = cartonBarcodeCode(cartonBarcode);
    if (carton == null) return 'That is not a valid carton barcode.';
    final totalUnits = cartons * unitsPerCarton;
    // Snapshot for rollback.
    final beforeStock = product.stockAt(branchId);
    final beforeBranchIds = List<String>.from(product.branchIds);
    final beforeCartonBarcode = product.cartonBarcode;
    final beforeUnits = product.unitsPerCarton;
    final beforePack = product.cartonPackLabel;
    final beforeCartonCost = product.cartonCostPrice;
    final beforeCost = product.costPrice;
    final beforeLocation = product.locationAt(branchId);

    if (!product.branchIds.contains(branchId)) {
      product.branchIds = <String>[...product.branchIds, branchId];
    }
    product.cartonBarcode = carton;
    product.unitsPerCarton = unitsPerCarton;
    if (cartonPackLabel != null && cartonPackLabel.trim().isNotEmpty) {
      product.cartonPackLabel = cartonPackLabel.trim();
    }
    if (costPerCarton != null && costPerCarton >= 0) {
      product.cartonCostPrice = costPerCarton;
      product.costPrice = costPerCarton / unitsPerCarton;
    }
    if (location != null && location.isSet) {
      product.locationByBranch[branchId] = location;
    }
    final after = beforeStock + totalUnits;
    product.stockByBranch[branchId] = after;
    final movement = _movement(
      product: product,
      branchId: branchId,
      change: totalUnits,
      newStock: after,
      reason: 'Stock received - carton scan',
      note: '$cartons carton(s) x $unitsPerCarton units'
          '${product.cartonPackLabel == null ? '' : ' (${product.cartonPackLabel})'}'
          ' - carton $carton'
          '${costPerCarton == null ? '' : ' - cost ${money(costPerCarton)}/carton'}'
          '${expiryDate == null ? '' : ' - expires ${opsDateLabel(expiryDate)}'}',
    );
    stockMovements = <StockMovement>[movement, ...stockMovements];
    StockBatch? batch;
    if (expiryDate != null) {
      batch = StockBatch(
        id: _opsId('batch'),
        productId: product.id,
        productName: product.name,
        branchId: branchId,
        batchCode: 'CARTON-${opsDateOnly(expiryDate)}',
        expiryDate: expiryDate,
        qty: totalUnits,
      );
      stockBatches = <StockBatch>[batch, ...stockBatches]
        ..sort((a, b) => a.expiryDate.compareTo(b.expiryDate));
    }
    notifyListeners();
    final expiryBatch = batch;
    final error = await _write(() async {
      final db = FirebaseFirestore.instance;
      final writeBatch = db.batch();
      writeBatch.set(
        db.collection('products').doc(product.id),
        product.toMap(),
        SetOptions(merge: true),
      );
      writeBatch.set(
        db.collection('stock_movements').doc(movement.id),
        movement.toMap(),
      );
      if (expiryBatch != null) {
        writeBatch.set(
          db.collection('stock_batches').doc(expiryBatch.id),
          expiryBatch.toMap(),
        );
      }
      await writeBatch.commit();
    });
    if (error != null) {
      product.stockByBranch[branchId] = beforeStock;
      product.branchIds = beforeBranchIds;
      product.cartonBarcode = beforeCartonBarcode;
      product.unitsPerCarton = beforeUnits;
      product.cartonPackLabel = beforePack;
      product.cartonCostPrice = beforeCartonCost;
      product.costPrice = beforeCost;
      product.locationByBranch[branchId] = beforeLocation;
      stockMovements =
          stockMovements.where((item) => item.id != movement.id).toList();
      if (expiryBatch != null) {
        stockBatches =
            stockBatches.where((item) => item.id != expiryBatch.id).toList();
      }
      notifyListeners();
    }
    if (error == null) {
      await _notifyBackInStockForMovements(<StockMovement>[movement]);
    }
    return error;
  }

  /// Create a product from an unknown barcode, with starting stock at
  /// the chosen branch and a movement entry.
  Future<(Product, String?)> createProductFromScan({
    required String barcode,
    required String name,
    required String category,
    required String unit,
    required double sellingPrice,
    double? oldPrice,
    double? costPrice,
    String? imageUrl,
    required String branchId,
    required int qty,
    StoreLocation location = const StoreLocation(),
    String? cartonBarcode,
    int? unitsPerCarton,
    String? cartonPackLabel,
    double? cartonCostPrice,
  }) async {
    final product = Product(
      id: _newProductId(name),
      name: name.trim(),
      category: category,
      unit: unit.trim(),
      price: sellingPrice,
      oldPrice: oldPrice,
      stockByBranch: <String, int>{'cobblebank': 0, 'delahey': 0},
      locationByBranch: <String, StoreLocation>{
        for (final id in kAllBranchIds)
          id: id == branchId ? location : const StoreLocation(),
      },
      branchIds: <String>[branchId],
      emoji: categoryIconEmoji(category, categoryByName(category)?.emoji),
      imageUrl: imageUrl?.trim().isEmpty ?? true ? null : imageUrl!.trim(),
      barcode: normalizeBarcodeCode(barcode).isEmpty
          ? null
          : normalizeBarcodeCode(barcode),
      cartonBarcode: cartonBarcodeCode(cartonBarcode),
      unitsPerCarton: unitsPerCarton,
      cartonPackLabel:
          cartonPackLabel?.trim().isEmpty ?? true ? null : cartonPackLabel!.trim(),
      cartonCostPrice: cartonCostPrice,
      costPrice: costPrice,
    );
    product.internalBarcode = _uniqueInternalBarcode(product);
    product.stockByBranch[branchId] = qty < 0 ? 0 : qty;
    products = <Product>[product, ...products];
    final movement = _movement(
      product: product,
      branchId: branchId,
      change: product.stockAt(branchId),
      newStock: product.stockAt(branchId),
      reason: 'Stock received - barcode scan',
      note: 'New product created from barcode scan',
    );
    stockMovements = <StockMovement>[movement, ...stockMovements];
    notifyListeners();
    final error = await _persistImportedProducts(
      <Product>[product],
      <StockMovement>[movement],
    );
    if (error != null) {
      products = products.where((item) => item.id != product.id).toList();
      stockMovements =
          stockMovements.where((item) => item.id != movement.id).toList();
      notifyListeners();
    }
    return (product, error);
  }

  /// Persist full product documents (new/imported fields included)
  /// plus movement entries in one Firestore batch. No-op in sample
  /// mode, where the in-memory lists are the record.
  Future<String?> _persistImportedProducts(
    List<Product> changedProducts,
    List<StockMovement> newMovements,
  ) async {
    final error = await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      for (final product in changedProducts) {
        batch.set(
          db.collection('products').doc(product.id),
          product.toMap(),
          SetOptions(merge: true),
        );
      }
      for (final movement in newMovements) {
        batch.set(
          db.collection('stock_movements').doc(movement.id),
          movement.toMap(),
        );
      }
      await batch.commit();
    });
    if (error == null) {
      await _notifyBackInStockForMovements(newMovements);
    }
    return error;
  }

  /// Returns null on success or a plain error the caller must
  /// show. Local state is rolled back on cloud failure so a
  /// failed save never looks saved until refresh.
  Future<String?> saveProduct(Product product,
      {required bool isNew}) async {
    if (!product.price.isFinite || product.price <= 0) {
      return 'Product price must be greater than zero.';
    }
    if (product.oldPrice != null &&
        (!product.oldPrice!.isFinite || product.oldPrice! < 0)) {
      return 'Old price cannot be negative.';
    }
    if (product.costPrice != null &&
        (!product.costPrice!.isFinite || product.costPrice! < 0)) {
      return 'Cost price cannot be negative.';
    }
    // Stock can never be negative, whichever screen saved it.
    for (final branchId in product.stockByBranch.keys.toList()) {
      if (product.stockByBranch[branchId]! < 0) {
        product.stockByBranch[branchId] = 0;
      }
    }
    final beforeProducts = List<Product>.from(products);
    Product? previousProduct;
    for (final item in products) {
      if (item.id == product.id) previousProduct = item;
    }
    final previousStock = <String, int>{
      for (final branchId in kAllBranchIds)
        branchId: previousProduct?.stockAt(branchId) ?? 0,
    };
    final beforePriceHistory =
        List<PriceHistoryEntry>.from(priceHistory);
    final beforeAuditLog = List<AuditEntry>.from(auditLog);
    if (!product.hasStoredInternalBarcode) {
      product.internalBarcode = _uniqueInternalBarcode(product);
    }
    // Price change on an existing product is recorded in price_history
    // plus audit_log, in the same write as the product itself. The
    // product price is shared, so branchId is 'all' (both branches).
    PriceHistoryEntry? priceChange;
    AuditEntry? audit;
    if (isNew) {
      products = <Product>[product, ...products];
    } else {
      final index = products.indexWhere((item) => item.id == product.id);
      final previous = index >= 0 ? products[index] : null;
      if (previous != null &&
          (previous.price - product.price).abs() > 0.0001) {
        priceChange = PriceHistoryEntry(
          id: _opsId('price'),
          productId: product.id,
          productName: product.name,
          oldPrice: previous.price,
          newPrice: product.price,
          branchId: 'all',
          changedBy: _actor,
        );
        audit = _auditEntry(
          'price_change',
          '${product.name}: ${money(previous.price)} -> '
              '${money(product.price)} (both branches)',
          'all',
        );
        priceHistory = <PriceHistoryEntry>[priceChange, ...priceHistory];
        auditLog = <AuditEntry>[audit, ...auditLog];
      }
      if (index >= 0) products[index] = product;
    }
    notifyListeners();
    final change = priceChange;
    final auditEntry = audit;
    final error = await _write(() async {
      final db = FirebaseFirestore.instance;
      if (change == null || auditEntry == null) {
        await db.collection('products').doc(product.id).set(product.toMap());
        return;
      }
      final batch = db.batch();
      batch.set(db.collection('products').doc(product.id), product.toMap());
      batch.set(
          db.collection('price_history').doc(change.id), change.toMap());
      batch.set(
          db.collection('audit_log').doc(auditEntry.id), auditEntry.toMap());
      await batch.commit();
    });
    if (error != null) {
      products = beforeProducts;
      priceHistory = beforePriceHistory;
      auditLog = beforeAuditLog;
      notifyListeners();
    } else if (!isNew) {
      // Product edit can raise stock without a movement entry.
      await _notifyBackInStockForMovements(<StockMovement>[
        for (final branchId in kAllBranchIds)
          if (product.stockAt(branchId) > (previousStock[branchId] ?? 0))
            _movement(
              product: product,
              branchId: branchId,
              change:
                  product.stockAt(branchId) - (previousStock[branchId] ?? 0),
              newStock: product.stockAt(branchId),
              reason: 'Stock updated - product edit',
            ),
      ]);
    }
    return error;
  }

  /// Bulk Admin Popular selection. Newly popular products keep an
  /// existing rank, or receive the next ranks in selection order.
  Future<void> setPopularProducts(
    Set<String> productIds, {
    required bool popular,
  }) async {
    if (productIds.isEmpty) return;
    var nextRank = products
            .where((p) => p.isPopular && p.popularRank < 999)
            .fold<int>(0, (max, p) => p.popularRank > max ? p.popularRank : max) +
        1;
    final changed = <Product>[];
    for (final product in products) {
      if (!productIds.contains(product.id)) continue;
      product.isPopular = popular;
      if (popular && product.popularRank >= 999) {
        product.popularRank = nextRank++;
      }
      changed.add(product);
    }
    notifyListeners();
    await _write(() async {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      for (final product in changed) {
        batch.set(
          db.collection('products').doc(product.id),
          <String, dynamic>{
            'isPopular': product.isPopular,
            'popularRank': product.popularRank,
            'rating': product.rating,
            'reviewCount': product.reviewCount,
          },
          SetOptions(merge: true),
        );
      }
      await batch.commit();
    });
  }

  Future<String?> deleteProduct(Product product) async {
    final index = products.indexWhere((item) => item.id == product.id);
    products.removeWhere((item) => item.id == product.id);
    notifyListeners();
    final error = await _write(
      () => FirebaseFirestore.instance
          .collection('products')
          .doc(product.id)
          .delete(),
    );
    if (error != null && index >= 0) {
      products.insert(
          index > products.length ? products.length : index, product);
      notifyListeners();
    }
    return error;
  }

  Future<String?> saveOffer(Offer offer,
      {required bool isNew}) async {
    if (offer.offerPrice != null &&
        (!offer.offerPrice!.isFinite || offer.offerPrice! < 0)) {
      return 'Offer price cannot be negative.';
    }
    if (offer.discountPercent != null &&
        (!offer.discountPercent!.isFinite ||
            offer.discountPercent! < 0 ||
            offer.discountPercent! > 100)) {
      return 'Discount percent must be between 0 and 100.';
    }
    final before = List<Offer>.from(offers);
    if (isNew) {
      offers = <Offer>[offer, ...offers];
    } else {
      final index = offers.indexWhere((item) => item.id == offer.id);
      if (index >= 0) offers[index] = offer;
    }
    notifyListeners();
    final error = await _write(
      () => FirebaseFirestore.instance
          .collection('offers')
          .doc(offer.id)
          .set(offer.toMap()),
    );
    if (error != null) {
      offers = before;
      notifyListeners();
    }
    return error;
  }

  Future<String?> deleteOffer(Offer offer) async {
    final index = offers.indexWhere((item) => item.id == offer.id);
    offers.removeWhere((item) => item.id == offer.id);
    notifyListeners();
    final error = await _write(
      () => FirebaseFirestore.instance
          .collection('offers')
          .doc(offer.id)
          .delete(),
    );
    if (error != null && index >= 0) {
      offers.insert(
          index > offers.length ? offers.length : index, offer);
      notifyListeners();
    }
    return error;
  }

  /// Save ONE branch settings document only:
  /// store_settings/cobblebank or store_settings/delahey.
  Future<void> saveSettings(String branchId) async {
    final branchSettings = settingsFor(branchId);
    settingsByBranch[branchId] = branchSettings;
    notifyListeners();
    await _write(
      () => FirebaseFirestore.instance
          .collection('store_settings')
          .doc(branchId)
          .set(branchSettings.toMap()),
    );
  }

  bool updatingProductImages = false;

  /// Manager: write the relevant illustration asset (imageAsset) onto
  /// every existing Firestore product, e.g. Dabur Honey -> honey jar,
  /// Fruit Juices -> juice bottle, Aachi Sambar -> sambar packet.
  /// Merge-only: prices, stock and owner real photo imageUrl are
  /// never overwritten. Customer app reads imageAsset live; it also
  /// maps by name, so images show even before this button is tapped.
  Future<String?> updateProductImagesToFirestore() async {
    if (!kFirebaseConfigured) {
      return 'Firebase is not configured in this build.';
    }
    if (!isManager) {
      return 'Only a manager can update product images.';
    }
    if (updatingProductImages) return 'Image update is already running.';
    updatingProductImages = true;
    notifyListeners();
    try {
      String normalize(String value) => value
          .toLowerCase()
          .replaceAll('&', ' and ')
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ');

      // Catalog is the source of truth for the 109 extracted products.
      // Match Firestore docs by document id first, then normalized name,
      // so renamed/re-imported docs still get the correct illustration.
      final catalogById = <String, String>{};
      final catalogByName = <String, String>{};
      for (final product in sampleProducts()) {
        final asset = product.imageAsset ??
            relevantProductAsset(name: product.name, category: product.category);
        if (asset == null) continue;
        catalogById[product.id] = asset;
        catalogByName[normalize(product.name)] = asset;
      }

      final db = FirebaseFirestore.instance;
      final snap = await db.collection('products').get();
      if (snap.docs.isEmpty) {
        return 'Product image update failed: no products found in '
            'Firestore. Import the catalog first, then tap Update again.';
      }
      var updated = 0;
      var alreadyCorrect = 0;
      var noRelevant = 0;
      final assetByDocId = <String, String>{};
      for (final doc in snap.docs) {
        final data = doc.data();
        final name = (data['name'] ?? '').toString();
        final category = (data['category'] ?? '').toString();
        final asset = catalogById[doc.id] ??
            catalogByName[normalize(name)] ??
            relevantProductAsset(name: name, category: category);
        if (asset == null) {
          noRelevant++;
          continue;
        }
        assetByDocId[doc.id] = asset;
        if ((data['imageAsset'] ?? '').toString() == asset) {
          alreadyCorrect++;
        }
      }
      if (assetByDocId.isEmpty) {
        return 'Product image update failed: 0 of ${snap.docs.length} '
            'Firestore products matched a relevant illustration. '
            'Check product names/categories, then tap Update again.';
      }
      // Merge-write every matched product (even if already correct) so
      // the count means docs actually written/confirmed in Firestore,
      // never a misleading 0 when all 109 already had the right asset.
      final entries = assetByDocId.entries.toList();
      for (var start = 0; start < entries.length; start += 400) {
        final batch = db.batch();
        final end = start + 400 > entries.length ? entries.length : start + 400;
        for (var i = start; i < end; i++) {
          batch.set(
            db.collection('products').doc(entries[i].key),
            <String, dynamic>{
              'imageAsset': entries[i].value,
              'updatedAt': FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );
        }
        await batch.commit();
        updated += end - start;
      }
      // Reflect locally too; Firestore stream will confirm.
      for (final product in products) {
        product.imageAsset = assetByDocId[product.id] ??
            catalogByName[normalize(product.name)] ??
            relevantProductAsset(name: product.name, category: product.category) ??
            product.imageAsset;
      }
      notifyListeners();
      return 'Updated relevant product images for $updated of '
          '${snap.docs.length} products in Firestore '
          '($alreadyCorrect already correct). $noRelevant products have '
          'no relevant illustration and keep the Kisaan logo. Real photo '
          'URLs, prices and stock were not changed.';
    } catch (error) {
      return 'Product image update failed: $error';
    } finally {
      updatingProductImages = false;
      notifyListeners();
    }
  }

  /// Manager seed/update of the extracted Kisaan catalog into the
  /// live Firestore project. Adds only missing product/offer ids, so
  /// it can never overwrite real prices or stock already in Firestore.
  Future<String?> importCatalogToFirestore() async {
    if (!kFirebaseConfigured) {
      return 'Firebase is not configured in this build.';
    }
    if (!isManager) {
      return 'Only a manager can import the catalog to Firestore.';
    }
    if (importingCatalog) return 'Catalog import is already running.';
    importingCatalog = true;
    notifyListeners();
    try {
      final db = FirebaseFirestore.instance;
      final existingSnap = await db.collection('products').get();
      final existingIds = existingSnap.docs.map((d) => d.id).toSet();
      final catalog = sampleProducts()
          .where((product) => !existingIds.contains(product.id))
          .toList();
      final existingOffers = await db.collection('offers').get();
      final existingOfferIds =
          existingOffers.docs.map((d) => d.id).toSet();
      final catalogOffers = sampleOffers()
          .where((offer) => !existingOfferIds.contains(offer.id))
          .toList();
      if (catalog.isEmpty && catalogOffers.isEmpty) {
        return 'Firestore catalog is already up to date. No products '
            'were overwritten.';
      }
      final writes = <Future<void> Function(WriteBatch)>[];
      for (final product in catalog) {
        writes.add((batch) async {
          batch.set(db.collection('products').doc(product.id), <String, dynamic>{
            ...product.toMap(),
            'catalogSource': 'extracted-kisaan-catalog',
            'priceStatus': product.id == 'ext-painted-matki-diya'
                ? 'source-price-shown-13.95-owner-confirm'
                : 'sample-price-needs-owner-check',
            'importedBy': user?.uid ?? '',
            'importedAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        });
      }
      for (final offer in catalogOffers) {
        writes.add((batch) async {
          batch.set(db.collection('offers').doc(offer.id), <String, dynamic>{
            ...offer.toMap(),
            'catalogSource': 'extracted-kisaan-catalog',
            'importedBy': user?.uid ?? '',
            'importedAt': FieldValue.serverTimestamp(),
          });
        });
      }
      for (final entry in defaultBranchSettings().entries) {
        writes.add((batch) async {
          batch.set(
            db.collection('store_settings').doc(entry.key),
            <String, dynamic>{
              ...entry.value.toMap(),
              'updatedAt': FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          );
        });
      }
      writes.add((batch) async {
        batch.set(
          db.collection('loyalty_settings').doc('main'),
          loyaltySettings.toMap(),
          SetOptions(merge: true),
        );
      });
      // Firestore batches are capped at 500 writes; chunk safely.
      for (var start = 0; start < writes.length; start += 400) {
        final batch = db.batch();
        final end = start + 400 > writes.length ? writes.length : start + 400;
        for (var i = start; i < end; i++) {
          await writes[i](batch);
        }
        await batch.commit();
      }
      return 'Added ${catalog.length} missing products and '
          '${catalogOffers.length} offers to Firestore. Existing '
          'products were not overwritten. Prices are labelled sample '
          'until the owner confirms them, except Painted Matki Diya.';
    } catch (error) {
      return 'Catalog import failed: $error';
    } finally {
      importingCatalog = false;
      notifyListeners();
    }
  }

  void addSampleData() {
    final existingIds = products.map((product) => product.id).toSet();
    for (final product in sampleProducts()) {
      if (!existingIds.contains(product.id)) products.add(product);
    }
    final orderIds = orders.map((order) => order.id).toSet();
    for (final order in sampleOrders()) {
      if (!orderIds.contains(order.id)) orders.add(order);
    }
    final accountIds =
        loyaltyAccounts.map((account) => account.customerId).toSet();
    for (final account in sampleLoyaltyAccounts()) {
      if (!accountIds.contains(account.customerId)) {
        loyaltyAccounts.add(account);
      }
    }
    final txIds = loyaltyTransactions.map((tx) => tx.id).toSet();
    for (final tx in sampleLoyaltyTransactions()) {
      if (!txIds.contains(tx.id)) loyaltyTransactions.add(tx);
    }
    final posIds = posSales.map((sale) => sale.id).toSet();
    for (final sale in samplePosSales()) {
      if (!posIds.contains(sale.id)) posSales.add(sale);
    }
    final movementIds = stockMovements.map((item) => item.id).toSet();
    for (final movement in sampleStockMovements()) {
      if (!movementIds.contains(movement.id)) {
        stockMovements.add(movement);
      }
    }
    notifyListeners();
  }

  void removeSampleData() {
    products.removeWhere((product) => product.isSample);
    orders.removeWhere((order) => order.isSample);
    offers.removeWhere((offer) => offer.isSample);
    stockMovements.removeWhere((movement) => movement.isSample);
    loyaltyAccounts.removeWhere((account) => account.isSample);
    loyaltyTransactions.removeWhere((tx) => tx.isSample);
    posSales.removeWhere((sale) => sale.isSample);
    notifyListeners();
  }

  /// Returns null on success, or a plain error the caller must
  /// show. A failed cloud save must never look saved in Admin
  /// while Customer never receives it (unpublished rules etc).
  Future<String?> _write(Future<void> Function() action) async {
    if (!kFirebaseConfigured) return null;
    try {
      await action();
      return null;
    } catch (error) {
      lastError = 'Cloud save failed - Customer will not see this change. Publish the updated firestore.rules in groceriesapps, then try again. $error';
      notifyListeners();
      return lastError;
    }
  }

  void _startFirestore() {
    try {
      final db = FirebaseFirestore.instance;
      _subs.add(
        db.collection('products').snapshots().listen((snapshot) {
          products = snapshot.docs
              .map((doc) => Product.fromMap(doc.id, doc.data()))
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          catalogLoading = false;
          _autoBackfillInternalBarcodes();
          catalogFromFirestore = true;
          catalogError = null;
          notifyListeners();
        }, onError: (Object error) {
          catalogLoading = false;
          catalogError = 'Products could not load from Firestore: $error';
          lastError = catalogError;
          notifyListeners();
        }),
      );
      _subs.add(
        db.collection('categories').snapshots().listen((snapshot) {
          categories = mergeShopCategories(
            snapshot.docs
                .map((doc) => ShopCategory.fromMap(doc.id, doc.data()))
                .toList(),
          );
          categoriesFromFirestore = true;
          categoriesError = null;
          notifyListeners();
        }, onError: (Object error) {
          categoriesError = 'Categories load failed: $error';
          notifyListeners();
        }),
      );
      _subs.add(
        db.collection('offers').snapshots().listen((snapshot) {
          offers = snapshot.docs
              .map((doc) => Offer.fromMap(doc.id, doc.data()))
              .toList();
          offersFromFirestore = true;
          notifyListeners();
        }, onError: (Object error) {
          lastError = 'Offers load failed: $error';
          notifyListeners();
        }),
      );
      _subs.add(
        db.collection('store_settings').snapshots().listen(
          (snapshot) {
            settingsFromFirestore = snapshot.docs.isNotEmpty;
            for (final doc in snapshot.docs) {
              if (kAllBranchIds.contains(doc.id)) {
                settingsByBranch[doc.id] =
                    StoreSettings.fromMap(doc.id, doc.data());
              }
            }
            notifyListeners();
          },
          onError: (Object _) {},
        ),
      );
      _subs.add(
        db.collection('loyalty_settings').doc('main').snapshots().listen(
          (snapshot) {
            final data = snapshot.data();
            if (data != null) {
              loyaltySettings = LoyaltySettings.fromMap(data);
              notifyListeners();
            }
          },
          onError: (Object _) {},
        ),
      );
    } catch (error) {
      catalogLoading = false;
      catalogError = 'Firebase start failed: $error';
      lastError = catalogError;
    }
  }

  void _stopStaffFirestore() {
    _ordersRetryTimer?.cancel();
    _ordersRetryTimer = null;
    _ordersListenerGeneration++;
    _ordersSub?.cancel();
    _ordersSub = null;
    _ordersListenersUid = null;
    ordersLive = false;
    ordersReconnecting = false;
    for (final sub in _staffSubs) {
      sub.cancel();
    }
    _staffSubs.clear();
    _staffListenersUid = null;
  }

  void _resetOrderAlertBaseline(String uid) {
    if (_ordersListenersUid == uid && _ordersBaselineReady) return;
    _ordersBaselineReady = false;
    _knownOrderIds.clear();
    _alertedOrderIds.clear();
    unseenNewOrders.clear();
    ordersError = null;
    _ordersRetryAttempt = 0;
  }

  /// Dedicated live orders listener with self-retry. A Firestore
  /// listener that errors (permission-denied during sign-in/token
  /// refresh, network drop, laptop sleep) is finished and never
  /// recovers by itself, which is why a new customer order could
  /// stay invisible until a manual refresh. Here every error
  /// schedules a restart with backoff, and ensureOrdersLive() /
  /// retryOrdersNow() can revive it instantly.
  void _startOrdersListener(String uid, {bool force = false}) {
    if (!kFirebaseConfigured || _disposed) return;
    if (!force && _ordersSub != null && _ordersListenersUid == uid) return;
    _resetOrderAlertBaseline(uid);
    _ordersRetryTimer?.cancel();
    _ordersRetryTimer = null;
    _ordersSub?.cancel();
    _ordersListenersUid = uid;
    final generation = ++_ordersListenerGeneration;
    ordersReconnecting = true;
    notifyListeners();
    try {
      _ordersSub = FirebaseFirestore.instance
          .collection('orders')
          .snapshots()
          .listen(
        (snapshot) {
          if (_disposed || generation != _ordersListenerGeneration) return;
          _handleOrdersSnapshot(snapshot);
        },
        onError: (Object error) {
          if (_disposed || generation != _ordersListenerGeneration) return;
          _ordersSub = null;
          ordersLive = false;
          ordersReconnecting = true;
          ordersError =
              'Live orders paused - reconnecting automatically. $error';
          notifyListeners();
          _scheduleOrdersRetry(uid, generation);
        },
        cancelOnError: true,
      );
    } catch (error) {
      _ordersSub = null;
      ordersLive = false;
      ordersReconnecting = true;
      ordersError = 'Live orders paused - reconnecting automatically. $error';
      notifyListeners();
      _scheduleOrdersRetry(uid, generation);
    }
  }

  void _scheduleOrdersRetry(String uid, int generation) {
    _ordersRetryTimer?.cancel();
    _ordersRetryAttempt++;
    final seconds = _ordersRetryAttempt <= 1
        ? 2
        : _ordersRetryAttempt == 2
            ? 5
            : _ordersRetryAttempt == 3
                ? 10
                : 30;
    _ordersRetryTimer = Timer(Duration(seconds: seconds), () {
      if (_disposed || generation != _ordersListenerGeneration) return;
      if (_authUid != uid || staffRole == null) return;
      _startOrdersListener(uid, force: true);
    });
  }

  void _handleOrdersSnapshot(
      QuerySnapshot<Map<String, dynamic>> snapshot) {
    final byId = <String, ShopOrder>{};
    for (final doc in snapshot.docs) {
      // Dedupe by document id: one Firestore order, one row, one alert.
      byId[doc.id] = ShopOrder.fromMap(doc.id, doc.data());
    }
    final next = byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    if (!_ordersBaselineReady) {
      // First snapshot after sign-in is the baseline: existing
      // orders appear immediately with no sound or banner.
      _knownOrderIds
        ..clear()
        ..addAll(byId.keys);
      _ordersBaselineReady = true;
    } else {
      final arrived = <ShopOrder>[];
      for (final change in snapshot.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final order = byId[change.doc.id];
        if (order == null) continue;
        if (_knownOrderIds.contains(order.id)) continue;
        if (_alertedOrderIds.contains(order.id)) continue;
        if (order.status != 'new') continue;
        // Ignore very old documents surfacing on a reconnect; a
        // genuinely missed recent order still alerts.
        if (DateTime.now().difference(order.createdAt) >
            const Duration(hours: 2)) {
          continue;
        }
        arrived.add(order);
      }
      // Fallback for any added document docChanges did not report.
      for (final order in next) {
        if (_knownOrderIds.contains(order.id) ||
            _alertedOrderIds.contains(order.id) ||
            order.status != 'new' ||
            arrived.any((item) => item.id == order.id)) {
          continue;
        }
        if (DateTime.now().difference(order.createdAt) >
            const Duration(minutes: 10)) {
          continue;
        }
        arrived.add(order);
      }
      if (arrived.isNotEmpty) {
        arrived.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        for (final order in arrived) {
          _alertedOrderIds.add(order.id);
          if (!unseenNewOrders.any((item) => item.id == order.id)) {
            unseenNewOrders.add(order);
          }
        }
        if (newOrderSoundEnabled) {
          _newOrderSound.play().then((played) {
            newOrderSoundBlocked = !played;
            notifyListeners();
          }, onError: (Object _) {
            newOrderSoundBlocked = true;
            notifyListeners();
          });
        }
      }
      _knownOrderIds.addAll(byId.keys);
    }

    orders = next;
    ordersFromFirestore = true;
    ordersLive = true;
    ordersReconnecting = false;
    ordersError = null;
    ordersLastUpdatedAt = DateTime.now();
    _ordersRetryAttempt = 0;
    if (lastError?.startsWith('Orders load failed:') ?? false) {
      lastError = null;
    }
    notifyListeners();
  }


  /// Start orders/POS/loyalty/operations listeners only after the
  /// signed-in account has passed the staff/{uid} role check.
  /// Restarting them here fixes fresh-login permission-denied on
  /// Windows, where pre-login listeners do not recover by
  /// themselves after authentication succeeds.
  void _startStaffFirestore(String uid) {
    if (!kFirebaseConfigured || _disposed) return;
    if (_staffListenersUid == uid && _staffSubs.isNotEmpty) return;
    _stopStaffFirestore();
    _staffListenersUid = uid;
    operationsError = null;
    // Orders first and independent: new customer orders must show
    // immediately even if another staff collection errors.
    _startOrdersListener(uid, force: true);
    try {
      final db = FirebaseFirestore.instance;
      _staffSubs.add(
        db.collection('loyalty_accounts').snapshots().listen(
          (snapshot) {
            loyaltyAccounts = snapshot.docs
                .map((doc) => LoyaltyAccount.fromMap(doc.id, doc.data()))
                .toList()
              ..sort((a, b) => b.pointsBalance.compareTo(a.pointsBalance));
            notifyListeners();
          },
          onError: (Object _) {},
        ),
      );
      _staffSubs.add(
        db
            .collection('loyalty_transactions')
            .orderBy('createdAt', descending: true)
            .limit(200)
            .snapshots()
            .listen(
          (snapshot) {
            loyaltyTransactions = snapshot.docs
                .map((doc) =>
                    LoyaltyTransaction.fromMap(doc.id, doc.data()))
                .toList();
            notifyListeners();
          },
          onError: (Object _) {},
        ),
      );
      _staffSubs.add(
        db
            .collection('pos_sales')
            .orderBy('createdAt', descending: true)
            .limit(300)
            .snapshots()
            .listen((snapshot) {
          posSales = snapshot.docs
              .map((doc) => PosSale.fromMap(doc.id, doc.data()))
              .toList();
          notifyListeners();
        }, onError: (Object _) {}),
      );
      _staffSubs.add(db.collection('gift_cards').snapshots().listen((snap){giftCards=snap.docs.map((d)=>GiftCard.fromMap(d.id,d.data())).toList()..sort((x,y)=>y.createdAt.compareTo(x.createdAt));notifyListeners();},onError:(Object error){operationsError ??= 'Gift cards could not load from Firestore. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      _staffSubs.add(db.collection('promo_codes').snapshots().listen((snap){promoCodes=snap.docs.map((d)=>PromoCode.fromMap(d.id,d.data())).toList()..sort((x,y)=>x.code.compareTo(y.code));promoCodesFromFirestore=true;promoLoadError=null;notifyListeners();maybeAutoRepairDefaultPromos();},onError:(Object error){promoCodes=<PromoCode>[];promoLoadError='$error';operationsError ??= 'Promo codes could not load from Firestore. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      _staffSubs.add(db.collection('notifications').snapshots().listen((snap){notifications=snap.docs.map((d)=>AppNotification.fromMap(d.id,d.data())).toList()..sort((x,y)=>y.createdAt.compareTo(x.createdAt));notifyListeners();},onError:(Object error){operationsError ??= 'Notifications could not load from Firestore. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      _staffSubs.add(db.collection('customer_notifications').snapshots().listen((snap){customerNotifications=snap.docs.map((d)=>AppNotification.fromMap(d.id,d.data())).toList()..sort((x,y)=>y.createdAt.compareTo(x.createdAt));notifyListeners();},onError:(Object error){operationsError ??= 'Customer notifications could not load. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      _staffSubs.add(db.collection('reviews').snapshots().listen((snap){reviews=snap.docs.map((d)=>ShopReview.fromMap(d.id,d.data())).toList()..sort((x,y)=>y.createdAt.compareTo(x.createdAt));notifyListeners();},onError:(Object error){operationsError ??= 'Reviews could not load from Firestore. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      _staffSubs.add(db.collection('referrals').snapshots().listen((snap){referrals=snap.docs.map((d)=>ReferralRecord.fromMap(d.id,d.data())).toList()..sort((x,y)=>y.createdAt.compareTo(x.createdAt));notifyListeners();},onError:(Object error){operationsError ??= 'Referrals could not load from Firestore. Publish the updated firestore.rules in groceriesapps. $error';notifyListeners();}));
      // Operations (v27). Errors are surfaced once on the Operations
      // page (operationsError), not as a global banner, because the
      // updated rules for these collections may not be published yet.
      void opsError(String collection, Object error) {
        operationsError ??=
            'Operations data ($collection) could not load. Publish the '
            'updated firestore.rules for suppliers, purchase_orders, '
            'stock_batches, price_history, audit_log and '
            'back_in_stock_requests, then reopen Admin. $error';
        notifyListeners();
      }

      _staffSubs.add(db.collection('suppliers').snapshots().listen((snap) {
        suppliers = snap.docs
            .map((d) => Supplier.fromMap(d.id, d.data()))
            .toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        notifyListeners();
      }, onError: (Object e) => opsError('suppliers', e)));
      _staffSubs.add(db.collection('purchase_orders').snapshots().listen((snap) {
        purchaseOrders = snap.docs
            .map((d) => PurchaseOrder.fromMap(d.id, d.data()))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        notifyListeners();
      }, onError: (Object e) => opsError('purchase_orders', e)));
      _staffSubs.add(db.collection('stock_batches').snapshots().listen((snap) {
        stockBatches = snap.docs
            .map((d) => StockBatch.fromMap(d.id, d.data()))
            .toList()
          ..sort((a, b) => a.expiryDate.compareTo(b.expiryDate));
        notifyListeners();
      }, onError: (Object e) => opsError('stock_batches', e)));
      _staffSubs.add(db
          .collection('price_history')
          .orderBy('createdAt', descending: true)
          .limit(300)
          .snapshots()
          .listen((snap) {
        priceHistory = snap.docs
            .map((d) => PriceHistoryEntry.fromMap(d.id, d.data()))
            .toList();
        notifyListeners();
      }, onError: (Object e) => opsError('price_history', e)));
      _staffSubs.add(db
          .collection('audit_log')
          .orderBy('createdAt', descending: true)
          .limit(300)
          .snapshots()
          .listen((snap) {
        auditLog =
            snap.docs.map((d) => AuditEntry.fromMap(d.id, d.data())).toList();
        notifyListeners();
      }, onError: (Object e) => opsError('audit_log', e)));
      _staffSubs.add(db.collection('back_in_stock_requests').snapshots().listen(
          (snap) {
        backInStockRequests = snap.docs
            .map((d) => BackInStockRequest.fromMap(d.id, d.data()))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        notifyListeners();
      }, onError: (Object e) => opsError('back_in_stock_requests', e)));
      _staffSubs.add(db.collection('staff').snapshots().listen((snap) {
        staffMembers = snap.docs
            .map((d) => StaffMemberView.fromMap(d.id, d.data()))
            .toList()
          ..sort((a, b) => a.role.compareTo(b.role));
        if (authenticatedIsManager) {
          trustedTerminal = true;
          trustedManagerUid = _authUid;
          trustedManagerName = staffName ?? user?.displayName;
          trustedManagerEmail = staffEmail ?? user?.email;
          trustedSessionExpired = false;
          trustedStaffMembers = List<StaffMemberView>.from(staffMembers);
          _saveTrustedTerminal();
          _maybeLockTrustedTerminal();
        }
        notifyListeners();
      }, onError: (Object _) {}));
      _staffSubs.add(
        db
            .collection('stock_movements')
            .orderBy('createdAt', descending: true)
            .limit(100)
            .snapshots()
            .listen((snapshot) {
          stockMovements = snapshot.docs
              .map((doc) => StockMovement.fromMap(doc.id, doc.data()))
              .toList();
          notifyListeners();
        }, onError: (Object _) {}),
      );
    } catch (error) {
      lastError = 'Staff data could not start loading: $error';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopStaffFirestore();
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }
}

/// Initialise Firebase only when real Kisaan Foods config is present.
/// Never crash the app on missing or placeholder config.
Future<void> initFirebaseIfConfigured() async {
  if (!kFirebaseConfigured) return;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (kIsWeb) {
      // Keep the staff session in browser local storage so hot
      // restart / refresh restores Home instead of the login page.
      await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
    }
  } catch (_) {
    // App continues in sample/local mode; fix config and restart.
  }
}


/// One reviewed bill line, ready to import. Admin edits these in the
/// review list; nothing reaches stock until Import is confirmed.
class BillImportLine {
  BillImportLine({
    required this.name,
    required this.qty,
    required this.costPrice,
    required this.sellingPrice,
    required this.category,
    this.unit = '',
    this.barcode,
  });

  String name;
  int qty;
  double costPrice;
  double sellingPrice;
  String category;
  String unit;
  String? barcode;
}

class BillImportSummary {
  const BillImportSummary({
    required this.created,
    required this.updated,
    required this.units,
  });

  final int created;
  final int updated;
  final int units;
}
