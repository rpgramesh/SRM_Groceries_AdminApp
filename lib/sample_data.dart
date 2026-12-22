// Extracted demo catalog. Identical in Customer and Admin apps.
//
// Product and brand names below were extracted from the client's own
// public Instagram posts (@kisaanfoods_cobblebank) and public listings.
// See EXTRACTED_DATA.md at the package root for every source.
// Prices, pack sizes, stock and branch availability are SAMPLE values
// except Painted Matki Diya A$13.95 shown in a festival source post.
// Sample prices must never be charged to a real customer.

import 'models.dart';
import 'product_images.dart';

List<Product> sampleProducts() {
  Product p(
    String id,
    String name,
    String category,
    String unit,
    double price,
    String emoji, {
    double? oldPrice,
    int cobblebankStock = 24,
    int delaheyStock = 18,
    List<String>? branchIds,
    bool isAvailable = true,
    String? barcode,
    double? costPrice,
  }) {
    return Product(
      id: id,
      name: name,
      category: category,
      unit: unit,
      price: price,
      oldPrice: oldPrice,
      stockByBranch: <String, int>{
        'cobblebank': cobblebankStock,
        'delahey': delaheyStock,
      },
      branchIds: branchIds,
      isAvailable: isAvailable,
      isSample: true,
      emoji: emoji,
      imageAsset: relevantProductAsset(name: name, category: category),
      barcode: barcode,
      internalBarcode: generateInternalBarcode(id),
      costPrice: costPrice,
    );
  }

  const cobblebankOnly = <String>['cobblebank'];

  return <Product>[
    // Atta & Rice - extracted brands.
    p('ext-aashirvaad-atta', 'Aashirvaad Atta', 'Atta & Rice', '10 kg',
        19.99, '🌾',
        oldPrice: 22.99, barcode: 'KF-ATTA-TEST', costPrice: 15.40),
    p('ext-aashirvaad-multigrain', 'Aashirvaad Atta with Multigrains',
        'Atta & Rice', '5 kg', 14.49, '🌾'),
    p('ext-aashirvaad-sharbati', 'Aashirvaad Select Sharbati Atta',
        'Atta & Rice', '5 kg', 15.99, '🌾'),
    p('ext-daawat-biryani', 'Daawat Biryani Basmati Rice', 'Atta & Rice',
        '5 kg', 21.99, '🍚'),
    p('ext-daawat-rozana', 'Daawat Rozana Rice', 'Atta & Rice', '5 kg',
        16.49, '🍚'),
    p('ext-devnayee-rice', 'Devnayee Rice', 'Atta & Rice', '5 kg', 15.49,
        '🍚'),
    p('ext-tata-toor-dal', 'Tata Sampann Toor Dal', 'Atta & Rice', '1 kg',
        5.49, '🫘'),
    // Spices & Masala - extracted brands.
    p('ext-mdh-kitchen-king', 'MDH Kitchen King Masala', 'Spices & Masala',
        '100 g', 3.49, '🧂'),
    p('ext-mdh-kashmiri', 'MDH Kashmiri Mirch Red Chilli Powder',
        'Spices & Masala', '100 g', 3.99, '🌶️'),
    p('ext-everest-garam', 'Everest Garam Masala', 'Spices & Masala',
        '100 g', 3.79, '🧂'),
    p('ext-everest-chaat', 'Everest Chaat Masala', 'Spices & Masala',
        '100 g', 2.99, '🧂'),
    p('ext-aachi-sambar', 'Aachi Sambar Powder', 'Spices & Masala', '200 g',
        4.29, '🍲'),
    p('ext-tata-salt', 'Tata Salt', 'Spices & Masala', '1 kg', 2.49, '🧂'),
    p('ext-catch-salt', 'Catch Table Salt', 'Spices & Masala', '1 kg', 2.29,
        '🧂'),
    p('ext-aashirvaad-salt', 'Aashirvaad Iodised Salt', 'Spices & Masala',
        '1 kg', 2.39, '🧂'),
    // Dairy & Fresh - extracted brands and bakery items.
    p('ext-amul-curd', 'Amul Curd', 'Dairy & Fresh', '400 g', 4.99, '🥛',
        delaheyStock: 0),
    p('ext-amul-taaza', 'Amul Taaza Milk', 'Dairy & Fresh', '1 L', 3.49,
        '🥛'),
    p('ext-mother-dairy-milk', 'Mother Dairy Milk', 'Dairy & Fresh', '1 L',
        3.29, '🥛'),
    p('ext-gowardhan-ghee', 'Gowardhan Pure Cow Ghee', 'Dairy & Fresh',
        '1 L', 16.99, '🧈', oldPrice: 18.99),
    p('ext-activia', 'Activia Yogurt', 'Dairy & Fresh', 'pack', 6.49, '🥛'),
    p('ext-danoninho', 'Danoninho', 'Dairy & Fresh', 'pack', 5.99, '🥛'),
    p('ext-yakult', 'Yakult', 'Dairy & Fresh', '5 pack', 5.49, '🥛'),
    p('ext-britannia-bread', 'Britannia Sandwich White Bread',
        'Dairy & Fresh', 'loaf', 4.49, '🍞'),
    p('ext-kulcha', 'Street Style Baked Kulcha', 'Dairy & Fresh', 'pack',
        6.99, '🫓', branchIds: cobblebankOnly),
    p('ext-pao-buns', 'Soft Pao Buns', 'Dairy & Fresh', 'pack', 5.49, '🍞',
        branchIds: cobblebankOnly),
    p('ext-fresh-cakes', 'Fresh Cakes', 'Dairy & Fresh', 'each', 24.99,
        '🎂', branchIds: cobblebankOnly, cobblebankStock: 6),
    p('ext-eggs', 'Eggs', 'Dairy & Fresh', '12 pack', 7.99, '🥚'),
    // Snacks & Biscuits - extracted brands.
    p('ext-parle-g', 'Parle-G Biscuits', 'Snacks & Biscuits', 'pack', 2.99,
        '🍪'),
    p('ext-parle-hide-seek', 'Parle Hide & Seek Biscuits',
        'Snacks & Biscuits', 'pack', 3.49, '🍪'),
    p('ext-parle-monaco', 'Parle Monaco Classic Crackers',
        'Snacks & Biscuits', 'pack', 3.29, '🥨'),
    p('ext-parle-5050', 'Parle 50-50 Biscuits', 'Snacks & Biscuits', 'pack',
        3.19, '🍪'),
    p('ext-britannia-goodday', 'Britannia Good Day Cashew Cookies',
        'Snacks & Biscuits', 'pack', 3.99, '🍪'),
    p('ext-mcvities-digestive', "McVitie's Digestive Biscuits",
        'Snacks & Biscuits', 'pack', 4.49, '🍪'),
    p('ext-mcvities-choco', "McVitie's Digestive Choco Fills",
        'Snacks & Biscuits', 'pack', 4.99, '🍪'),
    p('ext-lays', "Lay's Chips", 'Snacks & Biscuits', 'pack', 3.99, '🥔'),
    p('ext-lays-tango', "Lay's Spanish Tomato Tango Chips",
        'Snacks & Biscuits', 'pack', 3.99, '🥔', cobblebankStock: 0),
    p('ext-kurkure', 'Kurkure Masala Munch', 'Snacks & Biscuits', 'pack',
        3.49, '🌶️'),
    p('ext-haldirams-bhujia', "Haldiram's Aloo Bhujia", 'Snacks & Biscuits',
        'pack', 4.29, '🥨'),
    p('ext-cadbury-chocobakes', 'Cadbury Chocobakes Cookies',
        'Snacks & Biscuits', 'pack', 4.79, '🍪'),
    p('ext-oreo', 'Oreo Original Biscuits', 'Snacks & Biscuits', 'pack',
        4.49, '🍪'),
    // Low at Cobblebank on purpose, so Admin Low stock and Customer
    // "Only 4 left" can be checked in the demo.
    p('ext-maggi', 'Maggi 2-Minute Noodles', 'Snacks & Biscuits', 'pack',
        2.49, '🍜',
        cobblebankStock: 4, barcode: 'KF-MAGGI-TEST', costPrice: 0.85),
    p('ext-kelloggs-cornflakes', "Kellogg's Corn Flakes",
        'Snacks & Biscuits', 'box', 6.99, '🥣'),
    // Frozen - no frozen brands were extracted; clearly sample items so
    // the category is ready for the client real range.
    p('sample-frozen-samosa', 'Frozen Punjabi Samosa (sample)', 'Frozen',
        '12 pc', 9.99, '🥟'),
    p('sample-frozen-paratha', 'Frozen Malabar Paratha (sample)', 'Frozen',
        '5 pc', 6.49, '🫓'),
    // Fresh Vegetables - extracted fresh range.
    p('ext-tomatoes', 'Fresh Tomatoes', 'Fresh Vegetables', '500 g', 3.99,
        '🍅', cobblebankStock: 30, delaheyStock: 22),
    p('ext-lettuce', 'Lettuce', 'Fresh Vegetables', 'each', 3.49, '🥬'),
    p('ext-iceberg', 'Iceberg Lettuce', 'Fresh Vegetables', 'each', 3.99,
        '🥬'),
    p('ext-peppers', 'Peppers', 'Fresh Vegetables', '500 g', 4.99, '🫑'),
    p('ext-green-peppers', 'Green Peppers', 'Fresh Vegetables', '500 g',
        4.49, '🫑'),
    p('ext-leafy-greens', 'Leafy Greens', 'Fresh Vegetables', 'bunch', 2.99,
        '🌿'),
    p('ext-strawberries', 'Strawberries', 'Fresh Vegetables', 'punnet',
        5.99, '🍓', cobblebankStock: 14, delaheyStock: 0),
    p('ext-bananas', 'Bananas', 'Fresh Vegetables', '1 kg', 3.99, '🍌'),
    p('ext-apples', 'Apples', 'Fresh Vegetables', '1 kg', 4.99, '🍎'),
    // Tea/Coffee & Drinks - extracted brands.
    p('ext-tata-tea-premium', 'Tata Tea Premium', 'Tea/Coffee & Drinks',
        '500 g', 7.99, '🍵'),
    p('ext-tata-tea-agni', 'Tata Tea Agni', 'Tea/Coffee & Drinks', '500 g',
        6.49, '🍵'),
    p('ext-tata-tea-gold', 'Tata Tea Gold', 'Tea/Coffee & Drinks', '500 g',
        8.49, '🍵'),
    p('ext-red-label', 'Red Label Tea', 'Tea/Coffee & Drinks', '500 g',
        7.49, '🍵'),
    p('ext-horlicks', 'Horlicks', 'Tea/Coffee & Drinks', '500 g', 9.99,
        '🥛'),
    p('ext-dabur-honey', 'Dabur Honey', 'Tea/Coffee & Drinks', '500 g',
        11.99, '🍯'),
    p('ext-dabur-chyawanprash', 'Dabur Chyawanprash',
        'Tea/Coffee & Drinks', '500 g', 12.99, '🫙'),
    p('ext-nescafe-can', 'Nescafe Canned Coffee', 'Tea/Coffee & Drinks',
        'can', 3.99, '☕'),
    p('ext-starbucks-frappuccino', 'Starbucks Frappuccino',
        'Tea/Coffee & Drinks', 'bottle', 5.49, '☕'),
    p('ext-monster', 'Monster Energy Drink', 'Tea/Coffee & Drinks', 'can',
        4.49, '🥤'),
    p('ext-prime', 'Prime Hydration Drink', 'Tea/Coffee & Drinks', 'bottle',
        4.99, '🥤'),
    p('ext-mountain-dew', 'Mountain Dew', 'Tea/Coffee & Drinks', 'bottle',
        3.49, '🥤'),
    p('ext-juices', 'Fruit Juices', 'Tea/Coffee & Drinks', 'bottle', 4.99,
        '🧃'),
    // Household - extracted oils and detergent.
    p('ext-fortune-oil', 'Fortune Cooking Oil', 'Household', '1 L', 8.99,
        '🫙'),
    p('ext-fortune-sunlite', 'Fortune Sunlite Cooking Oil', 'Household',
        '1 L', 8.49, '🫙'),
    p('ext-saffola-total', 'Saffola Total Oil', 'Household', '1 L', 9.49,
        '🫙'),
    p('ext-saffola-active', 'Saffola Active Oil', 'Household', '1 L', 9.99,
        '🫙'),
    p('ext-tide', 'Tide Detergent', 'Household', 'pack', 14.99, '🧺'),
    // Festival - extracted seasonal range.
    p('ext-rakhi', 'Rakhis and Rakhi Gift Boxes', 'Festival',
        'each', 9.99, '🎀', cobblebankStock: 20, delaheyStock: 12),
    p('ext-toran', 'Festival Torans and Decorations', 'Festival', 'each',
        12.99, '🏵️'),

    // Festival / fasting / eggless bakery - extracted 2026-12-22 from
    // Kisaan Facebook/Instagram festival posts. Prices sample except
    // Painted Matki Diya A$13.95 shown in source post.
    p('ext-viya-rajgira', 'Viya Rajgira Amaranth Flour', 'Atta & Rice',
        '500 g', 5.99, '🌾'),
    p('ext-desi-samak', 'Desi Samak Rice', 'Atta & Rice', '500 g', 5.49,
        '🍚'),
    p('ext-shubh-samo', 'Shubh Samo Moriya', 'Atta & Rice', '500 g', 5.49,
        '🌾'),
    p('ext-viya-kuttu', 'Viya Kuttu Buckwheat Flour', 'Atta & Rice',
        '500 g', 5.99, '🌾'),
    p('ext-sehaj-singharra', 'Sehaj Singharra Atta', 'Atta & Rice',
        '500 g', 5.99, '🌾'),
    p('ext-viya-moraiyo', 'Viya Moraiyo-Samo Flour', 'Atta & Rice',
        '500 g', 5.49, '🌾'),
    p('ext-desi-sabudana', 'Desi Sabudana', 'Atta & Rice', '500 g', 4.99,
        '⚪'),
    p('ext-lof-fasting-chips', 'LOF Fasting Potato Chips',
        'Snacks & Biscuits', 'pack', 3.99, '🥔'),
    p('ext-royal-gold-aloo', "Sam's Royal Gold Aloo Masala Chips",
        'Snacks & Biscuits', 'pack', 3.99, '🥔'),
    p('ext-avinyam-sabudana-papad', 'Avinyam Sabudana Papad',
        'Snacks & Biscuits', 'pack', 4.49, '🫓'),
    p('ext-mothers-sabudana-papad', "Mother's Recipe Sabudana Papad",
        'Snacks & Biscuits', 'pack', 4.49, '🫓'),
    p('ext-mothers-potato-papad', "Mother's Recipe Potato Papad",
        'Snacks & Biscuits', 'pack', 4.49, '🫓'),
    p('ext-vinayak-sabudana-papad', 'Vinayak Sabudana Papad',
        'Snacks & Biscuits', 'pack', 4.29, '🫓'),
    p('ext-round-mathi', 'Round Mathi Plates (Karwa Chauth)',
        'Snacks & Biscuits', 'pack', 6.99, '🫓'),
    p('ext-karwa-mathi', 'Karwa Chauth Mathi', 'Snacks & Biscuits',
        'pack', 6.49, '🫓'),
    p('ext-feniya', 'Feniya', 'Snacks & Biscuits', 'pack', 6.99, '🍬'),
    p('ext-wirsa-sugar-candy', 'WIRSA Sugar Candy', 'Snacks & Biscuits',
        'pack', 4.99, '🍬'),
    p('ext-mathri', 'Mathri Snacks', 'Snacks & Biscuits', 'pack', 5.49,
        '🥨'),
    p('ext-indian-sweets-tub', 'Indian Sweets Tub', 'Snacks & Biscuits',
        'tub', 12.99, '🍮'),
    p('ext-eggless-chocolate-cake', 'Eggless Chocolate Cake',
        'Dairy & Fresh', 'each', 29.99, '🎂',
        branchIds: cobblebankOnly, cobblebankStock: 4),
    p('ext-eggless-vanilla-cake', 'Eggless Vanilla Cake with Sprinkles',
        'Dairy & Fresh', 'each', 27.99, '🎂',
        branchIds: cobblebankOnly, cobblebankStock: 4),
    p('ext-eggless-redvelvet-cake', 'Eggless Red Velvet Cake',
        'Dairy & Fresh', 'each', 31.99, '🎂',
        branchIds: cobblebankOnly, cobblebankStock: 4),
    p('ext-red-velvet-chunri', 'Red Velvet Chunri', 'Festival', 'each',
        9.99, '🧣'),
    p('ext-painted-matki-diya', 'Painted Matki Diya', 'Festival', 'each',
        13.95, '🪔'),
    p('ext-kumkum-jar', 'Kumkum Jar', 'Festival', 'each', 4.99, '🔴'),
    p('ext-mata-shringar-bangles', 'Mata Ka Shringar Bangles',
        'Festival', 'set', 12.99, '⭕'),
    p('ext-glass-bangles', 'Glass Bangles', 'Festival', 'set', 9.99,
        '⭕'),
    p('ext-puja-thali', 'Puja Thali', 'Festival', 'each', 14.99, '🪔'),
    p('ext-decorated-pot', 'Decorated Red and Gold Pot', 'Festival',
        'each', 16.99, '🏺'),
    p('ext-clay-diya', 'Traditional Clay Diya', 'Festival', 'pack',
        6.99, '🪔'),
    p('ext-clay-diya-set', 'Painted Clay Diya Set', 'Festival', 'set',
        12.99, '🪔'),
    p('ext-peacock-diya-stand', 'Metal Peacock Diya Stand', 'Festival',
        'each', 19.99, '🪔'),
    p('ext-temple-diya-set', 'Temple Diya Set', 'Festival', 'set', 17.99,
        '🪔'),
    p('ext-flower-garland', 'Artificial Flower Garland', 'Festival',
        'each', 8.99, '🌼'),
    p('ext-rangoli-kit', 'Rangoli Kit', 'Festival', 'kit', 9.99, '🎨'),
    p('ext-rangoli-colour', 'Rangoli Colour Powder', 'Festival', 'pack',
        6.99, '🎨'),
  ];
}

