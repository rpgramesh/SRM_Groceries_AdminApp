import 'package:flutter_test/flutter_test.dart';
import 'package:kisaan_foods_admin/models.dart';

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
    expect(defaultCategoryEmoji('Vessels'), '🍽️');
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
}
