import 'package:flutter_test/flutter_test.dart';
import 'package:kisaan_foods_admin/models.dart';
import 'package:kisaan_foods_admin/operations_models.dart';

void main() {
  test('sample money formatting', () {
    expect(money(12.5), 'A\$12.50');
  });

  test('loyalty earn 1 point per A\$1 paid', () {
    final settings = LoyaltySettings();
    expect(settings.pointsForAmount(49.99), 49);
    expect(settings.pointsForAmount(0), 0);
  });

  test('loyalty redeem 200 points = A\$10 with limits', () {
    final settings = LoyaltySettings();
    expect(settings.discountForPoints(200), 10);
    // Balance 260, cart A\$50: one 200 block (50% cap = A\$25).
    expect(
      settings.maxRedeemPoints(balance: 260, cartTotal: 50),
      200,
    );
    // Below minimum redeem: nothing.
    expect(
      settings.maxRedeemPoints(balance: 120, cartTotal: 50),
      0,
    );
    // Small cart: 50% cap blocks a full A\$10 block.
    expect(
      settings.maxRedeemPoints(balance: 820, cartTotal: 15),
      0,
    );
    // Large cart and balance: whole blocks only.
    expect(
      settings.maxRedeemPoints(balance: 820, cartTotal: 200),
      800,
    );
  });

  test('loyalty tiers Bronze Silver Gold', () {
    final settings = LoyaltySettings();
    expect(settings.tierForLifetime(120), 'Bronze');
    expect(settings.tierForLifetime(640), 'Silver');
    expect(settings.tierForLifetime(1820), 'Gold');
  });

  test('POS cash change and split payment cover', () {
    expect(posChangeDue(owing: 24.99, tendered: 50), 25.01);
    expect(posChangeDue(owing: 24.99, tendered: 20), 0);
    expect(
      posPaymentsCover(30, <PosPayment>[
        PosPayment(method: 'card_external', amount: 20),
        PosPayment(method: 'cash', amount: 10, tendered: 20),
      ]),
      isTrue,
    );
    expect(
      posPaymentsCover(30, <PosPayment>[
        PosPayment(method: 'cash', amount: 10, tendered: 10),
      ]),
      isFalse,
    );
  });

  test('POS sale cash/card totals and weighed line', () {
    final sale = PosSale(
      id: 'pos-test',
      receiptNo: 'KF-TEST',
      branchId: 'cobblebank',
      items: <PosSaleItem>[
        PosSaleItem(
          name: 'Vegetables',
          unit: 'kg',
          unitPrice: 6.50,
          qty: 0.8,
          isWeighed: true,
          isManual: true,
        ),
      ],
      subtotal: 5.20,
      discountAmount: 0,
      loyaltyDiscount: 0,
      total: 30,
      payments: <PosPayment>[
        PosPayment(method: 'cash', amount: 10, tendered: 20),
        PosPayment(method: 'card_external', amount: 20),
      ],
      createdAt: DateTime(2026, 12, 21),
    );
    expect(sale.items.first.lineTotal, 5.20);
    expect(sale.cashPaid, 10);
    expect(sale.cardPaid, 20);
    expect(sale.changeGiven, 10);
    expect(sale.paymentLabel, 'Split payment');
  });

  test('POS providers, status, masking and totals', () {
    final zeller = PosPayment(
      method: 'zeller',
      amount: 20,
      reference: 'ZELLER-123456',
      authCode: 'AUTH-9876',
      status: 'approved',
      terminalName: 'Zeller Terminal',
    );
    final squarePending = PosPayment(
      method: 'square',
      amount: 10,
      status: 'pending',
    );
    expect(zeller.methodLabel, 'Zeller');
    expect(zeller.maskedReference, '****3456');
    expect(zeller.maskedAuthCode, '****9876');
    expect(posPaymentsCover(30, <PosPayment>[zeller, squarePending]), isFalse);
    expect(
      PosPayment.fromMap(<String, dynamic>{
        'method': 'card_external',
        'amount': 5,
      }).method,
      'external_eftpos',
    );
    final sale = PosSale(
      id: 'pos-provider-test',
      receiptNo: 'KF-PROVIDER',
      branchId: 'cobblebank',
      items: const <PosSaleItem>[],
      subtotal: 30,
      discountAmount: 0,
      loyaltyDiscount: 0,
      total: 30,
      payments: <PosPayment>[
        zeller,
        PosPayment(method: 'cash', amount: 10, tendered: 10),
      ],
      createdAt: DateTime(2026, 12, 22),
    );
    expect(posProviderTotals(<PosSale>[sale])['zeller'], 20);
    expect(posProviderTotals(<PosSale>[sale])['cash'], 10);
  });
  test('categories merge defaults with live overrides', () {
    final merged = mergeShopCategories(<ShopCategory>[
      const ShopCategory(
        id: 'frozen',
        name: 'Frozen',
        emoji: '🧊',
        sortOrder: 5,
        isActive: false,
      ),
      const ShopCategory(
        id: 'fresh-fruit',
        name: 'Fresh Fruit',
        emoji: '🍎',
        sortOrder: 15,
      ),
    ]);
    expect(merged.first.name, 'Frozen');
    expect(merged.first.isActive, isFalse);
    expect(merged.where((c) => c.name == 'Frozen').length, 1);
    expect(merged[2].name, 'Fresh Fruit');
    expect(categorySlug('Tea/Coffee & Drinks'), 'tea-coffee-and-drinks');
  });


  test('live product category shows without category document', () {
    final names = categoryNamesFromCategoriesAndProducts(
      defaultShopCategories(),
      <Product>[
        Product(
          id: 'plate',
          name: 'Plate',
          category: 'Vessels',
          unit: '1',
          price: 10,
        ),
      ],
      branchId: 'cobblebank',
    );
    expect(names, contains('Vessels'));
    expect(defaultCategoryEmoji('Vessels'), '🍽');
    expect(categoryIconEmoji('Atta & Rice'), '🌾');
    expect(categoryIconEmoji('Spices & Masala', '🌶️'), '🌶');
    expect(categoryIconEmoji('All'), '🍽');
  });

  test('shelf unit price and member wallet barcode', () {
    expect(unitPriceLabel(5.70, '567gram'), '\$1.01 per 100g');
    expect(unitPriceLabel(19.99, '10 kg'), '\$2.00 per kg');
    expect(unitPriceLabel(6.49, '5 pc'), '\$1.30 each');
    expect(unitPriceLabel(10, '1'), '');
    expect(shelfPriceDollars(5.70), '5');
    expect(shelfPriceCents(5.70), '70');
    final code = memberBarcodeCode('KF-M-1001');
    expect(isValidEan13(code), isTrue);
    expect(code.startsWith('29'), isTrue);
    expect(memberRedemptionCode('KF-M-1001').length, 4);
  });

  test('operations contract maps and expiry alerts', () {
    final now = DateTime.now();
    final batch = StockBatch(
      id: 'b1',
      productId: 'p1',
      productName: 'Paneer',
      branchId: 'delahey',
      batchCode: 'B-1',
      expiryDate: now.add(const Duration(days: 14)),
      qty: 4,
    );
    expect(batch.expiringSoon, isTrue);
    expect(batch.isExpired, isFalse);
    expect(batch.toMap()['expiryDate'], opsDateOnly(batch.expiryDate));
    final expired = StockBatch.fromMap('b2', <String, dynamic>{
      'productId': 'p1',
      'productName': 'Paneer',
      'branchId': 'cobblebank',
      'batchCode': 'B-0',
      'expiryDate': opsDateOnly(now.subtract(const Duration(days: 1))),
      'qty': 2,
      'createdAt': now.toIso8601String(),
    });
    expect(expired.isExpired, isTrue);
    expect(expired.needsAlert, isTrue);

    final po = PurchaseOrder.fromMap('po1', <String, dynamic>{
      'supplier': 'Wholesale',
      'branchId': 'cobblebank',
      'status': 'ordered',
      'items': <Map<String, dynamic>>[
        <String, dynamic>{
          'productId': 'p1',
          'name': 'Paneer',
          'qty': 3,
          'cost': 2.5,
        },
      ],
      'total': 7.5,
      'createdAt': now.toIso8601String(),
      'receivedAt': null,
    });
    expect(po.total, 7.5);
    expect(po.isOpen, isTrue);
    expect(po.toMap()['items'], isA<List<dynamic>>());

    final request = BackInStockRequest.fromMap('r1', <String, dynamic>{
      'productId': 'p1',
      'productName': 'Paneer',
      'branchId': 'cobblebank',
      'customerId': 'c1',
      'email': 'a@example.com',
      'status': 'pending',
      'createdAt': now.toIso8601String(),
    });
    expect(request.isPending, isTrue);
  });

  test('reorder and GST export CSV with 1/11 estimate', () {
    final product = Product(
      id: 'p1',
      name: 'Rice, Basmati',
      category: 'Atta & Rice',
      unit: '5 kg',
      price: 11,
      stockByBranch: <String, int>{'cobblebank': 2, 'delahey': 20},
      costPrice: 8,
    );
    final csv = reorderCsv(
        <({Product product, String branchId})>[
          (product: product, branchId: 'cobblebank'),
        ]);
    expect(csv, contains('"Rice, Basmati"'));
    expect(csv, contains(',18,8.00,144.00'));
    expect(gstEstimate(110), 10);
    expect(suggestedReorderQty(2), 18);

    final export = buildSalesExport(
      orders: <ShopOrder>[
        ShopOrder(
          id: 'o1',
          pickupCode: 'KF1',
          customerName: 'A',
          customerPhone: '',
          customerId: 'c1',
          items: const <OrderItem>[],
          total: 110,
          pickupTime: '',
          createdAt: DateTime(2026, 12, 22),
          status: 'completed',
        ),
        ShopOrder(
          id: 'o2',
          pickupCode: 'KF2',
          customerName: 'B',
          customerPhone: '',
          customerId: 'c2',
          items: const <OrderItem>[],
          total: 55,
          pickupTime: '',
          createdAt: DateTime(2026, 12, 22),
          status: 'cancelled',
        ),
      ],
      posSales: const <PosSale>[],
      branchFilter: 'all',
    );
    expect(export.orderCount, 1);
    expect(export.combinedTotal, 110);
    expect(export.gst, 10);
    expect(export.csv, contains('GST estimate only'));
  });

  test('offer scheduling window', () {
    final now = DateTime.now();
    final live = Offer(
      id: 'of1',
      title: 'Live',
      detail: '',
      startsAt: now.subtract(const Duration(days: 1)),
      endsAt: now,
    );
    expect(live.activeAt('cobblebank'), isTrue);
    expect(live.scheduleStatusLabel, 'Live');
    final future = Offer(
      id: 'of2',
      title: 'Future',
      detail: '',
      startsAt: now.add(const Duration(days: 2)),
    );
    expect(future.activeAt('cobblebank'), isFalse);
    expect(future.scheduleStatusLabel, 'Scheduled');
    final roundTrip = Offer.fromMap('of1', live.toMap());
    expect(roundTrip.startsAt, isNotNull);
    expect(roundTrip.endsAt, isNotNull);
  });


  test('offer end time countdown and legacy date-only end', () {
    final now = DateTime(2026, 12, 23, 20, 0, 0);
    final offer = Offer(
      id: 'timer',
      title: 'Timer',
      detail: '',
      endsAt: now.add(const Duration(days: 2, hours: 3, minutes: 4, seconds: 5)),
    );
    expect(offer.countdownLabelAt(now), 'Ends in 2d 03h 04m 05s');
    expect(offer.endLabel, contains('11:04 PM'));
    final scheduled = Offer(
      id: 'scheduled',
      title: 'Scheduled',
      detail: '',
      startsAt: now.add(const Duration(hours: 1, minutes: 2, seconds: 3)),
    );
    expect(scheduled.countdownLabelAt(now), isNot(contains('Starts')));
    final legacy = Offer(
      id: 'legacy',
      title: 'Legacy',
      detail: '',
      endsAt: DateTime(2026, 12, 23),
    );
    expect(legacy.effectiveEndsAt, DateTime(2026, 12, 23, 23, 59, 59));
    expect(legacy.activeAt('cobblebank', now), isTrue);
  });

  test('offer selected products image and price round trip', () {
    final product = Product(
      id: 'p1',
      name: 'Fresh Tomatoes',
      category: 'Fresh Vegetables',
      unit: '500 g',
      price: 4,
      imageAsset: 'assets/images/products/tomato.png',
    );
    final offer = Offer(
      id: 'deepavali',
      title: 'Deepavali Offer',
      detail: 'Selected product offer',
      productIds: const <String>['p1'],
      productNames: const <String>['Fresh Tomatoes'],
      imageUrl: 'https://example.com/offer.jpg',
      customImageUrl: 'https://example.com/custom-offer.webp',
      imageAsset: 'assets/images/products/tomato.png',
      offerPrice: 2.99,
    );
    final roundTrip = Offer.fromMap('deepavali', offer.toMap());
    expect(roundTrip.productIds, <String>['p1']);
    expect(roundTrip.productNames, <String>['Fresh Tomatoes']);
    expect(roundTrip.imageUrl, 'https://example.com/offer.jpg');
    expect(roundTrip.customImageUrl,
        'https://example.com/custom-offer.webp');
    expect(roundTrip.effectiveCustomImageUrl,
        'https://example.com/custom-offer.webp');
    expect(directImageUrlError('https://example.com/custom-offer.webp'),
        isNull);
    expect(directImageUrlError('https://example.com/free-vector/diwali'),
        isNotNull);
    expect(roundTrip.imageAsset, 'assets/images/products/tomato.png');
    expect(roundTrip.priceForProduct(product), 2.99);
    expect(roundTrip.priceLabel, 'A\$2.99');

    final percentOffer = Offer(
      id: 'percent',
      title: 'Percent',
      detail: '',
      productIds: const <String>['p1'],
      discountPercent: 25,
    );
    expect(percentOffer.priceForProduct(product), 3);
    expect(percentOffer.priceLabel, '25% off');
  });

  test('popular product fields round trip and sort by rank', () {
    final second = Product(
      id: 'p2', name: 'Second', category: 'Snacks & Biscuits',
      unit: 'pack', price: 2, isPopular: true, popularRank: 2,
      rating: 4.8, reviewCount: 20,
    );
    final first = Product.fromMap('p1', <String, dynamic>{
      'name': 'First', 'category': 'Atta & Rice', 'unit': '10 kg',
      'price': 10, 'isPopular': true, 'popularRank': 1,
      'rating': 4.5, 'reviewCount': 12,
    });
    final sorted = <Product>[second, first]..sort(comparePopularProducts);
    expect(sorted.first.id, 'p1');
    expect(first.toMap()['isPopular'], isTrue);
    expect(first.ratingLabel, '4.5 (12)');
  });

  test('promo sync fields keep active and disabled Admin states', () {
    final live = PromoCode.fromMap('KICKSTART101', <String, dynamic>{
      'code': 'KICKSTART101', 'title': 'KICKSTART101',
      'percentOff': 30, 'minimumSpend': 30, 'isActive': true,
    });
    final disabled = PromoCode.fromMap('KISAAN10', <String, dynamic>{
      'code': 'KISAAN10', 'title': '10% off groceries',
      'percentOff': 10, 'minimumSpend': 30, 'isActive': false,
    });
    expect(live.isActive, isTrue);
    expect(live.validFor(100, 'cobblebank'), isTrue);
    expect(disabled.isActive, isFalse);
    expect(disabled.validFor(100, 'cobblebank'), isFalse);
    expect(disabled.toMap()['isActive'], isFalse);
    expect(normalizePromoCode(' kickstart 101 '), 'KICKSTART101');
    expect(normalizePromoCode('Kisaan-10'), 'KISAAN10');
  });

  test('store location is per branch and backward compatible', () {
    final product = Product.fromMap('loc', <String, dynamic>{
      'name': 'Rice',
      'category': 'Atta & Rice',
      'unit': '5 kg',
      'price': 10,
      'locationByBranch': <String, dynamic>{
        'cobblebank': <String, dynamic>{
          'aisle': '3',
          'rack': 'R2',
          'shelf': 'S1',
        },
        'delahey': <String, dynamic>{'aisle': '7'},
      },
    });
    expect(product.locationLabelAt('cobblebank'),
        'Aisle 3 · Rack R2 · Shelf S1');
    expect(product.locationLabelAt('delahey'), 'Aisle 7');
    expect(product.toMap()['locationByBranch'], isA<Map>());
    final legacy = Product.fromMap('legacy', <String, dynamic>{
      'name': 'Dal',
      'category': 'Atta & Rice',
      'unit': '1 kg',
      'price': 5,
      'aisleNumber': '2',
      'rackNumber': 'B',
    });
    expect(legacy.locationLabelAt('cobblebank'), 'Aisle 2 · Rack B');
    final aisle10 = Product(
      id: 'a10', name: 'A10', category: 'Snacks', unit: '1', price: 1,
      locationByBranch: const <String, StoreLocation>{
        'cobblebank': StoreLocation(aisle: '10'),
      },
    );
    final aisle2 = Product(
      id: 'a2', name: 'A2', category: 'Snacks', unit: '1', price: 1,
      locationByBranch: const <String, StoreLocation>{
        'cobblebank': StoreLocation(aisle: '2'),
      },
    );
    expect(compareProductStoreLocation(aisle2, aisle10, 'cobblebank'),
        lessThan(0));
  });

  test('carton ITF-14 barcode and pack size round trip', () {
    // Pace Farm eggs carton: 6 trays x 30 eggs.
    expect(cartonBarcodeCode('19313715600303'), '19313715600303');
    expect(cartonBarcodeCode('(01)19313715600303'), '19313715600303');
    expect(retailBarcodeFromCarton('19313715600303'), '9313715600306');
    // Ordinary retail pack and padded GTIN-13 are not cartons.
    expect(cartonBarcodeCode('9313715600306'), isNull);
    expect(cartonBarcodeCode('09313715600306'), isNull);
    final product = Product(
      id: 'eggs',
      name: 'Pace Farm Large Eggs',
      category: 'Dairy & Fresh',
      unit: '30 eggs',
      price: 12,
      barcode: '9313715600306',
      cartonBarcode: '19313715600303',
      unitsPerCarton: 6,
      cartonPackLabel: '6 x 30 eggs',
      cartonCostPrice: 54,
    );
    final restored = Product.fromMap('eggs', product.toMap());
    expect(restored.cartonBarcode, '19313715600303');
    expect(restored.unitsPerCarton, 6);
    expect(restored.cartonPackLabel, '6 x 30 eggs');
    expect(restored.cartonCostPrice, 54);
  });
}