List<Offer> sampleOffers() {
  return <Offer>[
    Offer(
      id: 'extracted-membership-rewards',
      title: 'Kisaan Rewards: 200 points = A\$10 off',
      detail:
          'Earn 1 point for every A\$1 on a completed pickup order. '
          'Sample member points are labelled sample in this demo.',
      isSample: true,
    ),
    Offer(
      id: 'extracted-fresh-vegetables',
      title: 'Fresh daily vegetables',
      detail:
          'Extracted store offer: fresh vegetables and daily essentials '
          'at Cobblebank and Delahey. Sample prices in app.',
      productIds: const <String>['ext-tomatoes', 'ext-peppers', 'ext-bananas'],
      productNames: const <String>[
        'Fresh Tomatoes',
        'Peppers',
        'Bananas',
      ],
      isSample: true,
    ),
    Offer(
      id: 'extracted-mehndi-cobblebank',
      title: 'Complimentary mehndi at Cobblebank',
      detail:
          'Extracted promo: spend A\$100 in a single day, free mehndi '
          'Wednesday 3 pm onwards. Confirm current dates with the store.',
      branchIds: const <String>['cobblebank'],
      isSample: true,
    ),
  ];
}

List<ShopOrder> sampleOrders() {
  final now = DateTime.now();
  return <ShopOrder>[
    ShopOrder(
      id: 'sample-order-cobblebank',
      pickupCode: 'KF-1001',
      customerName: 'Sample Customer',
      customerPhone: '0400 000 001',
      customerId: 'sample-member-1',
      branchId: kCobblebank.id,
      branchName: kCobblebank.name,
      branchAddress: kCobblebank.address,
      items: <OrderItem>[
        OrderItem(
          productId: 'ext-aashirvaad-atta',
          name: 'Aashirvaad Atta',
          unit: '10 kg',
          price: 19.99,
          qty: 1,
        ),
        OrderItem(
          productId: 'ext-amul-curd',
          name: 'Amul Curd',
          unit: '400 g',
          price: 4.99,
          qty: 2,
        ),
      ],
      total: 29.97,
      pickupTime: 'Today 6:30 pm',
      createdAt: now.subtract(const Duration(minutes: 25)),
      status: 'new',
      isSample: true,
    ),
    ShopOrder(
      id: 'sample-order-delahey',
      pickupCode: 'KF-1002',
      customerName: 'Sample Customer 2',
      customerPhone: '0400 000 002',
      customerId: 'sample-member-2',
      branchId: kDelahey.id,
      branchName: kDelahey.name,
      branchAddress: kDelahey.address,
      items: <OrderItem>[
        OrderItem(
          productId: 'ext-daawat-rozana',
          name: 'Daawat Rozana Rice',
          unit: '5 kg',
          price: 16.49,
          qty: 1,
        ),
      ],
      total: 16.49,
      pickupTime: 'Today 7:00 pm',
      createdAt: now.subtract(const Duration(hours: 2)),
      status: 'ready',
      isSample: true,
    ),
  ];
}

/// Sample stock history for sample/local mode only. Every entry is
/// labelled sample. Real history lives in Firestore stock_movements
/// once Firebase is configured.
List<StockMovement> sampleStockMovements() {
  final now = DateTime.now();
  return <StockMovement>[
    StockMovement(
      id: 'sample-movement-1',
      productId: 'ext-aashirvaad-atta',
      productName: 'Aashirvaad Atta',
      branchId: 'cobblebank',
      change: 24,
      newStock: 24,
      reason: 'Stock received (sample)',
      createdAt: now.subtract(const Duration(days: 1)),
      createdBy: 'sample-admin',
      isSample: true,
    ),
    StockMovement(
      id: 'sample-movement-2',
      productId: 'ext-maggi',
      productName: 'Maggi 2-Minute Noodles',
      branchId: 'cobblebank',
      change: -6,
      newStock: 4,
      reason: 'Correction (sample)',
      createdAt: now.subtract(const Duration(hours: 5)),
      createdBy: 'sample-admin',
      isSample: true,
    ),
    StockMovement(
      id: 'sample-movement-3',
      productId: 'ext-daawat-rozana',
      productName: 'Daawat Rozana Rice',
      branchId: 'delahey',
      change: 18,
      newStock: 18,
      reason: 'Stock received (sample)',
      createdAt: now.subtract(const Duration(hours: 3)),
      createdBy: 'sample-admin',
      isSample: true,
    ),
  ];
}

/// Sample loyalty members for sample/local mode only, clearly labelled
/// sample. One per tier so Bronze/Silver/Gold can be checked: lifetime
/// 120 = Bronze, 640 = Silver, 1820 = Gold with default thresholds.
/// Real members live in Firestore loyalty_accounts/{uid}.
List<LoyaltyAccount> sampleLoyaltyAccounts() {
  return <LoyaltyAccount>[
    LoyaltyAccount(
      customerId: 'sample-member-1',
      memberId: 'KF-M-1001',
      name: 'Sample Member (Silver)',
      email: 'sample.member@example.com',
      phone: '0400 000 001',
      homeBranchId: 'cobblebank',
      pointsBalance: 260,
      lifetimePoints: 640,
      isSample: true,
    ),
    LoyaltyAccount(
      customerId: 'sample-member-2',
      memberId: 'KF-M-1002',
      name: 'Sample Member 2 (Bronze)',
      phone: '0400 000 002',
      homeBranchId: 'delahey',
      pointsBalance: 120,
      lifetimePoints: 120,
      isSample: true,
    ),
    LoyaltyAccount(
      customerId: 'sample-member-3',
      memberId: 'KF-M-1003',
      name: 'Sample Member 3 (Gold)',
      phone: '0400 000 003',
      homeBranchId: 'cobblebank',
      pointsBalance: 820,
      lifetimePoints: 1820,
      isSample: true,
    ),
  ];
}

/// Sample loyalty history, branch-tagged and labelled sample.
List<LoyaltyTransaction> sampleLoyaltyTransactions() {
  final now = DateTime.now();
  return <LoyaltyTransaction>[
    LoyaltyTransaction(
      id: 'sample-loyalty-earn-1',
      customerId: 'sample-member-1',
      memberId: 'KF-M-1001',
      type: 'earn',
      points: 86,
      balanceAfter: 260,
      branchId: 'cobblebank',
      reason: 'Completed pickup order (sample)',
      orderId: 'sample-past-order-1',
      createdAt: now.subtract(const Duration(days: 2)),
      createdBy: 'sample-admin',
      isSample: true,
    ),
    LoyaltyTransaction(
      id: 'sample-loyalty-redeem-1',
      customerId: 'sample-member-1',
      memberId: 'KF-M-1001',
      type: 'redeem',
      points: -200,
      balanceAfter: 174,
      branchId: 'delahey',
      reason: 'Redeemed 200 points for A\$10 off (sample)',
      orderId: 'sample-past-order-2',
      createdAt: now.subtract(const Duration(days: 5)),
      createdBy: 'sample-member-1',
      isSample: true,
    ),
    LoyaltyTransaction(
      id: 'sample-loyalty-earn-2',
      customerId: 'sample-member-3',
      memberId: 'KF-M-1003',
      type: 'earn',
      points: 145,
      balanceAfter: 820,
      branchId: 'cobblebank',
      reason: 'Completed pickup order (sample)',
      orderId: 'sample-past-order-3',
      createdAt: now.subtract(const Duration(days: 1)),
      createdBy: 'sample-admin',
      isSample: true,
    ),
  ];
}

/// Sample POS sales for today, labelled sample/offline, so daily POS
/// totals and cash reconciliation can be checked in sample mode.
List<PosSale> samplePosSales() {
  final now = DateTime.now();
  return <PosSale>[
    PosSale(
      id: 'sample-pos-1',
      receiptNo: 'KF-POS-SAMPLE-1',
      branchId: 'cobblebank',
      items: <PosSaleItem>[
        PosSaleItem(
          productId: 'sample-atta',
          name: 'Sample Atta 10kg',
          unit: '10kg',
          unitPrice: 24.99,
          qty: 1,
        ),
      ],
      subtotal: 24.99,
      discountAmount: 0,
      loyaltyDiscount: 0,
      total: 24.99,
      payments: <PosPayment>[
        PosPayment(method: 'cash', amount: 24.99, tendered: 50),
      ],
      createdAt: now.subtract(const Duration(hours: 2)),
      cashier: 'sample-admin',
      isSample: true,
      isOffline: true,
      stockDeducted: true,
    ),
    PosSale(
      id: 'sample-pos-2',
      receiptNo: 'KF-POS-SAMPLE-2',
      branchId: 'cobblebank',
      items: <PosSaleItem>[
        PosSaleItem(
          name: 'Sample weighed vegetables',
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
      total: 5.20,
      payments: <PosPayment>[
        PosPayment(
          method: 'zeller',
          amount: 5.20,
          reference: 'SAMPLE-ZELLER-1234',
          authCode: 'SAMPLE-AUTH-9876',
          terminalName: 'Zeller Terminal (sample)',
        ),
      ],
      createdAt: now.subtract(const Duration(hours: 1)),
      cashier: 'sample-admin',
      isSample: true,
      isOffline: true,
      stockDeducted: true,
    ),
  ];
}
