// Kisaan Foods Admin app (separate app, package com.kisaanfoods.admin).
// Run: flutter run -d chrome --web-port 7361

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account_avatar.dart';
import 'admin_nav_icon.dart';
import 'app_theme.dart';
import 'barcode_labels_page.dart';
import 'categories_page.dart';
import 'desktop_support.dart';
import 'firebase_options.dart';
import 'import_page.dart';
import 'models.dart';
import 'offer_countdown.dart';
import 'operations_page.dart';
import 'payments_page.dart';
import 'product_thumb.dart';
import 'pos_page.dart';
import 'sign_in_page.dart';
import 'staff_management_page.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Flutter Web debug can turn a normal layout/image error into a
  // LegacyJavaScriptObject / DiagnosticsNode scheduler exception while
  // building the default red error widget. A plain bounded fallback
  // keeps the app usable and lets the real error stay in the console.
  ErrorWidget.builder = (details) => const Material(
        color: Color(0xFFF3E8C8),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Text(
              'This section could not display. Please refresh.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: kGreen, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      );
  await initFirebaseIfConfigured();
  runApp(const KisaanAdminApp());
}

class KisaanAdminApp extends StatelessWidget {
  const KisaanAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kisaan Foods Admin',
      debugShowCheckedModeBanner: false,
      theme: kisaanTheme(),
      home: const AdminShell(),
    );
  }
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell>
    with WidgetsBindingObserver {
  final AdminStore store = AdminStore();
  int tab = 0;
  String orderFilter = 'active';
  String orderSearch = '';
  final TextEditingController orderSearchController = TextEditingController();
  String? selectedOrderId;
  bool mobileOrderDetail = false;
  final Map<String, Set<String>> pickedOrderItems = <String, Set<String>>{};

  /// Scan-to-pick quantities: orderId -> itemKey -> units picked.
  /// Persisted on this device; legacy checkbox picks count as the
  /// full line quantity until a scan/stepper changes them.
  final Map<String, Map<String, int>> pickedQtyByOrder =
      <String, Map<String, int>>{};
  final TextEditingController pickingScanController =
      TextEditingController();
  final FocusNode pickingScanFocus = FocusNode();
  String? pickingScanMessage;
  bool pickingScanOk = true;
  String? pickingScanOrderId;
  final TextEditingController pickupScanController =
      TextEditingController();
  final FocusNode pickupScanFocus = FocusNode();
  String? pickupScanMessage;
  bool pickupScanOk = true;
  String? pickupScanOrderId;
  String? _lastPickScanCode;
  DateTime? _lastPickScanAt;
  String branchFilter = 'all';
  String settingsBranchId = kDefaultBranchId;
  String productSearch = '';
  String stockSearch = '';
  String stockFilter = 'All';
  String stockLocationFilter = 'All locations';
  String stockSort = 'Aisle';
  String loyaltySearch = '';
  String loyaltyDetail = 'members';
  final ScrollController loyaltyScrollController = ScrollController();
  final GlobalKey loyaltyMembersKey = GlobalKey();
  final GlobalKey loyaltyHistoryKey = GlobalKey();
  String paymentsDetail = 'all';
  int paymentsRequest = 0;
  String productCategory = 'All';
  final Set<String> popularSelection = <String>{};
  String stockCategory = 'All';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getInt('kisaan_admin_tab') ?? 0;
      final picked = prefs.getStringList('kisaan_admin_picked_order_items') ??
          const <String>[];
      final pickedQty =
          prefs.getStringList('kisaan_admin_picked_qty_v2') ??
              const <String>[];
      if (!mounted) return;
      setState(() {
        if (saved >= 0 && saved <= 8) tab = saved;
        for (final entry in picked) {
          final split = entry.indexOf('|');
          if (split <= 0 || split == entry.length - 1) continue;
          pickedOrderItems
              .putIfAbsent(entry.substring(0, split), () => <String>{})
              .add(entry.substring(split + 1));
        }
        for (final entry in pickedQty) {
          final first = entry.indexOf('|');
          final last = entry.lastIndexOf('|');
          if (first <= 0 || last <= first) continue;
          final qty = int.tryParse(entry.substring(last + 1)) ?? 0;
          if (qty <= 0) continue;
          pickedQtyByOrder
              .putIfAbsent(
                  entry.substring(0, first), () => <String, int>{})
              [entry.substring(first + 1, last)] = qty;
        }
      });
    }, onError: (Object _) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Laptop sleep / tab back in focus: revive the live orders
    // listener immediately instead of waiting for a refresh.
    if (state == AppLifecycleState.resumed) {
      store.ensureOrdersLive();
    }
  }

  bool _soundUnlockAttempted = false;

  void _unlockSoundFromGesture() {
    if (_soundUnlockAttempted || store.newOrderSoundUnlocked) return;
    _soundUnlockAttempted = true;
    store.unlockNewOrderSound();
  }

  void _openUnseenNewOrder() {
    final order = store.latestUnseenNewOrder;
    if (order == null) return;
    setState(() {
      branchFilter = 'all';
      orderFilter = 'active';
      orderSearch = '';
      orderSearchController.clear();
      selectedOrderId = order.id;
      mobileOrderDetail = false;
    });
    store.markUnseenNewOrdersSeen();
    _selectTab(1);
  }

  Widget _newOrderAlertBanner() {
    final order = store.latestUnseenNewOrder;
    if (order == null) return const SizedBox.shrink();
    final count = store.unseenNewOrderCount;
    return Material(
      color: const Color(0xFFB3261E),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: <Widget>[
            const Icon(Icons.notifications_active,
                color: Colors.white, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                count > 1
                    ? '$count new orders received. Latest '
                        '${order.pickupCode} - ${order.branchName} - '
                        'A\$${order.total.toStringAsFixed(2)}'
                    : 'New order ${order.pickupCode} - '
                        '${order.branchName} - '
                        'A\$${order.total.toStringAsFixed(2)} - '
                        '${order.itemCount} items',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
            ),
            FilledButton(
              onPressed: _openUnseenNewOrder,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFFB3261E),
              ),
              child: const Text('View order'),
            ),
            IconButton(
              tooltip: 'Dismiss',
              onPressed: () => store.markUnseenNewOrdersSeen(),
              icon: const Icon(Icons.close, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ordersLiveBanner() {
    if (!kFirebaseConfigured) return const SizedBox.shrink();
    if (store.ordersError != null) {
      return Material(
        color: const Color(0xFFFFF3CD),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: <Widget>[
              const Icon(Icons.sync_problem, color: Color(0xFF7A4D00)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Live orders reconnecting automatically - '
                  'no refresh needed.',
                  style: const TextStyle(
                    color: Color(0xFF7A4D00),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: store.retryOrdersNow,
                child: const Text('Retry now'),
              ),
            ],
          ),
        ),
      );
    }
    if (store.newOrderSoundEnabled && store.newOrderSoundBlocked) {
      return Material(
        color: const Color(0xFFFFF3CD),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: <Widget>[
              const Icon(Icons.volume_off, color: Color(0xFF7A4D00)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Browser blocked the new-order sound. Tap Enable '
                  'sound once; the red banner still shows every order.',
                  style: TextStyle(
                    color: Color(0xFF7A4D00),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => store.unlockNewOrderSound(test: true),
                child: const Text('Enable sound'),
              ),
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  void _selectTab(int index, {bool fromDashboard = false}) {
    if (index == 1) {
      store.ensureOrdersLive();
      if (!fromDashboard) store.markUnseenNewOrdersSeen();
    }
    setState(() {
      tab = index;
      if (!fromDashboard && index == 6) loyaltyDetail = 'members';
      if (!fromDashboard && index == 7) {
        paymentsDetail = 'all';
        paymentsRequest++;
      }
    });
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setInt('kisaan_admin_tab', index))
        .catchError((Object _) => false);
  }

  void _openDashboardDetail(int index, [VoidCallback? update]) {
    if (update != null) setState(update);
    _selectTab(index, fromDashboard: true);
  }

  List<LoyaltyAccount> get _branchLoyaltyAccounts => store.loyaltyAccounts
      .where(
        (account) =>
            branchFilter == 'all' || account.homeBranchId == branchFilter,
      )
      .toList();

  int get _branchLoyaltyPointsOutstanding => _branchLoyaltyAccounts.fold(
        0,
        (sum, account) => sum + account.pointsBalance,
      );

  void _scrollToLoyaltyDetail() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = loyaltyDetail == 'earn' || loyaltyDetail == 'redeem'
          ? loyaltyHistoryKey
          : loyaltyMembersKey;
      final targetContext = key.currentContext;
      if (targetContext == null) return;
      Scrollable.ensureVisible(
        targetContext,
        alignment: 0.04,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _openLoyaltyDetail(String detail) {
    setState(() => loyaltyDetail = detail);
    _scrollToLoyaltyDetail();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    orderSearchController.dispose();
    loyaltyScrollController.dispose();
    store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (store.authRestoring && !store.hasAccess) {
          return const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  KisaanLogo(),
                  SizedBox(height: 16),
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Restoring your session...'),
                ],
              ),
            ),
          );
        }
        if (!store.hasAccess) return AdminSignInPage(store: store);
        if (store.operatorLocked) return _operatorLockPage();
        final pages = <Widget>[
          _dashboardPage(),
          _ordersPage(),
          PosPage(store: store),
          _productsPage(),
          _stockPage(),
          _offersPage(),
          _loyaltyPage(),
          AdminPaymentsPage(
            key: ValueKey<String>('payments-$paymentsRequest'),
            store: store,
            initialBranchFilter: branchFilter,
            initialDetail: paymentsDetail,
          ),
          _settingsPage(),
        ];
        final screenWidth = MediaQuery.sizeOf(context).width;
        final compactHeader = screenWidth < 760;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _unlockSoundFromGesture(),
          child: Scaffold(
          appBar: AppBar(
            toolbarHeight: 64,
            titleSpacing: compactHeader ? 8 : 16,
            title: Row(
              children: <Widget>[
                const KisaanLogo(compact: true, onDark: true),
                if (screenWidth >= 560) ...<Widget>[
                  const SizedBox(width: 10),
                  const Text(
                    'Admin',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                ],
                const SizedBox(width: 10),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _headerBranchSelector(compact: compactHeader),
                  ),
                ),
              ],
            ),
            actions: <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _selectTab(8),
                  child: Tooltip(
                    message:
                        '${store.accountName} - ${store.effectiveRoleLabel}',
                    child: AccountAvatar(
                      photoUrl: store.user?.photoURL,
                      initial: store.accountName.isEmpty
                          ? 'K'
                          : store.accountName[0],
                      radius: 17,
                      backgroundColor: kGold,
                      foregroundColor: kGreen,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: store.newOrderSoundEnabled
                    ? (store.newOrderSoundUnlocked
                        ? 'New order sound on - tap to test, long press to turn off'
                        : 'Enable new order sound')
                    : 'New order sound off - tap to turn on',
                onPressed: () async {
                  if (!store.newOrderSoundEnabled) {
                    await store.setNewOrderSoundEnabled(true);
                  } else {
                    await store.unlockNewOrderSound(test: true);
                  }
                },
                onLongPress: () =>
                    store.setNewOrderSoundEnabled(false),
                icon: Icon(
                  store.newOrderSoundEnabled &&
                          store.newOrderSoundUnlocked
                      ? Icons.volume_up
                      : Icons.volume_off,
                ),
              ),
              IconButton(
                tooltip: 'Lock / switch staff PIN',
                onPressed: () {
                  if (store.authenticatedIsManager &&
                      store.activeOperator == null) {
                    final error = store.lockOperator();
                    if (error != null) _adminSnack(error);
                  } else {
                    // Standalone PIN session: sign out to the front
                    // PIN page so the next staff member can select
                    // their own name and enter their PIN.
                    store.signOut();
                  }
                },
                icon: const Icon(Icons.lock_outline),
              ),
              IconButton(
                tooltip: 'Clear trusted terminal and sign out Manager',
                onPressed: store.signOut,
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          body: Column(
            children: <Widget>[
              if (!kFirebaseConfigured)
                const SampleBanner(
                  text:
                      'Sample mode: sample data only. Real sign-in switches on with Firebase.',
                ),
              if (kFirebaseConfigured && store.catalogLoading)
                const SampleBanner(text: 'Loading products from Firestore...'),
              if (kFirebaseConfigured && store.catalogIsEmptyInFirestore)
                const SampleBanner(
                  text:
                      'Firestore products empty. Go to Products and import catalog.',
                ),
              if (store.lastError != null)
                SampleBanner(text: store.lastError!),
              _newOrderAlertBanner(),
              _ordersLiveBanner(),
              Expanded(child: pages[tab]),
            ],
          ),
          bottomNavigationBar: _adminBottomNav(),
          ),
        );
      },
    );
  }



  Widget _operatorLockPage() {
    final members = store.staffMembers
        .where((member) => member.active && member.pinSet)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const Center(child: KisaanLogo()),
                    const SizedBox(height: 14),
                    const Text(
                      'Staff PIN unlock',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: kGreen,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Trusted terminal authorized by '
                      '${store.trustedManagerLabel}. Select your name '
                      'and enter your PIN - no email needed.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 16),
                    if (members.isEmpty)
                      const Text(
                        'No active staff PIN is set. Sign out and sign in '
                        'with Manager email/password, then set PINs in '
                        'Settings > Staff accounts.',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      )
                    else
                      for (final member in members)
                        Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFFF3E8C8),
                              child: Text(
                                (member.name.isNotEmpty
                                        ? member.name
                                        : member.email)[0]
                                    .toUpperCase(),
                                style: const TextStyle(
                                    color: kGreen,
                                    fontWeight: FontWeight.w900),
                              ),
                            ),
                            title: Text(member.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w900)),
                            subtitle: Text(
                                '${member.roleLabel} - ${member.branchLabel}'),
                            trailing: const Icon(Icons.lock_outline),
                            onTap: () async {
                              // Auto-unlock on the last PIN digit;
                              // wrong PIN clears with an error in
                              // the dialog, no Continue tap.
                              final pin = await showPinKeypadDialog(
                                context,
                                title: 'Enter PIN',
                                subtitle:
                                    'Enter ${member.name} PIN. It unlocks '
                                    'automatically - no Continue needed.',
                                expectedLength: member.pinLength,
                                onVerify: (entered) =>
                                    store.unlockOperator(member, entered),
                              );
                              if (pin == null || !mounted) return;
                              if (member.branchIds.length == 1) {
                                setState(() =>
                                    branchFilter = member.branchIds.first);
                              }
                              _adminSnack(
                                  'Welcome ${member.name} - ${member.roleLabel}');
                            },
                          ),
                        ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: store.clearTrustedTerminal,
                      icon: const Icon(Icons.lock_reset_outlined),
                      label: const Text(
                          'Clear trusted terminal and sign out Manager'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _adminBottomNav() {
    final mobileNav = MediaQuery.sizeOf(context).width < 700;
    final stockBadge =
        store.lowStockCountFor('all') + store.outOfStockCountFor('all');
    final items = <({String label, String emoji, List<Color> colors, int badge})>[
      (label: 'Dashboard', emoji: '📊', colors: const <Color>[Color(0xFF7DD3FC), Color(0xFF2563EB)], badge: 0),
      (label: 'Orders', emoji: '🧾', colors: const <Color>[Color(0xFFFDBA74), Color(0xFFEA580C)], badge: store.newOrders > store.unseenNewOrderCount ? store.newOrders : store.unseenNewOrderCount),
      (label: 'POS', emoji: '🛍️', colors: const <Color>[Color(0xFF6EE7B7), Color(0xFF059669)], badge: 0),
      (label: 'Products', emoji: '📦', colors: const <Color>[Color(0xFFFDE68A), Color(0xFFD97706)], badge: 0),
      (label: 'Stock', emoji: '🏭', colors: const <Color>[Color(0xFFA5B4FC), Color(0xFF4F46E5)], badge: stockBadge),
      (label: 'Offers', emoji: '🏷️', colors: const <Color>[Color(0xFFF9A8D4), Color(0xFFDB2777)], badge: 0),
      (label: 'Loyalty', emoji: '🎁', colors: const <Color>[Color(0xFFFDE68A), Color(0xFFCA8A04)], badge: 0),
      (label: 'Payments', emoji: '💳', colors: const <Color>[Color(0xFF67E8F9), Color(0xFF0891B2)], badge: 0),
      (label: 'Settings', emoji: '⚙️', colors: const <Color>[Color(0xFFC4B5FD), Color(0xFF7C3AED)], badge: 0),
    ];
    return SafeArea(
      top: false,
      child: SizedBox(
        height: mobileNav ? 82 : 88,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned(
              left: mobileNav ? 4 : 8,
              right: mobileNav ? 4 : 8,
              bottom: mobileNav ? 4 : 6,
              top: mobileNav ? 20 : 24,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFE3D5B8)),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(color: Color(0x22000000), blurRadius: 14, offset: Offset(0, -3)),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: InkWell(
                        onTap: () => _selectTab(i),
                        borderRadius: BorderRadius.circular(20),
                        child: SizedBox(
                          height: mobileNav ? 82 : 88,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: <Widget>[
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 260),
                                curve: Curves.easeOutCubic,
                                width: tab == i
                                    ? (mobileNav ? 46 : 52)
                                    : (mobileNav ? 36 : 38),
                                height: tab == i
                                    ? (mobileNav ? 46 : 52)
                                    : (mobileNav ? 32 : 34),
                                transform: Matrix4.translationValues(
                                    0,
                                    tab == i
                                        ? (mobileNav ? -8 : -10)
                                        : 0,
                                    0),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: tab == i ? kGreen : Colors.transparent,
                                  border: tab == i
                                      ? Border.all(color: Colors.white, width: 4)
                                      : null,
                                  boxShadow: tab == i
                                      ? const <BoxShadow>[
                                          BoxShadow(color: Color(0x55173D2A), blurRadius: 12, offset: Offset(0, 5)),
                                        ]
                                      : null,
                                ),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  alignment: Alignment.center,
                                  children: <Widget>[
                                    if (tab == i)
                                      Text(items[i].emoji,
                                          style: TextStyle(
                                              fontSize:
                                                  mobileNav ? 22 : 25,
                                              height: 1))
                                    else
                                      AdminColorIcon(
                                          emoji: items[i].emoji,
                                          colors: items[i].colors,
                                          compact: mobileNav),
                                    if (items[i].badge > 0)
                                      Positioned(
                                        right: tab == i ? -8 : -10,
                                        top: tab == i ? -8 : -7,
                                        child: Container(
                                          constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                                          padding: const EdgeInsets.symmetric(horizontal: 4),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFB3261E),
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(color: Colors.white, width: 1.5),
                                          ),
                                          child: Text(
                                            '${items[i].badge}',
                                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, height: 1),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: mobileNav ? 1 : 2),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: AnimatedDefaultTextStyle(
                                    duration:
                                        const Duration(milliseconds: 220),
                                    style: TextStyle(
                                      color: tab == i ? kGreen : kMuted,
                                      fontSize: mobileNav ? 9 : 10,
                                      height: 1,
                                      fontWeight: tab == i
                                          ? FontWeight.w900
                                          : FontWeight.w700,
                                    ),
                                    child: Text(items[i].label,
                                        maxLines: 1,
                                        softWrap: false),
                                  ),
                                ),
                              ),
                              SizedBox(height: mobileNav ? 7 : 9),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(
    String label,
    String value,
    IconData icon, {
    VoidCallback? onTap,
    bool selected = false,
  }) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(
        children: <Widget>[
          CircleAvatar(
            radius: 19,
            backgroundColor: const Color(0xFFF3E8C8),
            child: Icon(icon, color: kGold, size: 21),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    height: 1.05,
                    fontWeight: FontWeight.w900,
                    color: kGreen,
                  ),
                ),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: kMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (onTap != null)
            const Icon(Icons.chevron_right, color: kGold, size: 22),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: selected ? const Color(0xFFEAF3EC) : null,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: kGreen, width: 1.6),
            )
          : null,
      child: onTap == null
          ? content
          : Semantics(
              button: true,
              label: '$label $value. Open details',
              child: InkWell(onTap: onTap, child: content),
            ),
    );
  }

  Widget _headerBranchSelector({required bool compact}) {
    const options = <(String, String)>[
      ('all', 'All branches'),
      ('cobblebank', 'Cobblebank'),
      ('delahey', 'Delahey'),
    ];
    final selectedLabel = options
        .firstWhere((option) => option.$1 == branchFilter)
        .$2;
    if (compact) {
      return PopupMenuButton<String>(
        tooltip: 'Select branch',
        initialValue: branchFilter,
        onSelected: (value) => setState(() => branchFilter = value),
        itemBuilder: (context) => <PopupMenuEntry<String>>[
          for (final option in options)
            PopupMenuItem<String>(
              value: option.$1,
              child: Row(
                children: <Widget>[
                  Icon(
                    branchFilter == option.$1
                        ? Icons.check_circle
                        : Icons.storefront_outlined,
                    size: 18,
                    color: kGreen,
                  ),
                  const SizedBox(width: 8),
                  Text(option.$2),
                ],
              ),
            ),
        ],
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: kGold.withValues(alpha: 0.65)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.storefront_outlined, size: 17, color: kGold),
              const SizedBox(width: 5),
              Text(
                branchFilter == 'all' ? 'All' : selectedLabel,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18, color: Colors.white),
            ],
          ),
        ),
      );
    }
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: kGold.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final option in options)
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => setState(() => branchFilter = option.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    color: branchFilter == option.$1
                        ? kGold
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    option.$2,
                    style: TextStyle(
                      color:
                          branchFilter == option.$1 ? kGreen : Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dashboardPage() {
    final lowStock = store.lowStockFor(branchFilter);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 1100
                ? 4
                : constraints.maxWidth >= 700
                    ? 3
                    : 2;
            return GridView.count(
              crossAxisCount: columns,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              mainAxisExtent: 68,
              children: <Widget>[
                _statCard(
                  'Sales today',
                  money(store.todaySalesFor(branchFilter)),
                  Icons.payments,
                  onTap: () => _openDashboardDetail(7, () {
                    paymentsDetail = 'salesToday';
                    paymentsRequest++;
                  }),
                ),
                _statCard(
                  'New orders',
                  '${store.newOrdersFor(branchFilter)}',
                  Icons.fiber_new,
                  onTap: () => _openDashboardDetail(
                    1,
                    () => orderFilter = 'new',
                  ),
                ),
                _statCard(
                  'Products',
                  '${store.productCountFor(branchFilter)}',
                  Icons.inventory_2,
                  onTap: () => _openDashboardDetail(3, () {
                    productSearch = '';
                    productCategory = 'All';
                    popularSelection.clear();
                  }),
                ),
                _statCard(
                  'Low stock rows (5 or less)',
                  '${lowStock.length}',
                  Icons.warning_amber,
                  onTap: () => _openDashboardDetail(4, () {
                    stockFilter = 'LowOrOut';
                    stockSearch = '';
                    stockCategory = 'All';
                    stockLocationFilter = 'All locations';
                    stockSort = 'Low stock';
                  }),
                ),
                _statCard(
                  'Loyalty members',
                  '${_branchLoyaltyAccounts.length}',
                  Icons.card_membership,
                  onTap: () {
                    _openDashboardDetail(6, () {
                      loyaltyDetail = 'members';
                      loyaltySearch = '';
                    });
                    _scrollToLoyaltyDetail();
                  },
                ),
                _statCard(
                  'POS sales today',
                  money(
                    store.posSales
                        .where(
                          (sale) =>
                              sale.isCompleted &&
                              (branchFilter == 'all' ||
                                  sale.branchId == branchFilter) &&
                              sale.createdAt.year == DateTime.now().year &&
                              sale.createdAt.month == DateTime.now().month &&
                              sale.createdAt.day == DateTime.now().day,
                        )
                        .fold(0.0, (sum, sale) => sum + sale.total),
                  ),
                  Icons.point_of_sale,
                  onTap: () => _openDashboardDetail(7, () {
                    paymentsDetail = 'posToday';
                    paymentsRequest++;
                  }),
                ),
                _statCard(
                  'Points outstanding',
                  '${_branchLoyaltyPointsOutstanding}',
                  Icons.stars,
                  onTap: () {
                    _openDashboardDetail(6, () {
                      loyaltyDetail = 'points';
                      loyaltySearch = '';
                    });
                    _scrollToLoyaltyDetail();
                  },
                ),
              ],
            );
          },
        ),
        const SectionTitle(title: 'Low stock by branch'),
        if (lowStock.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.check_circle, color: kGreen),
              title: Text('Stock looks healthy'),
            ),
          )
        else
          for (final row in lowStock)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Card(
                child: ListTile(
                  dense: true,
                  onTap: () => _openDashboardDetail(4, () {
                    branchFilter = row.branchId;
                    stockFilter = 'LowOrOut';
                    stockSearch = '';
                    stockCategory = 'All';
                    stockLocationFilter = 'All locations';
                    stockSort = 'Low stock';
                  }),
                  visualDensity: VisualDensity.compact,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  leading: ProductThumb(product: row.product, size: 38),
                  title: Text(row.product.name),
                  subtitle: Text(
                    '${branchById(row.branchId).name} - '
                    '${row.product.category} - ${row.product.unit}',
                  ),
                  trailing: Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Stock ${row.product.stockAt(row.branchId)}'),
                  ),
                ),
              ),
            ),
        const SectionTitle(title: 'Sample data'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: store.addSampleData,
                  icon: const Icon(Icons.add),
                  label: const Text('Add sample data'),
                ),
                OutlinedButton.icon(
                  onPressed: store.removeSampleData,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove sample data'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _categoryChipsRow(
      String selected, ValueChanged<String> onChanged) {
    final names = <String>['All', ...store.allCategoryNames];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final name in names)
          CategoryImageChip(
            category: name,
            emoji: store.categoryEmojiFor(name),
            label: (store.categoryByName(name)?.isActive == false)
                ? '$name (off)'
                : name,
            selected: selected == name,
            onSelected: (_) => onChanged(name),
          ),
      ],
    );
  }

  void _openCategories() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoriesPage(store: store),
      ),
    );
  }

  String _nextStatus(String status) {
    switch (status) {
      case 'new':
        return 'packing';
      case 'packing':
        return 'ready';
      case 'ready':
        return 'completed';
      default:
        return status;
    }
  }

  String _nextLabel(String status) {
    switch (status) {
      case 'new':
        return 'Start packing';
      case 'packing':
        return 'Mark ready';
      case 'ready':
        return 'Complete pickup';
      default:
        return 'Done';
    }
  }

  Product? _productById(String id) {
    for (final product in store.products) {
      if (product.id == id) return product;
    }
    return null;
  }

  List<OrderItem> _pickingItems(ShopOrder order) {
    final items = List<OrderItem>.from(order.items);
    items.sort((a, b) {
      final left = _productById(a.productId);
      final right = _productById(b.productId);
      if (left != null && right != null) {
        return compareProductStoreLocation(left, right, order.branchId);
      }
      if (left?.hasLocationAt(order.branchId) ?? false) return -1;
      if (right?.hasLocationAt(order.branchId) ?? false) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return items;
  }

  String _orderItemLocation(ShopOrder order, OrderItem item) {
    final product = _productById(item.productId);
    final label = product?.locationLabelAt(order.branchId) ?? '';
    return label.isEmpty
        ? '📍 No aisle/rack set for ${order.branchName}'
        : '📍 $label';
  }

  String _orderStatusLabel(String status) {
    switch (status) {
      case 'new':
        return 'New';
      case 'packing':
        return 'Packing';
      case 'ready':
        return 'Ready';
      case 'completed':
        return 'Completed';
      case 'cancelled':
        return 'Cancelled';
      default:
        return status;
    }
  }

  Color _orderStatusBackground(String status) {
    switch (status) {
      case 'new':
        return const Color(0xFFDBEAFE);
      case 'packing':
        return const Color(0xFFFFE4C7);
      case 'ready':
        return kGreen;
      case 'completed':
        return const Color(0xFFDDF3E4);
      case 'cancelled':
        return const Color(0xFFFCE4E4);
      default:
        return const Color(0xFFF3E8C8);
    }
  }

  Color _orderStatusForeground(String status) {
    switch (status) {
      case 'new':
        return const Color(0xFF1D4ED8);
      case 'packing':
        return const Color(0xFF9A3412);
      case 'ready':
        return Colors.white;
      case 'completed':
        return const Color(0xFF166534);
      case 'cancelled':
        return const Color(0xFF991B1B);
      default:
        return kGreen;
    }
  }

  IconData _orderFilterIcon(String filter) {
    switch (filter) {
      case 'active':
        return Icons.bolt;
      case 'new':
        return Icons.fiber_new;
      case 'packing':
        return Icons.inventory_2;
      case 'ready':
        return Icons.shopping_bag;
      case 'completed':
        return Icons.task_alt;
      case 'cancelled':
        return Icons.cancel;
      default:
        return Icons.receipt_long;
    }
  }

  Color _orderFilterColor(String filter) {
    switch (filter) {
      case 'active':
        return const Color(0xFFB45309);
      case 'new':
        return const Color(0xFF2563EB);
      case 'packing':
        return const Color(0xFFEA580C);
      case 'ready':
        return const Color(0xFF15803D);
      case 'completed':
        return const Color(0xFF0F766E);
      case 'cancelled':
        return const Color(0xFFDC2626);
      default:
        return kGreen;
    }
  }

  Widget _orderStatusPill(String status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: _orderStatusBackground(status),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _orderStatusLabel(status),
        style: TextStyle(
          color: _orderStatusForeground(status),
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }

  String _pickedItemKey(OrderItem item, int index) =>
      '$index|${item.productId}|${item.name}|${item.unit}';

  int _pickedQtyFor(ShopOrder order, OrderItem item, int index) {
    final key = _pickedItemKey(item, index);
    final stored = pickedQtyByOrder[order.id]?[key];
    if (stored != null) return stored.clamp(0, item.qty);
    final legacy = pickedOrderItems[order.id] ?? const <String>{};
    return legacy.contains(key) ? item.qty : 0;
  }

  int _pickedUnits(ShopOrder order) {
    final items = _pickingItems(order);
    var count = 0;
    for (var i = 0; i < items.length; i++) {
      count += _pickedQtyFor(order, items[i], i);
    }
    return count;
  }

  int _totalUnits(ShopOrder order) =>
      order.items.fold(0, (sum, item) => sum + item.qty);

  bool _allPicked(ShopOrder order) =>
      _totalUnits(order) == 0 ||
      _pickedUnits(order) >= _totalUnits(order);

  void _persistPickedQty() {
    SharedPreferences.getInstance().then((prefs) {
      final entries = <String>[
        for (final entry in pickedQtyByOrder.entries)
          for (final item in entry.value.entries)
            if (item.value > 0)
              '${entry.key}|${item.key}|${item.value}',
      ];
      return prefs.setStringList(
          'kisaan_admin_picked_qty_v2', entries);
    }).catchError((Object _) => false);
  }

  void _setPickedQty(
      ShopOrder order, OrderItem item, int index, int qty) {
    final key = _pickedItemKey(item, index);
    setState(() {
      final map =
          pickedQtyByOrder.putIfAbsent(order.id, () => <String, int>{});
      map[key] = qty.clamp(0, item.qty);
      // Quantity state supersedes the legacy checkbox for this line.
      pickedOrderItems[order.id]?.remove(key);
    });
    _persistPickedQty();
  }

  void _showPickScanMessage(
      ShopOrder order, String message, bool ok) {
    setState(() {
      pickingScanOrderId = order.id;
      pickingScanMessage = message;
      pickingScanOk = ok;
    });
    if (!ok) HapticFeedback.heavyImpact();
  }

  /// One scan = one unit. Matches manufacturer barcode, Kisaan KF
  /// label code and carton code. Wrong/unknown/over-scanned items
  /// warn and never change the picked quantity.
  String _handlePickScan(ShopOrder order, String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return 'Scan or type a barcode first.';
    var product = store.productByBarcode(code) ??
        store.productByCartonBarcode(code);
    if (product == null) {
      // Match the barcode captured on the order item itself, so
      // picking still works if the product was edited/removed or
      // its KF barcode was generated but not yet backfilled.
      for (final item in order.items) {
        if (barcodeCodesMatch(item.effectiveInternalBarcode, code) ||
            barcodeCodesMatch(item.manufacturerBarcode, code)) {
          product = store.productById(item.productId);
          if (product == null) {
            final items = _pickingItems(order);
            for (var i = 0; i < items.length; i++) {
              if (items[i].productId != item.productId) continue;
              final picked = _pickedQtyFor(order, items[i], i);
              if (picked < items[i].qty) {
                _setPickedQty(order, items[i], i, picked + 1);
                final message =
                    'Picked ${picked + 1} of ${items[i].qty} x '
                    '${items[i].name}'
                    '${_allPicked(order) ? ' - all items picked.' : ''}';
                _showPickScanMessage(order, message, true);
                HapticFeedback.selectionClick();
                return message;
              }
            }
            final message =
                'Already fully picked: ${item.name}. '
                'Extra scan ignored.';
            _showPickScanMessage(order, message, false);
            return message;
          }
          break;
        }
      }
    }
    if (product == null) {
      final message =
          'Wrong item: barcode $code is not recognised. '
          'Nothing was picked.';
      _showPickScanMessage(order, message, false);
      return message;
    }
    final items = _pickingItems(order);
    var matched = false;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.productId != product.id) continue;
      matched = true;
      final picked = _pickedQtyFor(order, item, i);
      if (picked < item.qty) {
        _setPickedQty(order, item, i, picked + 1);
        final message =
            'Picked ${picked + 1} of ${item.qty} x ${item.name}'
            '${_allPicked(order) ? ' - all items picked.' : ''}';
        _showPickScanMessage(order, message, true);
        HapticFeedback.selectionClick();
        return message;
      }
    }
    final message = matched
        ? 'Already fully picked: ${product.name}. '
            'Extra scan ignored.'
        : 'Wrong item: ${product.name} is not on order '
            '${order.pickupCode}. Nothing was picked.';
    _showPickScanMessage(order, message, false);
    return message;
  }

  Future<void> _openPickingCamera(ShopOrder order) async {
    if (!cameraScannerSupported) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _PickingCameraSheet(
        orderCode: order.pickupCode,
        onCode: (code) => _handlePickScan(order, code),
      ),
    );
    if (mounted) pickingScanFocus.requestFocus();
  }

  void _showPickupScanMessage(
      String? orderId, String message, bool ok) {
    setState(() {
      pickupScanOrderId = orderId;
      pickupScanMessage = message;
      pickupScanOk = ok;
    });
    if (!ok) HapticFeedback.heavyImpact();
  }

  /// Verify a customer pickup QR (camera, USB scanner or typed
  /// pickup code). Payload: KISAAN-ORDER:<orderId>:<token>.
  /// A correct scan selects that order, records verification on
  /// the order, and shows the customer details staff must check
  /// before completing pickup. Wrong order/token warns and
  /// verifies nothing.
  String _handlePickupScan(String rawCode, {ShopOrder? expected}) {
    final code = rawCode.trim();
    if (code.isEmpty) {
      const message = 'Scan the customer QR or type the pickup code first.';
      _showPickupScanMessage(expected?.id, message, false);
      return message;
    }
    ShopOrder? matched;
    var tokenOk = false;
    if (code.toUpperCase().startsWith('KISAAN-ORDER:')) {
      final parts = code.split(':');
      final scannedId = parts.length > 1 ? parts[1].trim() : '';
      final secret =
          parts.length > 2 ? parts.sublist(2).join(':').trim() : '';
      for (final order in store.orders) {
        if (order.id == scannedId) matched = order;
      }
      if (matched == null) {
        const message =
            'Wrong QR: that order was not found. Nothing verified.';
        _showPickupScanMessage(expected?.id, message, false);
        return message;
      }
      final token = (matched.pickupToken ?? '').trim();
      tokenOk = secret == (token.isEmpty ? matched.pickupCode : token);
      if (!tokenOk) {
        final message =
            'Wrong QR: token does not match order '
            '${matched.pickupCode}. Nothing verified.';
        _showPickupScanMessage(expected?.id, message, false);
        return message;
      }
    } else {
      // Manual entry: staff type the pickup code the customer
      // shows (or a USB scanner sends the bare code).
      final upper = code.toUpperCase();
      final candidates = store.orders
          .where((order) =>
              order.pickupCode.toUpperCase() == upper ||
              order.id == code)
          .toList();
      if (candidates.isEmpty) {
        final message =
            'Wrong code: $code does not match any order. '
            'Nothing verified.';
        _showPickupScanMessage(expected?.id, message, false);
        return message;
      }
      matched = candidates.first;
      for (final candidate in candidates) {
        if (expected != null && candidate.id == expected.id) {
          matched = candidate;
        }
      }
      tokenOk = true;
    }
    final order = matched!;
    setState(() {
      selectedOrderId = order.id;
      branchFilter = 'all';
      orderFilter = order.status == 'completed'
          ? 'completed'
          : order.status == 'cancelled'
              ? 'cancelled'
              : 'active';
      orderSearch = '';
      orderSearchController.clear();
      mobileOrderDetail = true;
    });
    if (order.status == 'completed' || order.status == 'cancelled') {
      final message =
          'Order ${order.pickupCode} for ${order.customerName} is '
          'already ${_orderStatusLabel(order.status).toLowerCase()}. '
          'Do not hand over again.';
      _showPickupScanMessage(order.id, message, false);
      return message;
    }
    store.savePickupVerification(order);
    HapticFeedback.selectionClick();
    final switched = expected != null && expected.id != order.id
        ? ' Switched from ${expected.pickupCode} to this order.'
        : '';
    final nextStep = order.status == 'ready'
        ? 'Now tap Complete pickup.'
        : 'Status is ${_orderStatusLabel(order.status)} - '
            'complete pickup when it is Ready.';
    final message =
        'Verified ${order.pickupCode} - ${order.customerName} - '
        '${order.customerPhone.isEmpty ? 'no phone' : order.customerPhone} - '
        '${order.branchName} - ${money(order.total)} - '
        '${order.itemCount} items. $nextStep$switched';
    _showPickupScanMessage(order.id, message, true);
    return message;
  }

  Future<void> _openPickupCamera({ShopOrder? expected}) async {
    if (!cameraScannerSupported) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _PickingCameraSheet(
        orderCode: expected?.pickupCode ?? 'customer order',
        title: 'Scan customer pickup QR',
        subtitle:
            'Point the camera at the QR on the customer order page. '
            'The matching order opens and is verified.',
        onCode: (code) => _handlePickupScan(code, expected: expected),
      ),
    );
    if (mounted) pickupScanFocus.requestFocus();
  }

  /// Counter entry point: scan/type any customer QR from the
  /// Orders list; the matching order opens verified.
  Future<void> _openGlobalPickupScan() async {
    final controller = TextEditingController();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Scan customer pickup QR'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Scan the QR on the customer order page with the '
              'camera or USB scanner, or type the pickup code. '
              'The matching order opens and is verified before '
              'you complete pickup.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'QR / pickup code (USB scanner)',
                hintText: 'KF-9525',
                prefixIcon: Icon(Icons.qr_code_scanner, color: kGreen),
              ),
              onSubmitted: (value) =>
                  Navigator.of(dialogContext).pop(value),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          if (cameraScannerSupported)
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(dialogContext).pop('__camera__'),
              icon: const Icon(Icons.camera_alt_outlined, size: 18),
              label: const Text('Camera'),
            ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Verify'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == '__camera__') {
      await _openPickupCamera();
      return;
    }
    if (action.trim().isNotEmpty) _handlePickupScan(action);
  }

  /// Complete-pickup gate: the customer QR must be scanned and
  /// verified first, or a manager records an override reason
  /// (e.g. customer phone battery flat, ID checked instead).
  Future<bool> _ensurePickupVerified(ShopOrder order) async {
    if (order.pickupVerified) return true;
    final reasonController = TextEditingController();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.qr_code_scanner,
            color: kGreen, size: 40),
        title: const Text('Scan customer QR first'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Before completing ${order.pickupCode}, scan the QR '
              'on the customer order page to verify the order and '
              'customer (${order.customerName}, '
              '${order.customerPhone.isEmpty ? 'no phone' : order.customerPhone}).',
            ),
            if (store.isManager) ...<Widget>[
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Manager override reason',
                  hintText: 'e.g. Phone flat, photo ID checked',
                ),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'If the customer cannot show the QR, ask a '
                  'manager to override with a reason.',
                  style: TextStyle(color: kMuted, fontSize: 12.5),
                ),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          if (store.isManager)
            OutlinedButton(
              onPressed: () {
                final reason = reasonController.text.trim();
                if (reason.isEmpty) return;
                Navigator.of(dialogContext).pop('override:$reason');
              },
              child: const Text('Manager override'),
            ),
          FilledButton.icon(
            onPressed: () =>
                Navigator.of(dialogContext).pop('__scan__'),
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: const Text('Scan QR'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return false;
    if (action == '__scan__') {
      if (cameraScannerSupported) {
        await _openPickupCamera(expected: order);
      } else {
        pickupScanFocus.requestFocus();
        _showPickupScanMessage(
          order.id,
          'Scan the customer QR with the USB scanner in the '
          'pickup verification box, then tap Complete pickup.',
          false,
        );
      }
      return false;
    }
    if (action.startsWith('override:')) {
      await store.savePickupVerification(
        order,
        overrideReason: action.substring('override:'.length),
      );
      return true;
    }
    return false;
  }

  /// Ready/Complete gate: every unit scan-picked, or a manager
  /// override with a reason saved on the order.
  Future<void> _advanceOrder(ShopOrder order) async {
    final next = _nextStatus(order.status);
    if (next == 'completed' &&
        !await _ensurePickupVerified(order)) {
      return;
    }
    if (!mounted) return;
    final gated = next == 'ready' || next == 'completed';
    if (!gated || _allPicked(order)) {
      await store.setOrderStatus(order, next);
      return;
    }
    final picked = _pickedUnits(order);
    final total = _totalUnits(order);
    if (!store.isManager) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.warning_amber,
              color: Color(0xFFB45309), size: 40),
          title: const Text('Not fully picked'),
          content: Text(
            'Only $picked of $total units are picked for '
            '${order.pickupCode}. Scan the remaining items, or ask '
            'a manager to override with a reason.',
          ),
          actions: <Widget>[
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Keep picking'),
            ),
          ],
        ),
      );
      return;
    }
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Manager override'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Only $picked of $total units are picked for '
              '${order.pickupCode}. Enter the reason to mark it '
              '${_nextLabel(order.status).toLowerCase()} anyway. '
              'The reason is saved on the order.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              autofocus: true,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Override reason (required)',
                hintText: 'e.g. Item out of stock, customer agreed',
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Keep picking'),
          ),
          FilledButton(
            onPressed: () {
              final value = reasonController.text.trim();
              if (value.isEmpty) return;
              Navigator.of(dialogContext).pop(value);
            },
            child: const Text('Override and continue'),
          ),
        ],
      ),
    );
    if (reason == null || reason.trim().isEmpty || !mounted) return;
    await store.savePickingOverride(
      order,
      reason: reason,
      pickedUnits: picked,
      totalUnits: total,
    );
    await store.setOrderStatus(order, next);
  }

  bool _orderMatchesSearch(ShopOrder order) {
    final query = orderSearch.trim().toLowerCase();
    if (query.isEmpty) return true;
    final digits = query.replaceAll(RegExp(r'[^0-9]'), '');
    final phoneDigits = order.customerPhone.replaceAll(RegExp(r'[^0-9]'), '');
    return order.pickupCode.toLowerCase().contains(query) ||
        order.id.toLowerCase().contains(query) ||
        order.customerName.toLowerCase().contains(query) ||
        order.customerPhone.toLowerCase().contains(query) ||
        (digits.length >= 3 && phoneDigits.contains(digits)) ||
        order.branchName.toLowerCase().contains(query) ||
        order.status.toLowerCase().contains(query) ||
        order.paymentMethod.toLowerCase().contains(query) ||
        order.items.any(
          (item) => item.name.toLowerCase().contains(query),
        );
  }

  Future<void> _confirmOrderAction(
    ShopOrder order,
    String status,
    String title,
    String message,
    String confirmLabel,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed == true) await store.setOrderStatus(order, status);
  }

  Widget _orderListCard(ShopOrder order, bool selected, bool mobile) {
    final substitution =
        substitutionPreferenceLabel(order.substitutionPreference);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: selected ? const Color(0xFFF2F7F2) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? kGreen : const Color(0xFFE3D5B8),
          width: selected ? 1.8 : 1,
        ),
      ),
      child: InkWell(
        onTap: () => setState(() {
          selectedOrderId = order.id;
          if (mobile) mobileOrderDetail = true;
        }),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${order.pickupCode}  ${order.customerName.toUpperCase()}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kGreen,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _orderStatusPill(order.status),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${order.branchName} · ${order.pickupTime}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kMuted, fontSize: 12.5),
                    ),
                  ),
                  Text(
                    money(order.total),
                    style: const TextStyle(
                      color: kGreen,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${order.itemCount} items · ${order.paymentMethod}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kMuted, fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Sub: $substitution',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: kMuted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              if (order.items.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: _totalUnits(order) == 0
                      ? 0
                      : _pickedUnits(order) / _totalUnits(order),
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(999),
                  backgroundColor: const Color(0xFFEDE4CF),
                  color: kGreen,
                ),
                const SizedBox(height: 4),
                Text(
                  '${_pickedUnits(order)} / ${_totalUnits(order)} units picked',
                  style: const TextStyle(
                    color: kMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _orderInfoSection({
    required String title,
    required List<Widget> children,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: const TextStyle(
            color: kMuted,
            fontSize: 11.5,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 4),
        ...children,
      ],
    );
  }

  /// Pickup QR + scan-to-verify panel in Admin order detail.
  /// Shows the same QR the customer sees, the verified state,
  /// and the scan box staff use at the counter before completing.
  Widget _pickupQrPanel(ShopOrder order, {required bool finished}) {
    final verified = order.pickupVerified;
    if (MediaQuery.sizeOf(context).width < 700) {
      return _pickupQrPanelMobile(order, finished: finished);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: verified
            ? const Color(0xFFEFF8F0)
            : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: verified
              ? const Color(0xFFB7DFC0)
              : const Color(0xFFE3D5B8),
        ),
      ),
      child: Wrap(
        spacing: 14,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE3D5B8)),
            ),
            child: QrImageView(
              data: order.pickupQrPayload,
              size: 96,
              backgroundColor: Colors.white,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      verified
                          ? Icons.verified
                          : Icons.qr_code_scanner,
                      size: 19,
                      color: verified
                          ? const Color(0xFF166534)
                          : kGreen,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      verified
                          ? 'Pickup verified - ${order.pickupCode}'
                          : 'Pickup QR - scan customer to verify',
                      style: const TextStyle(
                        color: kGreen,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  verified
                      ? 'Verified by ${order.pickupVerifiedBy ?? 'staff'}'
                          '${order.pickupVerifiedAt == null ? '' : ' at ${order.pickupVerifiedAt}'}. '
                          'Customer: ${order.customerName} - '
                          '${order.customerPhone.isEmpty ? 'no phone' : order.customerPhone}.'
                      : 'Customer shows this QR on their order page. '
                          'Scan it (camera or USB) or type '
                          '${order.pickupCode} to verify '
                          '${order.customerName} before Complete pickup.',
                  style: const TextStyle(color: kMuted, fontSize: 12.5),
                ),
                if (!finished) ...<Widget>[
                  const SizedBox(height: 9),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 230,
                        child: TextField(
                          controller: pickupScanController,
                          focusNode: pickupScanFocus,
                          decoration: const InputDecoration(
                            labelText: 'Scan QR / type pickup code',
                            prefixIcon: Icon(Icons.qr_code_scanner,
                                color: kGreen),
                            isDense: true,
                          ),
                          onSubmitted: (value) {
                            _handlePickupScan(value, expected: order);
                            pickupScanController.clear();
                            pickupScanFocus.requestFocus();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          _handlePickupScan(
                            pickupScanController.text,
                            expected: order,
                          );
                          pickupScanController.clear();
                          pickupScanFocus.requestFocus();
                        },
                        child: const Text('Verify'),
                      ),
                      if (cameraScannerSupported) ...<Widget>[
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: () =>
                              _openPickupCamera(expected: order),
                          icon: const Icon(Icons.camera_alt_outlined,
                              size: 18),
                          label: const Text('Camera'),
                        ),
                      ],
                    ],
                  ),
                ],
                if (pickupScanOrderId == order.id &&
                    pickupScanMessage != null) ...<Widget>[
                  const SizedBox(height: 9),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: pickupScanOk
                          ? const Color(0xFFDDF3E4)
                          : const Color(0xFFFCE4E4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          pickupScanOk
                              ? Icons.check_circle
                              : Icons.warning_amber,
                          color: pickupScanOk
                              ? const Color(0xFF166534)
                              : const Color(0xFF991B1B),
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            pickupScanMessage!,
                            style: TextStyle(
                              color: pickupScanOk
                                  ? const Color(0xFF166534)
                                  : const Color(0xFF991B1B),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Mobile-only pickup QR panel. The desktop panel above is unchanged;
  /// this compact version keeps the scan field, Verify button and camera
  /// button inside the card on phone widths.
  Widget _pickupQrPanelMobile(ShopOrder order,
      {required bool finished}) {
    final verified = order.pickupVerified;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: verified
            ? const Color(0xFFEFF8F0)
            : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: verified
              ? const Color(0xFFB7DFC0)
              : const Color(0xFFE3D5B8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(9),
                  border:
                      Border.all(color: const Color(0xFFE3D5B8)),
                ),
                child: QrImageView(
                  data: order.pickupQrPayload,
                  size: 72,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          verified
                              ? Icons.verified
                              : Icons.qr_code_scanner,
                          size: 18,
                          color: verified
                              ? const Color(0xFF166534)
                              : kGreen,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            verified
                                ? 'Pickup verified'
                                : 'Pickup QR',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: kGreen,
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      order.pickupCode,
                      style: const TextStyle(
                        color: kGreen,
                        fontSize: 19,
                        height: 1.05,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      order.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            verified
                ? 'Verified by ${order.pickupVerifiedBy ?? 'staff'}'
                    '${order.pickupVerifiedAt == null ? '' : ' at ${order.pickupVerifiedAt}'}.'
                : 'Scan the customer QR, or type ${order.pickupCode}, '
                    'before Complete pickup.',
            style: const TextStyle(
                color: kMuted, fontSize: 12, height: 1.25),
          ),
          if (!finished) ...<Widget>[
            const SizedBox(height: 9),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: pickupScanController,
                    focusNode: pickupScanFocus,
                    decoration: const InputDecoration(
                      labelText: 'Scan / type code',
                      prefixIcon: Icon(Icons.qr_code_scanner,
                          color: kGreen, size: 19),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 10, vertical: 12),
                    ),
                    onSubmitted: (value) {
                      _handlePickupScan(value, expected: order);
                      pickupScanController.clear();
                      pickupScanFocus.requestFocus();
                    },
                  ),
                ),
                const SizedBox(width: 7),
                FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 12),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    _handlePickupScan(
                      pickupScanController.text,
                      expected: order,
                    );
                    pickupScanController.clear();
                    pickupScanFocus.requestFocus();
                  },
                  child: const Text('Verify'),
                ),
                if (cameraScannerSupported) ...<Widget>[
                  const SizedBox(width: 7),
                  IconButton.filled(
                    tooltip: 'Camera scan',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(42, 42),
                      padding: EdgeInsets.zero,
                      tapTargetSize:
                          MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        _openPickupCamera(expected: order),
                    icon: const Icon(Icons.camera_alt_outlined,
                        size: 20),
                  ),
                ],
              ],
            ),
          ],
          if (pickupScanOrderId == order.id &&
              pickupScanMessage != null) ...<Widget>[
            const SizedBox(height: 9),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: pickupScanOk
                    ? const Color(0xFFDDF3E4)
                    : const Color(0xFFFCE4E4),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    pickupScanOk
                        ? Icons.check_circle
                        : Icons.warning_amber,
                    color: pickupScanOk
                        ? const Color(0xFF166534)
                        : const Color(0xFF991B1B),
                    size: 18,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      pickupScanMessage!,
                      style: TextStyle(
                        color: pickupScanOk
                            ? const Color(0xFF166534)
                            : const Color(0xFF991B1B),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _orderDetail(ShopOrder order, {required bool mobile}) {
    final items = _pickingItems(order);
    final picked = _pickedUnits(order);
    final totalUnits = _totalUnits(order);
    final finished =
        order.status == 'completed' || order.status == 'cancelled';
    final substitution =
        substitutionPreferenceLabel(order.substitutionPreference);
    final phone = MediaQuery.sizeOf(context).width < 700;
    return ListView(
      padding: EdgeInsets.all(phone ? 10 : 16),
      children: <Widget>[
        if (mobile) ...<Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => mobileOrderDetail = false),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back to orders'),
            ),
          ),
          const SizedBox(height: 4),
        ],
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: EdgeInsets.all(phone ? 11 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '${order.pickupCode}  ·  ${order.customerName.toUpperCase()}',
                      style: const TextStyle(
                        color: kGreen,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    _orderStatusPill(order.status),
                    if (order.status == 'completed')
                      FilledButton.icon(
                        onPressed: () => _confirmOrderAction(
                          order,
                          'ready',
                          'Reopen order?',
                          'Order ${order.pickupCode} will move back to Ready. Stock and loyalty stay as already applied, so completing it again will not deduct or credit twice.',
                          'Reopen order',
                        ),
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('Reopen order'),
                      )
                    else if (!finished)
                      FilledButton.icon(
                        onPressed: () => _advanceOrder(order),
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        label: Text(_nextLabel(order.status)),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Placed ${DateFormat('d MMM, h:mm a').format(order.createdAt)} · ${order.paymentMethod} (${order.paymentStatusLabel})',
                  style: const TextStyle(color: kMuted),
                ),
                const Divider(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1EFE7),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final pickup = _orderInfoSection(
                        title: 'Pickup & Branch',
                        children: <Widget>[
                          Text(
                            '${order.branchName} pickup',
                            style: const TextStyle(
                              color: kGreen,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            order.pickupTime,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            order.branchAddress,
                            style: const TextStyle(
                              color: kMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      );
                      final customer = _orderInfoSection(
                        title: 'Customer & Substitution',
                        children: <Widget>[
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                order.customerPhone.isEmpty
                                    ? 'Phone not provided'
                                    : order.customerPhone,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFCE4E4),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Sub: $substitution',
                                  style: const TextStyle(
                                    color: Color(0xFF991B1B),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          _customerContactActions(order),
                        ],
                      );
                      if (mobile || constraints.maxWidth < 420) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            pickup,
                            const Divider(height: 16),
                            customer,
                          ],
                        );
                      }
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Expanded(child: pickup),
                            const VerticalDivider(
                              width: 25,
                              thickness: 1,
                              color: Color(0xFFDDD8C8),
                            ),
                            Expanded(flex: 2, child: customer),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                _pickupQrPanel(order, finished: finished),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    const Text(
                      'Picking list',
                      style: TextStyle(
                        color: kGreen,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const Text(
                      'Sorted by aisle / rack / shelf',
                      style: TextStyle(color: kMuted, fontSize: 12.5),
                    ),
                    Text(
                      '$picked / $totalUnits units picked',
                      style: const TextStyle(
                        color: kGreen,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (items.isNotEmpty)
                  LinearProgressIndicator(
                    value: totalUnits == 0 ? 0 : picked / totalUnits,
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(999),
                    backgroundColor: const Color(0xFFEDE4CF),
                    color: kGreen,
                  ),
                const SizedBox(height: 12),
                if (!finished && items.isNotEmpty) ...<Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2F7F2),
                      borderRadius: BorderRadius.circular(14),
                      border:
                          Border.all(color: const Color(0xFFE3D5B8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Scan to pick',
                          style: TextStyle(
                            color: kGreen,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          cameraScannerSupported
                              ? 'Scan each unit with the camera, USB '
                                  'scanner, or type the barcode. '
                                  'Wrong items warn and do not count.'
                              : 'Scan each unit with the USB scanner '
                                  'or type the barcode. Wrong items '
                                  'warn and do not count.',
                          style: const TextStyle(
                              color: kMuted, fontSize: 12.5),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: TextField(
                                controller: pickingScanController,
                                focusNode: pickingScanFocus,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Barcode / QR (USB scanner)',
                                  prefixIcon: Icon(
                                      Icons.barcode_reader,
                                      color: kGreen),
                                  isDense: true,
                                ),
                                onSubmitted: (value) {
                                  _handlePickScan(order, value);
                                  pickingScanController.clear();
                                  pickingScanFocus.requestFocus();
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () {
                                _handlePickScan(order,
                                    pickingScanController.text);
                                pickingScanController.clear();
                                pickingScanFocus.requestFocus();
                              },
                              child: const Text('Pick'),
                            ),
                            if (cameraScannerSupported) ...<Widget>[
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                onPressed: () =>
                                    _openPickingCamera(order),
                                icon: const Icon(
                                    Icons.qr_code_scanner,
                                    size: 18),
                                label: const Text('Camera'),
                              ),
                            ],
                          ],
                        ),
                        if (pickingScanOrderId == order.id &&
                            pickingScanMessage != null) ...<Widget>[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: pickingScanOk
                                  ? const Color(0xFFDDF3E4)
                                  : const Color(0xFFFCE4E4),
                              borderRadius:
                                  BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  pickingScanOk
                                      ? Icons.check_circle
                                      : Icons.warning_amber,
                                  color: pickingScanOk
                                      ? const Color(0xFF166534)
                                      : const Color(0xFF991B1B),
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    pickingScanMessage!,
                                    style: TextStyle(
                                      color: pickingScanOk
                                          ? const Color(0xFF166534)
                                          : const Color(0xFF991B1B),
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (!_allPicked(order))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              store.isManager
                                  ? 'Mark ready / Complete needs all '
                                      'units picked, or your manager '
                                      'override with a reason.'
                                  : 'Mark ready / Complete needs all '
                                      'units picked. Manual changes '
                                      'need a manager.',
                              style: const TextStyle(
                                color: kMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (order.pickingOverrideReason != null &&
                    order.pickingOverrideReason!.isNotEmpty) ...<Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF4D6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Manager picking override: '
                      '${order.pickingOverrideReason}'
                      '${order.pickingOverrideBy == null ? '' : ' - ${order.pickingOverrideBy}'}',
                      style: const TextStyle(
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (items.isEmpty)
                  const Text(
                    'No items on this order.',
                    style: TextStyle(color: kMuted, fontWeight: FontWeight.w700),
                  )
                else
                  for (var i = 0; i < items.length; i++) ...<Widget>[
                    Builder(
                      builder: (context) {
                        final item = items[i];
                        final pickedQty =
                            _pickedQtyFor(order, item, i);
                        final isPicked = pickedQty >= item.qty;
                        final location = _orderItemLocation(order, item);
                        final locationMissing = location.contains('No aisle');
                        return Container(
                          decoration: BoxDecoration(
                            color: isPicked
                                ? const Color(0xFFEFF6EF)
                                : const Color(0xFFFAF7EF),
                            border: Border.all(
                              color: const Color(0xFFE3D5B8),
                            ),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: CheckboxListTile(
                            value: isPicked,
                            // Manual override is manager-only; staff
                            // pick by scanning each unit.
                            onChanged: store.isManager && !finished
                                ? (_) => _setPickedQty(
                                      order,
                                      item,
                                      i,
                                      isPicked ? 0 : item.qty,
                                    )
                                : null,
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            secondary: OrderItemThumb(item: item, size: 42),
                            title: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    '${item.qty} x ${item.name}${item.unit.isEmpty ? '' : ' (${item.unit})'}',
                                    style: TextStyle(
                                      color: kGreen,
                                      fontWeight: FontWeight.w900,
                                      decoration: isPicked
                                          ? TextDecoration.lineThrough
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  money(item.lineTotal),
                                  style: const TextStyle(
                                    color: kGreen,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  location,
                                  style: TextStyle(
                                    color: locationMissing
                                        ? const Color(0xFFB45309)
                                        : kGreen,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'Barcode: '
                                  '${internalBarcodeLabel(item.effectiveInternalBarcode)}'
                                  '${(item.manufacturerBarcode ?? '').trim().isEmpty ? '' : ' - manufacturer ${item.manufacturerBarcode}'}'
                                  ' - scan to pick',
                                  style: const TextStyle(
                                    color: kMuted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment:
                                      WrapCrossAlignment.center,
                                  children: <Widget>[
                                    Container(
                                      padding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isPicked
                                            ? const Color(0xFFDDF3E4)
                                            : const Color(0xFFF3E8C8),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '$pickedQty / ${item.qty} picked',
                                        style: TextStyle(
                                          color: isPicked
                                              ? const Color(0xFF166534)
                                              : kGreen,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    if (store.isManager &&
                                        !finished) ...<Widget>[
                                      IconButton(
                                        tooltip:
                                            'Manager: one less picked',
                                        visualDensity:
                                            VisualDensity.compact,
                                        onPressed: pickedQty > 0
                                            ? () => _setPickedQty(
                                                  order,
                                                  item,
                                                  i,
                                                  pickedQty - 1,
                                                )
                                            : null,
                                        icon: const Icon(
                                            Icons.remove_circle_outline,
                                            size: 20),
                                      ),
                                      IconButton(
                                        tooltip:
                                            'Manager: one more picked',
                                        visualDensity:
                                            VisualDensity.compact,
                                        onPressed:
                                            pickedQty < item.qty
                                                ? () => _setPickedQty(
                                                      order,
                                                      item,
                                                      i,
                                                      pickedQty + 1,
                                                    )
                                                : null,
                                        icon: const Icon(
                                            Icons.add_circle_outline,
                                            size: 20),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                const Divider(height: 28),
                _orderTotalRow('Items subtotal', money(order.itemsSubtotal)),
                if (order.promoDiscount > 0)
                  _orderTotalRow(
                    'Promo ${order.promoCode ?? ''}',
                    '-${money(order.promoDiscount)}',
                  ),
                if (order.giftCardAmount > 0)
                  _orderTotalRow(
                    'Gift card ${order.giftCardCode ?? ''}',
                    '-${money(order.giftCardAmount)}',
                  ),
                if (order.loyaltyDiscount > 0)
                  _orderTotalRow(
                    'Loyalty discount',
                    '-${money(order.loyaltyDiscount)}',
                  ),
                if (order.loyaltyPointsRedeemed > 0 ||
                    order.loyaltyPointsEarned > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Loyalty ${order.memberId ?? ''}: '
                      '${order.loyaltyPointsRedeemed} redeemed '
                      '(-${money(order.loyaltyDiscount)})'
                      '${order.loyaltyRedeemRestored ? ' restored' : ''}'
                      ' · ${order.loyaltyPointsEarned} to earn'
                      '${order.loyaltyEarnApplied && !order.loyaltyEarnReversed ? ' (earned)' : ''}'
                      '${order.loyaltyEarnReversed ? ' (reversed)' : ''}',
                      style: const TextStyle(
                        color: kGreen,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    order.stockDeducted
                        ? 'Stock deducted from branch'
                        : 'Stock not deducted yet',
                    style: TextStyle(
                      color: order.stockDeducted ? kGreen : kMuted,
                      fontWeight: FontWeight.w900,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (order.status != 'cancelled')
                      OutlinedButton.icon(
                        onPressed: () => _confirmOrderAction(
                          order,
                          'cancelled',
                          order.status == 'completed'
                              ? 'Cancel and restock?'
                              : 'Cancel order?',
                          order.status == 'completed'
                              ? 'Order ${order.pickupCode} will be cancelled, deducted stock restocked, and loyalty/gift/promo restored once where applicable.'
                              : 'Order ${order.pickupCode} will be cancelled and loyalty/gift/promo restored once where applicable.',
                          order.status == 'completed'
                              ? 'Cancel + restock'
                              : 'Cancel order',
                        ),
                        icon: const Icon(Icons.cancel_outlined, size: 18),
                        label: Text(
                          order.status == 'completed'
                              ? 'Cancel + restock'
                              : 'Cancel order',
                        ),
                      ),
                    if (order.status == 'completed')
                      FilledButton.icon(
                        onPressed: () => _confirmOrderAction(
                          order,
                          'ready',
                          'Reopen order?',
                          'Order ${order.pickupCode} will move back to Ready. Stock and loyalty stay as already applied, so completing it again will not deduct or credit twice.',
                          'Reopen order',
                        ),
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('Reopen order'),
                      )
                    else if (!finished)
                      FilledButton.icon(
                        onPressed: () => _advanceOrder(order),
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        label: Text(_nextLabel(order.status)),
                      ),
                    Text(
                      'Order total  ${money(order.total)}',
                      style: const TextStyle(
                        color: kGreen,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _orderTotalRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label, style: const TextStyle(color: kMuted)),
          ),
          Text(
            value,
            style: const TextStyle(color: kGreen, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _ordersPage() {
    const filters = <String>[
      'active',
      'new',
      'packing',
      'ready',
      'completed',
      'cancelled',
    ];
    final branchOrders = store.orders
        .where(
          (order) =>
              (branchFilter == 'all' || order.branchId == branchFilter) &&
              _orderMatchesSearch(order),
        )
        .toList();
    bool isActiveOrder(ShopOrder order) =>
        order.status == 'new' ||
        order.status == 'packing' ||
        order.status == 'ready';
    final visible = branchOrders
        .where(
          (order) =>
              orderFilter == 'active'
                  ? isActiveOrder(order)
                  : order.status == orderFilter,
        )
        .toList();
    ShopOrder? selected;
    for (final order in visible) {
      if (order.id == selectedOrderId) selected = order;
    }
    selected ??= visible.isEmpty ? null : visible.first;
    ShopOrder? mobileSelected;
    for (final order in store.orders) {
      if (order.id == selectedOrderId) mobileSelected = order;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 900;
        if (!desktop && mobileOrderDetail && mobileSelected != null) {
          return _orderDetail(mobileSelected, mobile: true);
        }
        final list = visible.isEmpty
            ? const EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'No orders here',
                message:
                    'Try another branch, status or search. Pickup orders from the Customer app appear here.',
              )
            : ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  desktop ? 0 : 16,
                  4,
                  desktop ? 4 : 16,
                  16,
                ),
                itemCount: visible.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final order = visible[index];
                  return _orderListCard(
                    order,
                    selected?.id == order.id,
                    !desktop,
                  );
                },
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Wrap(
                spacing: 16,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Orders & Fulfilment',
                        style: TextStyle(
                          color: kGreen,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Active shows New, Packing and Ready only. Completed and Cancelled stay in their tabs.',
                        style: TextStyle(color: kMuted, fontSize: 12.5),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            store.ordersLive
                                ? Icons.circle
                                : Icons.sync,
                            size: 10,
                            color: store.ordersLive
                                ? const Color(0xFF1B7A43)
                                : const Color(0xFFB3261E),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            store.ordersLive
                                ? 'Live - new customer orders appear here immediately with sound'
                                : 'Reconnecting live orders...',
                            style: TextStyle(
                              color: store.ordersLive
                                  ? const Color(0xFF1B7A43)
                                  : const Color(0xFFB3261E),
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  FilledButton.icon(
                    onPressed: _openGlobalPickupScan,
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('Scan pickup QR'),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 52,
              child: ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                scrollDirection: Axis.horizontal,
                itemCount: filters.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final filter = filters[index];
                  final count = filter == 'active'
                      ? branchOrders.where(isActiveOrder).length
                      : branchOrders
                          .where((order) => order.status == filter)
                          .length;
                  final selected = orderFilter == filter;
                  final filterColor = _orderFilterColor(filter);
                  return ChoiceChip(
                    avatar: CircleAvatar(
                      radius: 11,
                      backgroundColor:
                          selected ? Colors.white : filterColor,
                      child: Icon(
                        _orderFilterIcon(filter),
                        size: 14,
                        color: selected ? filterColor : Colors.white,
                      ),
                    ),
                    label: Text(
                      '${filter == 'active' ? 'Active' : _orderStatusLabel(filter)}  $count',
                    ),
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : kGreen,
                      fontWeight: FontWeight.w800,
                    ),
                    backgroundColor: Colors.white,
                    selectedColor: kGreen,
                    side: BorderSide(
                      color: selected
                          ? kGreen
                          : const Color(0xFFE3D5B8),
                    ),
                    showCheckmark: false,
                    selected: selected,
                    onSelected: (_) => setState(() {
                      orderFilter = filter;
                      mobileOrderDetail = false;
                    }),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: orderSearchController,
                onChanged: (value) => setState(() {
                  orderSearch = value;
                  mobileOrderDetail = false;
                }),
                decoration: InputDecoration(
                  hintText: 'Search order ID, phone, or item...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: orderSearch.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            orderSearchController.clear();
                            setState(() {
                              orderSearch = '';
                              mobileOrderDetail = false;
                            });
                          },
                          icon: const Icon(Icons.clear),
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide:
                        const BorderSide(color: Color(0xFFE3D5B8)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide:
                        const BorderSide(color: Color(0xFFE3D5B8)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: desktop
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SizedBox(width: 390, child: list),
                          const SizedBox(width: 16),
                          Expanded(
                            child: selected == null
                                ? const EmptyState(
                                    icon: Icons.receipt_long_outlined,
                                    title: 'Select an order',
                                    message:
                                        'Order picking details will appear here.',
                                  )
                                : _orderDetail(selected, mobile: false),
                          ),
                        ],
                      ),
                    )
                  : list,
            ),
          ],
        );
      },
    );
  }

  String _phoneDigits(String phone) =>
      phone.replaceAll(RegExp(r'[^0-9+]'), '');

  String _internationalPhone(String phone) {
    var digits = _phoneDigits(phone);
    if (digits.startsWith('+')) digits = digits.substring(1);
    if (digits.startsWith('0')) digits = '61${digits.substring(1)}';
    return digits;
  }

  Future<void> _launchCustomerLink(Uri uri, String label) async {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $label on this device.')),
      );
    }
  }

  Widget _customerContactActions(ShopOrder order) {
    final phone = order.customerPhone.trim();
    if (phone.isEmpty) {
      return const Text(
        'Customer phone not provided - cannot call about substitutions.',
        style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700),
      );
    }
    final international = _internationalPhone(phone);
    final message = Uri.encodeComponent(
      'Hello ${order.customerName}, this is Kisaan Foods ${order.branchName} '
      'about pickup order ${order.pickupCode}. We have a question while '
      'picking your order. Your substitution preference is '
      '${substitutionPreferenceLabel(order.substitutionPreference)}.',
    );
    const compactStyle = ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        FilledButton.icon(
          style: compactStyle,
          onPressed: () => _launchCustomerLink(
            Uri(scheme: 'tel', path: '+$international'),
            'phone dialler',
          ),
          icon: const Icon(Icons.call, size: 16),
          label: const Text('Call'),
        ),
        OutlinedButton.icon(
          style: compactStyle,
          onPressed: () => _launchCustomerLink(
            Uri.parse('https://wa.me/$international?text=$message'),
            'WhatsApp',
          ),
          icon: const Icon(Icons.chat_outlined, size: 16),
          label: const Text('WhatsApp'),
        ),
        OutlinedButton.icon(
          style: compactStyle,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: phone));
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Customer phone copied.')),
            );
          },
          icon: const Icon(Icons.copy_outlined, size: 16),
          label: const Text('Copy'),
        ),
      ],
    );
  }

  Future<void> _confirmImportCatalog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Import catalog to Firestore?'),
        content: const Text(
          'This adds missing extracted Kisaan products and offers to '
          'Firestore and merges branch settings. Existing products, '
          'prices and stock are not overwritten. Prices are sample '
          'until owner confirms, except Painted Matki Diya A\$13.95.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final message = await store.importCatalogToFirestore();
    if (!mounted || message == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _openBarcodePrint(Product product, {String? branchId}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BarcodeLabelsPage(
          store: store,
          initialProductIds: <String>{product.id},
          initialBranchId: branchId,
        ),
      ),
    );
  }

  Widget _productsPage() {
    final query = productSearch.trim().toLowerCase();
    final visible = store.products
        .where(
          (product) =>
              (branchFilter == 'all' ||
                  product.availableAt(branchFilter)) &&
              (productCategory == 'All' ||
                  product.category == productCategory) &&
              (query.isEmpty ||
              product.name.toLowerCase().contains(query) ||
              product.category.toLowerCase().contains(query) ||
              product.locationSearchText.contains(query) ||
              product.effectiveInternalBarcode.contains(query) ||
              (product.cartonBarcode ?? '').contains(query) ||
              (product.barcode ?? '').toLowerCase().contains(query)),
        )
        .toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: kGreen,
        foregroundColor: Colors.white,
        onPressed: () => _editProduct(null),
        icon: const Icon(Icons.add),
        label: const Text('Add product'),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      !kFirebaseConfigured
                          ? 'Prototype sample catalog (Firebase not configured)'
                          : store.catalogLoading
                              ? 'Loading products from Firestore...'
                              : store.catalogFromFirestore
                                  ? 'Products source: Firestore (${store.products.length})'
                                  : 'Products source: not loaded yet',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      store.catalogIsEmptyInFirestore
                          ? 'Firestore is empty, so no prototype products are '
                              'shown as live. Import the extracted Kisaan '
                              'catalog once; prices stay labelled sample '
                              'until owner confirms.'
                          : 'Customer app reads this same Firestore products '
                              'collection live.',
                    ),
                    if (store.canImportCatalog) ...<Widget>[
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _confirmImportCatalog,
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Import / add missing catalog'),
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: store.updatingProductImages
                          ? null
                          : () async {
                              final message = await store
                                  .updateProductImagesToFirestore();
                              if (!mounted || message == null) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(message)),
                              );
                            },
                      icon: const Icon(Icons.image_outlined),
                      label: const Text(
                          'Update product images in Firestore'),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Relevant image per product (honey jar, juice '
                      'bottle, sambar packet...). Kisaan logo only '
                      'when no relevant image exists.',
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              BarcodeLabelsPage(store: store),
                        ),
                      ),
                      icon: const Icon(Icons.barcode_reader),
                      label: const Text('Barcode labels for all products'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _openCategories,
                      icon: const Icon(Icons.category_outlined),
                      label: const Text('Manage categories'),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Add a new category here first, then choose it '
                      'in Add/Edit product. Customer chips update live.',
                    ),
                    if (store.importingCatalog) ...<Widget>[
                      const SizedBox(height: 10),
                      const LinearProgressIndicator(),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              onChanged: (value) => setState(() => productSearch = value),
              decoration: const InputDecoration(
                hintText: 'Search product, category, barcode or aisle...',
                prefixIcon: Icon(Icons.search, color: kGreen),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: _categoryChipsRow(
              productCategory,
              (value) => setState(() => productCategory = value),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  'Popular groceries: '
                  '${store.products.where((p) => p.isPopular).length} selected'
                  '${popularSelection.isEmpty ? '' : ' - ${popularSelection.length} ticked'}',
                  style: const TextStyle(fontWeight: FontWeight.w900, color: kGreen),
                ),
                OutlinedButton(
                  onPressed: visible.isEmpty
                      ? null
                      : () => setState(() => popularSelection
                          ..clear()
                          ..addAll(visible.map((p) => p.id))),
                  child: const Text('Select visible'),
                ),
                FilledButton.icon(
                  onPressed: popularSelection.isEmpty
                      ? null
                      : () async {
                          await store.setPopularProducts(
                            Set<String>.from(popularSelection),
                            popular: true,
                          );
                          if (mounted) {
                            setState(() => popularSelection.clear());
                          }
                        },
                  icon: const Icon(Icons.star, size: 18),
                  label: const Text('Mark popular'),
                ),
                OutlinedButton(
                  onPressed: popularSelection.isEmpty
                      ? null
                      : () async {
                          await store.setPopularProducts(
                            Set<String>.from(popularSelection),
                            popular: false,
                          );
                          if (mounted) {
                            setState(() => popularSelection.clear());
                          }
                        },
                  child: const Text('Remove popular'),
                ),
                if (popularSelection.isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        setState(() => popularSelection.clear()),
                    child: const Text('Clear ticks'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: visible.isEmpty
                ? EmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: store.catalogLoading
                        ? 'Loading Firestore products'
                        : 'No products',
                    message: store.catalogIsEmptyInFirestore
                        ? 'Use Import catalog to Firestore above, or add '
                            'real products manually.'
                        : 'Add the client real products here.',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final product = visible[index];
                      return Card(
                        child: ListTile(
                          leading: ProductThumb(product: product, size: 44),
                          title: Text(
                            product.name,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            '${product.category} - ${product.unit}\n'
                            '${money(product.price)} - '
                            'Cobblebank stock ${product.stockAt('cobblebank')} - '
                            'Delahey stock ${product.stockAt('delahey')}\n'
                            '${branchNamesLabel(product.branchIds)}'
                            '${product.hasLocationAt('cobblebank') ? '\n📍 Cobblebank: ${product.locationLabelAt('cobblebank')}' : ''}'
                            '${product.hasLocationAt('delahey') ? '\n📍 Delahey: ${product.locationLabelAt('delahey')}' : ''}'
                            '\n${internalBarcodeLabel(product.effectiveInternalBarcode)}'
                            '${product.barcode != null ? ' - manufacturer ${product.barcode}' : ''}'
                            '${product.isSample ? ' - Extracted, sample price' : ''}'
                            '${product.isPopular ? '\n★ Popular #${product.popularRank}' : ''}'
                            '${product.rating > 0 ? ' - ★ ${product.ratingLabel}' : ''}',
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Checkbox(
                                value: popularSelection.contains(product.id),
                                activeColor: kGreen,
                                visualDensity: VisualDensity.compact,
                                onChanged: (value) => setState(() {
                                  if (value == true) {
                                    popularSelection.add(product.id);
                                  } else {
                                    popularSelection.remove(product.id);
                                  }
                                }),
                              ),
                              IconButton(
                                tooltip: product.isPopular
                                    ? 'Remove from Popular groceries'
                                    : 'Add to Popular groceries',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: () => store.setPopularProducts(
                                  <String>{product.id},
                                  popular: !product.isPopular,
                                ),
                                icon: Icon(
                                  product.isPopular
                                      ? Icons.star
                                      : Icons.star_border,
                                  color: kGold,
                                ),
                              ),
                              Switch(
                                value: product.isAvailable,
                                activeThumbColor: kGreen,
                                onChanged: (value) async {
                                  final old = product.isAvailable;
                                  product.isAvailable = value;
                                  final error = await store
                                      .saveProduct(product,
                                          isNew: false);
                                  if (error != null) {
                                    product.isAvailable = old;
                                    if (mounted) {
                                      setState(() {});
                                      _adminSnack(
                                          'Product NOT saved: $error');
                                    }
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Print barcode label',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: () => _openBarcodePrint(product),
                                icon: const Icon(
                                  Icons.print_outlined,
                                  color: kGreen,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: () => _editProduct(product),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: () => _confirmDeleteProduct(product),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteProduct(Product product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete product?'),
          content: Text('Delete ${product.name} from the shop?'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      final error = await store.deleteProduct(product);
      if (mounted) {
        _adminSnack(error == null
            ? 'Product deleted'
            : 'Product NOT deleted: $error');
      }
    }
  }

  Future<void> _editProduct(Product? existing) async {
    final isNew = existing == null;
    final name = TextEditingController(text: existing?.name ?? '');
    final unit = TextEditingController(text: existing?.unit ?? '');
    final price = TextEditingController(
      text: existing == null ? '' : existing.price.toStringAsFixed(2),
    );
    final oldPrice = TextEditingController(
      text: existing?.oldPrice?.toStringAsFixed(2) ?? '',
    );
    final cobblebankStock = TextEditingController(
      text: existing == null ? '20' : '${existing.stockAt('cobblebank')}',
    );
    final delaheyStock = TextEditingController(
      text: existing == null ? '20' : '${existing.stockAt('delahey')}',
    );
    final cobblebankAisle = TextEditingController(
      text: existing?.locationAt('cobblebank').aisle ?? '',
    );
    final cobblebankRack = TextEditingController(
      text: existing?.locationAt('cobblebank').rack ?? '',
    );
    final cobblebankShelf = TextEditingController(
      text: existing?.locationAt('cobblebank').shelf ?? '',
    );
    final delaheyAisle = TextEditingController(
      text: existing?.locationAt('delahey').aisle ?? '',
    );
    final delaheyRack = TextEditingController(
      text: existing?.locationAt('delahey').rack ?? '',
    );
    final delaheyShelf = TextEditingController(
      text: existing?.locationAt('delahey').shelf ?? '',
    );
    var atCobblebank = existing?.availableAt('cobblebank') ?? true;
    var atDelahey = existing?.availableAt('delahey') ?? true;
    final emoji = TextEditingController(text: existing?.emoji ?? '🛒');
    final barcode = TextEditingController(text: existing?.barcode ?? '');
    final cartonBarcode =
        TextEditingController(text: existing?.cartonBarcode ?? '');
    final unitsPerCarton = TextEditingController(
      text: existing?.unitsPerCarton?.toString() ?? '',
    );
    final cartonPackLabel =
        TextEditingController(text: existing?.cartonPackLabel ?? '');
    final imageUrl = TextEditingController(text: existing?.imageUrl ?? '');
    final costPrice = TextEditingController(
      text: existing?.costPrice?.toStringAsFixed(2) ?? '',
    );
    var category = existing?.category ??
        (store.activeCategoryNames.isEmpty
            ? kCategories.first
            : store.activeCategoryNames.first);
    var available = existing?.isAvailable ?? true;
    var isPopular = existing?.isPopular ?? false;
    final popularRank = TextEditingController(
      text: existing == null || existing.popularRank >= 999
          ? ''
          : '${existing.popularRank}',
    );
    final rating = TextEditingController(
      text: existing == null || existing.rating <= 0
          ? ''
          : existing.rating.toStringAsFixed(1),
    );
    final reviewCount = TextEditingController(
      text: existing == null || existing.reviewCount <= 0
          ? ''
          : '${existing.reviewCount}',
    );
    final formKey = GlobalKey<FormState>();

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.94,
        maxWidth: 820,
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        isNew ? 'Add product' : 'Edit product',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: name,
                        decoration:
                            const InputDecoration(labelText: 'Product name'),
                        validator: (value) =>
                            (value == null || value.trim().isEmpty)
                                ? 'Enter product name'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: category,
                        decoration: const InputDecoration(labelText: 'Category'),
                        items: store
                            .categoryNamesForProduct(category)
                            .map(
                              (item) => DropdownMenuItem<String>(
                                value: item,
                                child: Text(
                                    '${store.categoryEmojiFor(item)}  $item'),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setSheetState(() => category = value);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: unit,
                              decoration: const InputDecoration(
                                labelText: 'Unit (1 kg, 400 g)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 90,
                            child: TextFormField(
                              controller: emoji,
                              decoration:
                                  const InputDecoration(labelText: 'Icon'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: imageUrl,
                        decoration: const InputDecoration(
                          labelText: 'Product image URL (optional)',
                          helperText:
                              'Leave blank to show Kisaan Foods logo',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: price,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Price A\$',
                              ),
                              validator: (value) {
                                final parsed =
                                    double.tryParse(value ?? '');
                                return parsed == null || parsed <= 0
                                    ? 'Enter price greater than 0'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: oldPrice,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Old / compare price A\$ (optional)',
                                helperText:
                                    'Struck through + Save amount on '
                                    'scan and shelf label',
                              ),
                              validator: (value) {
                                final text = (value ?? '').trim();
                                if (text.isEmpty) return null;
                                final parsed = double.tryParse(text);
                                final sell =
                                    double.tryParse(price.text.trim()) ?? 0;
                                return parsed == null ||
                                        !parsed.isFinite ||
                                        parsed <= sell
                                    ? 'Must be higher than price'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: barcode,
                              decoration: const InputDecoration(
                                labelText: 'Manufacturer barcode (optional)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: costPrice,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Cost price A\$ (optional)',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: cartonBarcode,
                              decoration: const InputDecoration(
                                labelText: 'Carton barcode ITF-14 (optional)',
                                hintText: '19313715600303',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: unitsPerCarton,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Units / carton',
                                hintText: '6',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: cartonPackLabel,
                              decoration: const InputDecoration(
                                labelText: 'Pack size',
                                hintText: '6 x 30 eggs',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        existing?.hasInternalBarcode ?? false
                            ? 'Kisaan label barcode: '
                                '${internalBarcodeLabel(existing!.effectiveInternalBarcode)} '
                                '(auto, cannot edit)'
                            : 'Kisaan label barcode: generated '
                                'automatically on save',
                        style: const TextStyle(color: kMuted, fontSize: 12.5),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: cobblebankStock,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Cobblebank stock',
                              ),
                              validator: (value) {
                                final parsed =
                                    int.tryParse(value ?? '');
                                return parsed == null || parsed < 0
                                    ? 'Enter stock 0 or more'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: delaheyStock,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Delahey stock',
                              ),
                              validator: (value) {
                                final parsed =
                                    int.tryParse(value ?? '');
                                return parsed == null || parsed < 0
                                    ? 'Enter stock 0 or more'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Sold at Cobblebank'),
                        value: atCobblebank,
                        activeColor: kGreen,
                        onChanged: (value) =>
                            setSheetState(() => atCobblebank = value ?? false),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Sold at Delahey'),
                        value: atDelahey,
                        activeColor: kGreen,
                        onChanged: (value) =>
                            setSheetState(() => atDelahey = value ?? false),
                      ),
                      if (!atCobblebank && !atDelahey)
                        const Text(
                          'Select at least one branch.',
                          style: TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      const SizedBox(height: 8),
                      const Text(
                        'Store location (optional)',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                        ),
                      ),
                      const Text(
                        'Aisle / rack / shelf can be different at each branch. '
                        'Used for stock search, order picking and shelf labels.',
                        style: TextStyle(color: kMuted, fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Cobblebank location',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: cobblebankAisle,
                              decoration: const InputDecoration(
                                labelText: 'Aisle no.',
                                hintText: '3',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: cobblebankRack,
                              decoration: const InputDecoration(
                                labelText: 'Rack no.',
                                hintText: 'R2',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: cobblebankShelf,
                              decoration: const InputDecoration(
                                labelText: 'Shelf no.',
                                hintText: 'S1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Delahey location',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: delaheyAisle,
                              decoration: const InputDecoration(
                                labelText: 'Aisle no.',
                                hintText: '3',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: delaheyRack,
                              decoration: const InputDecoration(
                                labelText: 'Rack no.',
                                hintText: 'R2',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: delaheyShelf,
                              decoration: const InputDecoration(
                                labelText: 'Shelf no.',
                                hintText: 'S1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Popular groceries'),
                        subtitle: const Text(
                          'Show in Customer Popular groceries. '
                          'Lower rank shows first.',
                        ),
                        value: isPopular,
                        activeThumbColor: kGreen,
                        onChanged: (value) =>
                            setSheetState(() => isPopular = value),
                      ),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              controller: popularRank,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Popular rank (1 first)',
                              ),
                              validator: (value) {
                                final text = (value ?? '').trim();
                                if (text.isEmpty) return null;
                                final rank = int.tryParse(text);
                                return rank == null || rank < 1
                                    ? 'Enter 1 or more'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: rating,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Rating 0-5 (optional)',
                              ),
                              validator: (value) {
                                final text = (value ?? '').trim();
                                if (text.isEmpty) return null;
                                final stars = double.tryParse(text);
                                return stars == null || stars < 0 || stars > 5
                                    ? 'Enter 0 to 5'
                                    : null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: reviewCount,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Review count',
                              ),
                              validator: (value) {
                                final text = (value ?? '').trim();
                                if (text.isEmpty) return null;
                                final count = int.tryParse(text);
                                return count == null || count < 0
                                    ? 'Enter 0 or more'
                                    : null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Available for sale'),
                        subtitle: const Text('Off means sold out in Customer app'),
                        value: available,
                        activeThumbColor: kGreen,
                        onChanged: (value) =>
                            setSheetState(() => available = value),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () {
                            if ((formKey.currentState?.validate() ?? false) &&
                                (atCobblebank || atDelahey)) {
                              Navigator.of(sheetContext).pop(true);
                            }
                          },
                          child: Text(isNew ? 'Add product' : 'Save product'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (saved != true) return;
    final product = Product(
      id: existing?.id ??
          'product-${DateTime.now().millisecondsSinceEpoch}',
      name: name.text.trim(),
      category: category,
      unit: unit.text.trim(),
      price: double.parse(price.text.trim()),
      oldPrice: double.tryParse(oldPrice.text.trim()),
      stockByBranch: <String, int>{
        'cobblebank': int.parse(cobblebankStock.text.trim()),
        'delahey': int.parse(delaheyStock.text.trim()),
      },
      locationByBranch: <String, StoreLocation>{
        'cobblebank': StoreLocation(
          aisle: cobblebankAisle.text.trim(),
          rack: cobblebankRack.text.trim(),
          shelf: cobblebankShelf.text.trim(),
        ),
        'delahey': StoreLocation(
          aisle: delaheyAisle.text.trim(),
          rack: delaheyRack.text.trim(),
          shelf: delaheyShelf.text.trim(),
        ),
      },
      branchIds: <String>[
        if (atCobblebank) 'cobblebank',
        if (atDelahey) 'delahey',
      ],
      isAvailable: available,
      isSample: existing?.isSample ?? false,
      emoji: emoji.text.trim().isEmpty ? '🛒' : emoji.text.trim(),
      imageUrl: imageUrl.text.trim().isEmpty ? null : imageUrl.text.trim(),
      imageAsset: existing?.imageAsset,
      barcode: barcode.text.trim().isEmpty ? null : barcode.text.trim(),
      internalBarcode: existing?.internalBarcode,
      cartonBarcode: cartonBarcodeCode(cartonBarcode.text) ??
          (cartonBarcode.text.trim().isEmpty
              ? null
              : cartonBarcode.text.trim()),
      unitsPerCarton: int.tryParse(unitsPerCarton.text.trim()),
      cartonPackLabel: cartonPackLabel.text.trim().isEmpty
          ? null
          : cartonPackLabel.text.trim(),
      cartonCostPrice: existing?.cartonCostPrice,
      costPrice: double.tryParse(costPrice.text.trim()),
      isPopular: isPopular,
      popularRank: int.tryParse(popularRank.text.trim()) ?? 999,
      rating: (double.tryParse(rating.text.trim()) ?? 0).clamp(0, 5),
      reviewCount: int.tryParse(reviewCount.text.trim()) ?? 0,
    );
    final saveError = await store.saveProduct(product, isNew: isNew);
    if (saveError != null) {
      if (mounted) _adminSnack('Product NOT saved: $saveError');
      return;
    }
    // Keep stock history complete when stock is changed here instead
    // of on the Stock page.
    for (final branchId in kAllBranchIds) {
      final newQty = product.stockAt(branchId);
      final oldQty = existing?.stockAt(branchId) ?? 0;
      await store.recordStockMovement(
        product,
        branchId,
        newQty - oldQty,
        newQty,
        isNew ? 'Stock received' : 'Correction',
      );
    }
    // Shelf label still shows the old price until reprinted.
    final priceChanged = existing != null &&
        (existing.price != product.price ||
            existing.oldPrice != product.oldPrice);
    if (priceChanged && mounted) {
      final printNow = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Price changed - print new shelf label?'),
          content: Text(
            '${product.name} is now ${money(product.price)}'
            '${product.hasOldPrice ? ' (was ${money(product.oldPrice!)}, ${product.saveLabel})' : ''}. '
            'The shelf label in store still shows the old price.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Later'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.print),
              label: const Text('Print new label'),
            ),
          ],
        ),
      );
      if (printNow == true && mounted) {
        _openBarcodePrint(product);
      }
    }
  }


  Color _stockStatusColor(String status) {
    switch (status) {
      case 'Out of stock':
        return const Color(0xFFB3261E);
      case 'Low stock':
        return const Color(0xFF8A6D00);
      case 'In stock':
        return kGreen;
      default:
        return kMuted;
    }
  }

  Widget _stockSummaryCard(
    String label,
    int value,
    IconData icon, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: '$label: $value${selected ? ', selected filter' : ''}',
        child: Card(
          margin: EdgeInsets.zero,
          color: selected ? const Color(0xFFE7F0E4) : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: selected ? kGreen : const Color(0xFFE3D5B8),
              width: selected ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Row(
                children: <Widget>[
                  CircleAvatar(
                    radius: 15,
                    backgroundColor:
                        selected ? kGreen : const Color(0xFFF3E8C8),
                    child: Icon(
                      icon,
                      color: selected ? Colors.white : kGold,
                      size: 17,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text('$value', style: const TextStyle(fontSize: 17, height: 1, fontWeight: FontWeight.w900, color: kGreen)),
                        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: selected ? kGreen : kMuted, fontSize: 10.5, height: 1.1, fontWeight: selected ? FontWeight.w900 : FontWeight.normal)),
                      ],
                    ),
                  ),
                  if (selected)
                    const Icon(Icons.check_circle, color: kGreen, size: 17),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _branchStockRow(Product product, Branch branch) {
    final stock = product.stockAt(branch.id);
    final status = product.stockStatusAt(branch.id);
    final soldHere = product.availableAt(branch.id);
    final hasLocation = product.hasLocationAt(branch.id);
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE9DCC0)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(child: Text(branch.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5, color: kGreen))),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _stockStatusColor(status).withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: _stockStatusColor(status).withValues(alpha: 0.45)),
                      ),
                      child: Text(status, style: TextStyle(color: _stockStatusColor(status), fontSize: 10, height: 1, fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  hasLocation ? '📍 ${product.locationLabelAt(branch.id)}' : '📍 No location',
                  softWrap: true,
                  style: TextStyle(color: hasLocation ? kGreen : kMuted, fontSize: 11, height: 1.15, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove 1 from ${branch.name} stock',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            onPressed: soldHere && stock > 0 ? () => store.adjustStock(product, branch.id, -1) : null,
            icon: const Icon(Icons.remove_circle_outline, color: kGreen, size: 21),
          ),
          SizedBox(width: 30, child: Text('$stock', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kGreen))),
          IconButton(
            tooltip: 'Add 1 to ${branch.name} stock',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            onPressed: soldHere ? () => store.adjustStock(product, branch.id, 1) : null,
            icon: const Icon(Icons.add_circle_outline, color: kGreen, size: 21),
          ),
          TextButton(
            onPressed: soldHere ? () => _setStockDialog(product, branch) : null,
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(36, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            child: const Text('Set'),
          ),
        ],
      ),
    );
  }

  Future<void> _setStockDialog(Product product, Branch branch) async {
    final qtyController =
        TextEditingController(text: '${product.stockAt(branch.id)}');
    var reason = kStockReasons.first;
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('Set ${branch.name} stock'),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${product.name} - ${product.unit}\n'
                      'Current stock: ${product.stockAt(branch.id)}',
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: qtyController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'New stock quantity',
                      ),
                      validator: (value) {
                        final qty = int.tryParse(value ?? '');
                        if (qty == null || qty < 0) {
                          return 'Enter 0 or more';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: reason,
                      decoration: const InputDecoration(labelText: 'Reason'),
                      items: kStockReasons
                          .map(
                            (item) => DropdownMenuItem<String>(
                              value: item,
                              child: Text(item),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => reason = value);
                        }
                      },
                    ),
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
                    if (formKey.currentState?.validate() ?? false) {
                      Navigator.of(dialogContext).pop(true);
                    }
                  },
                  child: const Text('Save stock'),
                ),
              ],
            );
          },
        );
      },
    );
    if (saved == true) {
      await store.setStock(
        product,
        branch.id,
        int.parse(qtyController.text.trim()),
        reason: reason,
      );
    }
  }

  Widget _stockPage() {
    final query = stockSearch.trim().toLowerCase();
    bool branchMatches(Product product, bool Function(String) test) {
      final branchIds =
          branchFilter == 'all' ? kAllBranchIds : <String>[branchFilter];
      return branchIds.any(
        (branchId) => product.availableAt(branchId) && test(branchId),
      );
    }

    final selectedBranchIds =
        branchFilter == 'all' ? kAllBranchIds : <String>[branchFilter];
    String locationSearchText(Product product) => selectedBranchIds
        .where(product.availableAt)
        .map(
          (branchId) =>
              '${branchById(branchId).name} '
              '${product.locationAt(branchId).searchText}',
        )
        .join(' ')
        .toLowerCase();

    // Summary counts use every active filter except the stock-status card
    // itself. That keeps Low/Out counts useful while one status is selected,
    // while Total units below follows the exact visible list.
    final matching = store.products.where((product) {
      if (stockCategory != 'All' && product.category != stockCategory) {
        return false;
      }
      if (branchFilter != 'all' && !product.availableAt(branchFilter)) {
        return false;
      }
      if (query.isNotEmpty &&
          !product.name.toLowerCase().contains(query) &&
          !product.category.toLowerCase().contains(query) &&
          !locationSearchText(product).contains(query) &&
          !product.effectiveInternalBarcode.contains(query) &&
          !(product.cartonBarcode ?? '').contains(query) &&
          !(product.barcode ?? '').toLowerCase().contains(query)) {
        return false;
      }
      if (stockLocationFilter == 'Location set' &&
          !branchMatches(product, product.hasLocationAt)) {
        return false;
      }
      if (stockLocationFilter == 'No location' &&
          branchMatches(product, product.hasLocationAt)) {
        return false;
      }
      return true;
    }).toList();
    final visible = matching.where((product) {
      if (stockFilter == 'Low') {
        return branchMatches(product, product.lowAt);
      }
      if (stockFilter == 'LowOrOut') {
        return branchMatches(
          product,
          (branchId) => product.stockAt(branchId) <= 5,
        );
      }
      if (stockFilter == 'Out') {
        return branchMatches(
          product,
          (branchId) => product.stockAt(branchId) <= 0,
        );
      }
      return true;
    }).toList();
    final filteredTotalUnits = visible.fold<int>(
      0,
      (total, product) =>
          total +
          selectedBranchIds
              .where(product.availableAt)
              .fold<int>(
                0,
                (branchTotal, branchId) =>
                    branchTotal + product.stockAt(branchId),
              ),
    );
    final filteredLowStockCount = matching.fold<int>(
      0,
      (total, product) =>
          total + selectedBranchIds.where(product.lowAt).length,
    );
    final filteredOutOfStockCount = matching.fold<int>(
      0,
      (total, product) =>
          total +
          selectedBranchIds
              .where(
                (branchId) =>
                    product.availableAt(branchId) &&
                    product.stockAt(branchId) <= 0,
              )
              .length,
    );
    visible.sort((a, b) {
      if (stockSort == 'Name') {
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      if (stockSort == 'Low stock') {
        final branchIds =
            branchFilter == 'all' ? kAllBranchIds : <String>[branchFilter];
        int lowest(Product product) => branchIds
            .where(product.availableAt)
            .map(product.stockAt)
            .fold<int>(1 << 30, (min, value) => value < min ? value : min);
        final byStock = lowest(a).compareTo(lowest(b));
        if (byStock != 0) return byStock;
      }
      final primaryBranch =
          branchFilter == 'all' ? kDefaultBranchId : branchFilter;
      var result = compareProductStoreLocation(a, b, primaryBranch);
      if (result == 0 && branchFilter == 'all') {
        result = compareProductStoreLocation(a, b, 'delahey');
      }
      return result;
    });
    final movements = store.movementsFor(branchFilter).take(20).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 1120 ? 3 : (width >= 700 ? 2 : 1);
        final cardWidth = (width - 24 - (columns - 1) * 10) / columns;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 18),
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('Stock', style: TextStyle(fontSize: 21, height: 1, fontWeight: FontWeight.w900, color: kGreen)),
                      SizedBox(height: 3),
                      Text('Branch stock, aisle/rack/shelf and quick adjustments.', style: TextStyle(color: kMuted, fontSize: 12)),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ImportPage(store: store, initialMode: 1))),
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: const Text('Scan'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ImportPage(store: store))),
                  icon: const Icon(Icons.receipt_long_outlined, size: 17),
                  label: const Text('Import bill'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BarcodeLabelsPage(store: store))),
                  icon: const Icon(Icons.label_outline, size: 17),
                  label: const Text('Print labels'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OperationsPage(store: store))),
                  icon: const AdminColorIcon(emoji: '🧭', colors: <Color>[Color(0xFF5EEAD4), Color(0xFF0F766E)], compact: true),
                  label: Text('Operations${store.expiryAlertCountFor(branchFilter) > 0 ? ' (${store.expiryAlertCountFor(branchFilter)})' : ''}'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Row(
              children: <Widget>[
                _stockSummaryCard(
                  'Total units',
                  filteredTotalUnits,
                  Icons.inventory_2,
                  selected: stockFilter == 'All',
                  onTap: () => setState(() => stockFilter = 'All'),
                ),
                const SizedBox(width: 8),
                _stockSummaryCard(
                  'Low stock',
                  filteredLowStockCount,
                  Icons.warning_amber,
                  selected: stockFilter == 'Low',
                  onTap: () => setState(
                    () => stockFilter = stockFilter == 'Low' ? 'All' : 'Low',
                  ),
                ),
                const SizedBox(width: 8),
                _stockSummaryCard(
                  'Out of stock',
                  filteredOutOfStockCount,
                  Icons.remove_shopping_cart_outlined,
                  selected: stockFilter == 'Out',
                  onTap: () => setState(
                    () => stockFilter = stockFilter == 'Out' ? 'All' : 'Out',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            TextField(
              onChanged: (value) => setState(() => stockSearch = value),
              decoration: const InputDecoration(
                hintText: 'Search product, barcode or aisle/rack...',
                prefixIcon: Icon(Icons.search, color: kGreen),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              ),
            ),
            const SizedBox(height: 7),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final name in <String>['All', ...store.allCategoryNames]) ...<Widget>[
                    CategoryImageChip(
                      category: name,
                      emoji: store.categoryEmojiFor(name),
                      label: store.categoryByName(name)?.isActive == false ? '$name (off)' : name,
                      selected: stockCategory == name,
                      onSelected: (_) => setState(() => stockCategory = name),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 7),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                for (final filter in <String>['All', 'Low', 'Out', 'LowOrOut'])
                  ChoiceChip(label: Text(filter == 'All' ? 'All stock' : filter == 'LowOrOut' ? 'Low + Out (5 or less)' : '$filter stock'), selected: stockFilter == filter, onSelected: (_) => setState(() => stockFilter = filter), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                for (final filter in <String>['All locations', 'Location set', 'No location'])
                  ChoiceChip(label: Text(filter), selected: stockLocationFilter == filter, onSelected: (_) => setState(() => stockLocationFilter = filter), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                const Text('Sort:', style: TextStyle(fontWeight: FontWeight.w900, color: kGreen)),
                for (final sort in <String>['Aisle', 'Name', 'Low stock'])
                  ChoiceChip(label: Text(sort), selected: stockSort == sort, onSelected: (_) => setState(() => stockSort = sort), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
              ],
            ),
            const SizedBox(height: 10),
            if (visible.isEmpty)
              const Card(child: ListTile(leading: Icon(Icons.check_circle, color: kGreen), title: Text('No products in this stock view')))
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.start,
                children: <Widget>[
                  for (final product in visible)
                    SizedBox(
                      width: cardWidth,
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  ProductThumb(product: product, size: 56),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(product.name, softWrap: true, style: const TextStyle(fontWeight: FontWeight.w900, color: kInk, fontSize: 14.5, height: 1.15)),
                                        const SizedBox(height: 2),
                                        Text('${product.category} · ${product.unit}', softWrap: true, style: const TextStyle(color: kMuted, fontSize: 11.5, height: 1.15)),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(color: const Color(0xFFF3E8C8), borderRadius: BorderRadius.circular(999)),
                                        child: Text('Total ${product.totalStock}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: kGreen)),
                                      ),
                                      IconButton(
                                        tooltip: 'Print barcode label',
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints.tightFor(width: 32, height: 30),
                                        onPressed: () => _openBarcodePrint(product, branchId: branchFilter == 'all' ? null : branchFilter),
                                        icon: const Icon(Icons.print_outlined, color: kGreen, size: 20),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              for (final branch in kBranches)
                                if (branchFilter == 'all' || branchFilter == branch.id)
                                  _branchStockRow(product, branch),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 14),
        const SectionTitle(title: 'Recent stock movements'),
        if (movements.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.history, color: kGreen),
              title: Text('No stock movements yet'),
              subtitle: Text(
                'Adjust stock or complete an order and it will show here.',
              ),
            ),
          )
        else
          for (final movement in movements)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  dense: true,
                  leading: Text(
                    movement.change > 0
                        ? '+${movement.change}'
                        : '${movement.change}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: movement.change >= 0
                          ? kGreen
                          : const Color(0xFFB3261E),
                    ),
                  ),
                  title: Text(
                    '${movement.productName} - ${movement.branchName}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${movement.reason} - stock now ${movement.newStock} - '
                    '${DateFormat('d MMM h:mm a').format(movement.createdAt)}'
                    '${movement.orderId != null ? ' - order ${movement.orderId}' : ''}'
                    '${movement.note != null ? '\n${movement.note}' : ''}'
                    '${movement.isSample ? ' - sample' : ''}',
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _offersPage() {
    final phone = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: kGreen,
        foregroundColor: Colors.white,
        onPressed: () => _editOffer(null),
        icon: const Icon(Icons.add),
        label: const Text('Add offer'),
      ),
      body: store.offers.isEmpty
          ? const EmptyState(
              icon: Icons.local_offer_outlined,
              title: 'No offers',
              message: 'Add a store offer for the Customer app home page.',
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                  phone ? 10 : 16, phone ? 10 : 16, phone ? 10 : 16, 96),
              itemCount: store.offers.length,
              separatorBuilder: (_, __) =>
                  SizedBox(height: phone ? 9 : 12),
              itemBuilder: (context, index) {
                final offer = store.offers[index];
                final offerProducts = store.products
                    .where((product) => offer.productIds.contains(product.id))
                    .toList();
                final firstOfferProduct =
                    offerProducts.isEmpty ? null : offerProducts.first;
                if (phone) {
                  final meta = <String>[
                    if (offer.priceLabel.isNotEmpty)
                      'Offer price: ${offer.priceLabel}',
                    branchNamesLabel(offer.branchIds),
                    offer.scheduleStatusLabel,
                    offer.endLabel,
                    if (offer.isSample) 'Extracted/sample',
                  ];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 11, 12, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              ProductThumb(
                                product: firstOfferProduct,
                                imageUrl:
                                    offer.effectiveCustomImageUrl,
                                imageAsset: offer.imageAsset,
                                name: firstOfferProduct?.name ??
                                    offer.title,
                                category:
                                    firstOfferProduct?.category,
                                size: 44,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.only(top: 2),
                                  child: Text(
                                    offer.title,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      height: 1.15,
                                      fontWeight: FontWeight.w900,
                                      color: kGreen,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              SizedBox(
                                width: 48,
                                height: 34,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Switch(
                                    value: offer.isActive,
                                    activeThumbColor: kGreen,
                                    onChanged: (value) async {
                                      final old = offer.isActive;
                                      offer.isActive = value;
                                      final error =
                                          await store.saveOffer(offer,
                                              isNew: false);
                                      if (error != null) {
                                        offer.isActive = old;
                                        if (mounted) {
                                          setState(() {});
                                          _adminSnack(
                                              'Offer NOT saved: $error');
                                        }
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (offer.detail.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 8),
                            Text(
                              offer.detail,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                color: kMuted,
                              ),
                            ),
                          ],
                          if (offer.productNames.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 7),
                            Text.rich(
                              TextSpan(
                                children: <InlineSpan>[
                                  const TextSpan(
                                    text: 'Products: ',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      color: kGreen,
                                    ),
                                  ),
                                  TextSpan(
                                      text: offer.productNames
                                          .join(', ')),
                                ],
                              ),
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                color: kMuted,
                              ),
                            ),
                          ],
                          const SizedBox(height: 9),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final label in meta)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF7F3EF),
                                    borderRadius:
                                        BorderRadius.circular(999),
                                    border: Border.all(
                                        color:
                                            const Color(0xFFE3D5B8)),
                                  ),
                                  child: Text(
                                    label,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      height: 1.1,
                                      fontWeight: FontWeight.w800,
                                      color: kGreen,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: OfferCountdown(
                                  offer: offer,
                                  compact: true,
                                  onBoundary: () {
                                    if (mounted) setState(() {});
                                  },
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 38, minHeight: 38),
                                onPressed: () => _editOffer(offer),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 38, minHeight: 38),
                                onPressed: () async {
                                  final error =
                                      await store.deleteOffer(offer);
                                  if (error != null && mounted) {
                                    _adminSnack(
                                        'Offer NOT deleted: $error');
                                  }
                                },
                                icon:
                                    const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ListTile(
                    leading: ProductThumb(
                      product: firstOfferProduct,
                      imageUrl: offer.effectiveCustomImageUrl,
                      imageAsset: offer.imageAsset,
                      name: firstOfferProduct?.name ?? offer.title,
                      category: firstOfferProduct?.category,
                      size: 48,
                    ),
                    title: Text(
                      offer.title,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${offer.detail}'
                      '${offer.productNames.isEmpty ? '' : '\nProducts: ${offer.productNames.join(', ')}'}'
                      '${offer.priceLabel.isEmpty ? '' : '\nOffer price: ${offer.priceLabel}'}'
                      '\n${branchNamesLabel(offer.branchIds)}'
                      ' - ${offer.scheduleStatusLabel}'
                      '\n${offer.endLabel}'
                      '${offer.isSample ? '\nExtracted/sample' : ''}',
                    ),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Switch(
                          value: offer.isActive,
                          activeThumbColor: kGreen,
                          onChanged: (value) async {
                            final old = offer.isActive;
                            offer.isActive = value;
                            final error = await store.saveOffer(
                                offer,
                                isNew: false);
                            if (error != null) {
                              offer.isActive = old;
                              if (mounted) {
                                setState(() {});
                                _adminSnack(
                                    'Offer NOT saved: $error');
                              }
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Edit',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                          onPressed: () => _editOffer(offer),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                          onPressed: () async {
                            final error =
                                await store.deleteOffer(offer);
                            if (error != null && mounted) {
                              _adminSnack(
                                  'Offer NOT deleted: $error');
                            }
                          },
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: OfferCountdown(
                          offer: offer,
                          compact: true,
                          onBoundary: () {
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Future<void> _editOffer(Offer? existing) async {
    final isNew = existing == null;
    final title = TextEditingController(text: existing?.title ?? '');
    final detail = TextEditingController(text: existing?.detail ?? '');
    final existingFirstProduct = existing == null
        ? null
        : store.products
            .where((product) => existing.productIds.contains(product.id))
            .firstOrNull;
    final legacyCustom = existing?.customImageUrl ??
        (existing?.imageUrl != null &&
                existing!.imageUrl != existingFirstProduct?.imageUrl
            ? existing.imageUrl
            : '');
    final customImageUrl = TextEditingController(text: legacyCustom ?? '');
    String? previewCheckedUrl;
    bool? previewLoaded;
    final offerPrice = TextEditingController(
        text: existing?.offerPrice?.toStringAsFixed(2) ?? '');
    final discountPercent = TextEditingController(
        text: existing?.discountPercent?.toStringAsFixed(0) ?? '');
    final selectedProductIds = <String>{...?existing?.productIds};
    var productQuery = '';
    var offerCategory = 'All';
    var active = existing?.isActive ?? true;
    var atCobblebank = existing?.branchIds.contains('cobblebank') ?? true;
    var atDelahey = existing?.branchIds.contains('delahey') ?? true;
    DateTime? startsAt = existing?.startsAt;
    DateTime? endsAt = existing?.endsAt;
    String? scheduleError;
    final formKey = GlobalKey<FormState>();

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.94,
        maxWidth: 820,
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final selectedProducts = store.products
                .where((product) => selectedProductIds.contains(product.id))
                .toList();
            final firstSelectedProduct =
                selectedProducts.isEmpty ? null : selectedProducts.first;
            final query = productQuery.trim().toLowerCase();
            final filteredProducts = store.products.where((product) {
              if (offerCategory != 'All' &&
                  normalizeCategoryName(product.category) !=
                      normalizeCategoryName(offerCategory)) {
                return false;
              }
              if (query.isEmpty) return true;
              return product.name.toLowerCase().contains(query) ||
                  product.category.toLowerCase().contains(query) ||
                  (product.barcode ?? '').contains(query) ||
                  product.effectiveInternalBarcode.contains(query) ||
              (product.cartonBarcode ?? '').contains(query);
            }).toList();
            final customUrl = customImageUrl.text.trim();
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.92,
                ),
                child: SingleChildScrollView(
                  child: Form(
                    key: formKey,
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      isNew ? 'Add offer' : 'Edit offer',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: kGreen,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: title,
                      decoration: const InputDecoration(labelText: 'Offer title'),
                      validator: (value) =>
                          (value == null || value.trim().isEmpty)
                              ? 'Enter offer title'
                              : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: detail,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Offer detail'),
                    ),

                    const SizedBox(height: 14),
                    const Text(
                      'Offer products',
                      style: TextStyle(
                          fontWeight: FontWeight.w900, color: kGreen),
                    ),
                    const Text(
                      'Select product(s). Customer sees the product image '
                      'on the offer and can open or add the product.',
                      style: TextStyle(color: kMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    OfferImage(
                      offer: Offer(
                        id: existing?.id ?? 'preview',
                        title: title.text,
                        detail: '',
                        customImageUrl:
                            customUrl.isEmpty ? null : customUrl,
                        imageAsset: firstSelectedProduct?.imageAsset ??
                            existing?.imageAsset,
                      ),
                      product: firstSelectedProduct,
                      height: 96,
                      compactFallback: true,
                      onStatus: (url, loaded) {
                        if (!sheetContext.mounted) return;
                        if (previewCheckedUrl != url ||
                            previewLoaded != loaded) {
                          setSheetState(() {
                            previewCheckedUrl = url;
                            previewLoaded = loaded;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      firstSelectedProduct == null
                          ? 'No product selected yet'
                          : firstSelectedProduct.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w900, color: kGreen),
                    ),
                    Text(
                      customUrl.isEmpty
                          ? 'No custom image. Customer sees the compact '
                              'selected product image on the offer card.'
                          : directImageUrlError(customUrl) != null
                              ? 'Custom image link is not a direct image '
                                  'link, so the compact product image will '
                                  'show. Paste a link ending .jpg, .png '
                                  'or .webp.'
                              : previewCheckedUrl == customUrl &&
                                      previewLoaded == true
                                  ? 'Custom image loaded. Customer will '
                                      'see this custom image.'
                                  : previewCheckedUrl == customUrl &&
                                          previewLoaded == false
                                      ? 'Custom image could not load '
                                          '(blocked or broken link), so '
                                          'the compact product image will '
                                          'show in Customer app.'
                                      : 'Checking custom image...',
                      style: TextStyle(
                        color: customUrl.isNotEmpty &&
                                (directImageUrlError(customUrl) != null ||
                                    (previewCheckedUrl == customUrl &&
                                        previewLoaded == false))
                            ? Colors.red
                            : kMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (selectedProducts.length > 1)
                      Text(
                        '+${selectedProducts.length - 1} more '
                        'selected product(s)',
                        style:
                            const TextStyle(color: kMuted, fontSize: 12),
                      ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: customImageUrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Custom offer image URL (optional)',
                        hintText:
                            'Direct image link ending .jpg/.png/.webp, '
                            'or leave blank for product image',
                        helperText:
                            'Right-click image > Copy image address. '
                            'A webpage link will not show.',
                      ),
                      onChanged: (_) => setSheetState(() {
                        previewCheckedUrl = null;
                        previewLoaded = null;
                      }),
                      validator: (value) =>
                          directImageUrlError(value ?? ''),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextFormField(
                            controller: offerPrice,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Offer price A\$ (optional)',
                              helperText: 'Each selected product',
                            ),
                            validator: (value) {
                              final text = value?.trim() ?? '';
                              if (text.isEmpty) return null;
                              final parsed = double.tryParse(text);
                              return parsed == null || parsed < 0
                                  ? 'Enter a valid price'
                                  : null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: discountPercent,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Discount % (optional)',
                              helperText: 'Used if no offer price',
                            ),
                            validator: (value) {
                              final text = value?.trim() ?? '';
                              if (text.isEmpty) return null;
                              final parsed = double.tryParse(text);
                              return parsed == null ||
                                      parsed < 0 ||
                                      parsed > 100
                                  ? 'Enter 0 to 100'
                                  : null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Search product, category or barcode',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setSheetState(() => productQuery = value),
                    ),
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 116),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            for (final name in <String>[
                              'All',
                              ...store.allCategoryNames
                            ])
                          CategoryImageChip(
                            category: name,
                            emoji: store.categoryEmojiFor(name),
                            label: name == 'All'
                                ? 'All (${store.products.length})'
                                : '$name (${store.productCountForCategory(name)})'
                                    '${store.categoryByName(name)?.isActive == false ? ' (off)' : ''}',
                            selected: offerCategory == name,
                              onSelected: (_) =>
                                  setSheetState(() => offerCategory = name),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        offerCategory == 'All'
                            ? '${filteredProducts.length} product(s) - '
                                '${selectedProductIds.length} selected'
                            : '$offerCategory: ${filteredProducts.length} '
                                'product(s) - ${selectedProductIds.length} '
                                'selected (kept across categories)',
                        style: const TextStyle(color: kMuted, fontSize: 12),
                      ),
                    ),
                    if (selectedProducts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 104),
                        child: SingleChildScrollView(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              for (final product in selectedProducts)
                                InputChip(
                                  avatar:
                                      ProductThumb(product: product, size: 22),
                                  label: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 180),
                                    child: Text(
                                      product.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  onDeleted: () => setSheetState(() =>
                                      selectedProductIds.remove(product.id)),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Container(
                      height: 220,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE3D5B8)),
                      ),
                      child: store.products.isEmpty
                          ? const Center(
                              child: Text('No products loaded yet.'),
                            )
                          : filteredProducts.isEmpty
                              ? const Center(
                                  child: Text('No products match this category/search.'),
                                )
                              : ListView.builder(
                                  itemCount: filteredProducts.length > 40
                                      ? 40
                                      : filteredProducts.length,
                                  itemBuilder: (context, index) {
                                    final product = filteredProducts[index];
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 8),
                                      secondary:
                                          ProductThumb(product: product, size: 40),
                                      title: Text(
                                        product.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800),
                                      ),
                                      subtitle: Text(
                                        '${product.category} - ${product.unit} - '
                                        '${money(product.price)} - '
                                        'Cobblebank ${product.stockAt('cobblebank')} / '
                                        'Delahey ${product.stockAt('delahey')}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      value:
                                          selectedProductIds.contains(product.id),
                                      activeColor: kGreen,
                                      onChanged: (value) => setSheetState(() {
                                        if (value == true) {
                                          selectedProductIds.add(product.id);
                                        } else {
                                          selectedProductIds.remove(product.id);
                                        }
                                      }),
                                    );
                                  },
                                ),
                    ),
                    if (filteredProducts.length > 40)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Showing first 40 products. Search to narrow.',
                          style: TextStyle(color: kMuted, fontSize: 12),
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Offer active'),
                      value: active,
                      activeThumbColor: kGreen,
                      onChanged: (value) => setSheetState(() => active = value),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Runs at Cobblebank'),
                      value: atCobblebank,
                      activeColor: kGreen,
                      onChanged: (value) =>
                          setSheetState(() => atCobblebank = value ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Runs at Delahey'),
                      value: atDelahey,
                      activeColor: kGreen,
                      onChanged: (value) =>
                          setSheetState(() => atDelahey = value ?? false),
                    ),
                    if (!atCobblebank && !atDelahey)
                      const Text(
                        'Select at least one branch.',
                        style: TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      'Schedule (optional)',
                      style: TextStyle(
                          fontWeight: FontWeight.w900, color: kGreen),
                    ),
                    const Text(
                      'Set exact start and end date/time. Customer sees '
                      'the end time with a live countdown timer.',
                      style: TextStyle(color: kMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: startsAt ?? DateTime.now(),
                              firstDate: DateTime.now()
                                  .subtract(const Duration(days: 365)),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 365 * 2)),
                            );
                            if (picked != null) {
                              if (!context.mounted) return;
                              final time = await showTimePicker(
                                context: context,
                                initialTime: startsAt == null
                                    ? const TimeOfDay(hour: 9, minute: 0)
                                    : TimeOfDay.fromDateTime(startsAt!),
                              );
                              setSheetState(() {
                                startsAt = DateTime(
                                  picked.year,
                                  picked.month,
                                  picked.day,
                                  time?.hour ?? startsAt?.hour ?? 9,
                                  time?.minute ?? startsAt?.minute ?? 0,
                                );
                                scheduleError = null;
                              });
                            }
                          },
                          icon: const Icon(Icons.calendar_month_outlined,
                              size: 16),
                          label: Text(startsAt == null
                              ? 'Start date/time: none'
                              : 'Starts ${Offer.dateTimeLabel(startsAt!)}'),
                        ),
                        if (startsAt != null)
                          TextButton(
                            onPressed: () =>
                                setSheetState(() => startsAt = null),
                            child: const Text('Clear start'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: endsAt ??
                                  DateTime.now()
                                      .add(const Duration(days: 7)),
                              firstDate: DateTime.now()
                                  .subtract(const Duration(days: 365)),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 365 * 2)),
                            );
                            if (picked != null) {
                              if (!context.mounted) return;
                              final time = await showTimePicker(
                                context: context,
                                initialTime: endsAt == null ||
                                        (endsAt!.hour == 0 &&
                                            endsAt!.minute == 0)
                                    ? const TimeOfDay(hour: 23, minute: 59)
                                    : TimeOfDay.fromDateTime(endsAt!),
                              );
                              setSheetState(() {
                                endsAt = DateTime(
                                  picked.year,
                                  picked.month,
                                  picked.day,
                                  time?.hour ?? 23,
                                  time?.minute ?? 59,
                                );
                                scheduleError = null;
                              });
                            }
                          },
                          icon: const Icon(Icons.event_busy_outlined,
                              size: 16),
                          label: Text(endsAt == null
                              ? 'End date/time: none'
                              : 'Ends ${Offer.dateTimeLabel(endsAt!.hour == 0 && endsAt!.minute == 0 ? DateTime(endsAt!.year, endsAt!.month, endsAt!.day, 23, 59, 59) : endsAt!)}'),
                        ),
                        if (endsAt != null)
                          TextButton(
                            onPressed: () =>
                                setSheetState(() => endsAt = null),
                            child: const Text('Clear end'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OfferCountdown(
                      offer: Offer(
                        id: existing?.id ?? 'preview',
                        title: title.text,
                        detail: detail.text,
                        isActive: active,
                        startsAt: startsAt,
                        endsAt: endsAt,
                      ),
                    ),
                    if (scheduleError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          scheduleError!,
                          style: const TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          final effectiveEnd = endsAt == null
                              ? null
                              : endsAt!.hour == 0 && endsAt!.minute == 0
                                  ? DateTime(endsAt!.year, endsAt!.month,
                                      endsAt!.day, 23, 59, 59)
                                  : endsAt;
                          if (startsAt != null &&
                              effectiveEnd != null &&
                              !effectiveEnd.isAfter(startsAt!)) {
                            setSheetState(() => scheduleError =
                                'End date/time must be after start date/time.');
                            return;
                          }
                          if ((formKey.currentState?.validate() ?? false) &&
                              (atCobblebank || atDelahey)) {
                            Navigator.of(sheetContext).pop(true);
                          }
                        },
                        child: Text(isNew ? 'Add offer' : 'Save offer'),
                      ),
                    ),
                    ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (saved != true) return;
    final selectedProducts = store.products
        .where((product) => selectedProductIds.contains(product.id))
        .toList();
    final firstSelectedProduct =
        selectedProducts.isEmpty ? null : selectedProducts.first;
    final customUrl = customImageUrl.text.trim();
    final offer = Offer(
      id: existing?.id ?? 'offer-${DateTime.now().millisecondsSinceEpoch}',
      title: title.text.trim(),
      detail: detail.text.trim(),
      branchIds: <String>[
        if (atCobblebank) 'cobblebank',
        if (atDelahey) 'delahey',
      ],
      isActive: active,
      isSample: existing?.isSample ?? false,
      startsAt: startsAt,
      endsAt: endsAt,
      productIds: <String>[
        ...selectedProducts.map((product) => product.id),
        // Keep ids whose product was removed, so editing an old offer
        // does not silently lose its saved selection.
        ...selectedProductIds.where(
            (id) => !selectedProducts.any((product) => product.id == id)),
      ],
      productNames: <String>[
        ...selectedProducts.map((product) => product.name),
        if (existing != null)
          ...existing.productNames.where((name) =>
              !selectedProducts.any((product) => product.name == name) &&
              selectedProductIds.length > selectedProducts.length),
      ],
      imageUrl: customUrl.isNotEmpty
          ? customUrl
          : firstSelectedProduct?.imageUrl,
      customImageUrl: customUrl.isEmpty ? null : customUrl,
      imageAsset: firstSelectedProduct?.imageAsset,
      offerPrice: double.tryParse(offerPrice.text.trim()),
      discountPercent: double.tryParse(discountPercent.text.trim()),
    );
    final offerError = await store.saveOffer(offer, isNew: isNew);
    if (offerError != null && mounted) {
      _adminSnack('Offer NOT saved: $offerError');
    }
  }

  Future<void> _adjustPointsDialog(LoyaltyAccount account) async {
    final pointsController = TextEditingController();
    final reasonController = TextEditingController();
    var addPoints = true;
    var branchId = branchFilter == 'all' ? account.homeBranchId : branchFilter;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('Adjust points - ${account.name}'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${account.memberId} - ${account.pointsBalance} '
                      'points - ${account.tier(store.loyaltySettings)}'
                      '${account.isSample ? ' - SAMPLE' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      children: <Widget>[
                        ChoiceChip(
                          label: const Text('Add points'),
                          selected: addPoints,
                          onSelected: (_) =>
                              setDialogState(() => addPoints = true),
                        ),
                        ChoiceChip(
                          label: const Text('Remove points'),
                          selected: !addPoints,
                          onSelected: (_) =>
                              setDialogState(() => addPoints = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pointsController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Points',
                        hintText: 'Example: 100',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: reasonController,
                      decoration: const InputDecoration(
                        labelText: 'Reason (required)',
                        hintText: 'Example: Goodwill for delayed pickup',
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Branch',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: <Widget>[
                        for (final branch in kBranches)
                          ChoiceChip(
                            label: Text(branch.name),
                            selected: branchId == branch.id,
                            onSelected: (_) =>
                                setDialogState(() => branchId = branch.id),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Save adjustment'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final points = int.tryParse(pointsController.text.trim()) ?? 0;
    final message = await store.adjustLoyaltyPoints(
      account,
      addPoints ? points : -points,
      reason: reasonController.text,
      branchId: branchId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message ??
              'Points updated: ${account.name} now has '
                  '${account.pointsBalance} points.',
        ),
      ),
    );
  }

  Widget _loyaltySettingsCard() {
    final settings = store.loyaltySettings;
    final earnController =
        TextEditingController(text: '${settings.earnPointsPerDollar}');
    final redeemPointsController =
        TextEditingController(text: '${settings.redeemPoints}');
    final redeemValueController =
        TextEditingController(text: '${settings.redeemValue}');
    final minimumController =
        TextEditingController(text: '${settings.minimumRedeemPoints}');
    final maximumController =
        TextEditingController(text: '${settings.maximumRedeemPercent}');
    Widget numberField(String label, TextEditingController controller) {
      return Expanded(
        child: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Loyalty settings',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: kGreen,
                      fontSize: 16,
                    ),
                  ),
                ),
                Switch(
                  value: settings.isEnabled,
                  activeThumbColor: kGreen,
                  onChanged: (value) {
                    settings.isEnabled = value;
                    store.saveLoyaltySettings();
                  },
                ),
              ],
            ),
            const Text(
              'Earn on completed pickup only. Redeem in whole blocks '
              'at cart/checkout.',
              style: TextStyle(color: kMuted),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                numberField('Earn points per A\$1', earnController),
                const SizedBox(width: 12),
                numberField('Minimum redeem points', minimumController),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                numberField('Redeem points block', redeemPointsController),
                const SizedBox(width: 12),
                numberField('Block value A\$', redeemValueController),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                numberField('Max % of cart', maximumController),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Tiers: Bronze, Silver 500 lifetime, '
                    'Gold 1500 lifetime points.',
                    style: TextStyle(color: kMuted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                settings.earnPointsPerDollar =
                    double.tryParse(earnController.text.trim()) ??
                        settings.earnPointsPerDollar;
                settings.redeemPoints =
                    int.tryParse(redeemPointsController.text.trim()) ??
                        settings.redeemPoints;
                settings.redeemValue =
                    double.tryParse(redeemValueController.text.trim()) ??
                        settings.redeemValue;
                settings.minimumRedeemPoints =
                    int.tryParse(minimumController.text.trim()) ??
                        settings.minimumRedeemPoints;
                settings.maximumRedeemPercent =
                    int.tryParse(maximumController.text.trim()) ??
                        settings.maximumRedeemPercent;
                store.saveLoyaltySettings();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Loyalty settings saved.')),
                );
              },
              icon: const Icon(Icons.save),
              label: const Text('Save loyalty settings'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loyaltyPage() {
    final query = loyaltySearch.trim().toLowerCase();
    final members = _branchLoyaltyAccounts.where((account) {
      if (query.isEmpty) return true;
      return account.name.toLowerCase().contains(query) ||
          account.memberId.toLowerCase().contains(query) ||
          account.phone.contains(query) ||
          account.email.toLowerCase().contains(query);
    }).toList();
    members.sort((a, b) {
      if (loyaltyDetail == 'points') {
        final byPoints = b.pointsBalance.compareTo(a.pointsBalance);
        if (byPoints != 0) return byPoints;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    final transactions = store
        .loyaltyTransactionsFor(branchFilter)
        .where((tx) {
          if (loyaltyDetail == 'earn' && tx.type != 'earn') return false;
          if (loyaltyDetail == 'redeem' && tx.type != 'redeem') {
            return false;
          }
          if (query.isEmpty) return true;
          return tx.memberId.toLowerCase().contains(query) ||
              tx.typeLabel.toLowerCase().contains(query) ||
              tx.reason.toLowerCase().contains(query) ||
              tx.branchName.toLowerCase().contains(query) ||
              (tx.orderId ?? '').toLowerCase().contains(query);
        })
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final branchLabel =
        branchFilter == 'all' ? 'both branches' : branchById(branchFilter).name;
    final detailTitle = switch (loyaltyDetail) {
      'points' => 'Points outstanding detail',
      'earn' => 'Points earned detail',
      'redeem' => 'Points redeemed detail',
      _ => 'Loyalty members',
    };
    final detailSubtitle = switch (loyaltyDetail) {
      'points' =>
        'Highest member balances first for $branchLabel. '
            'Points history follows the same branch filter.',
      'earn' =>
        'Earned-points transactions for $branchLabel, newest first.',
      'redeem' =>
        'Redeemed-points transactions for $branchLabel, newest first.',
      _ =>
        'Members for $branchLabel. Members earn on completed pickup '
            'orders and redeem at cart/checkout.',
    };
    return ListView(
      controller: loyaltyScrollController,
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          detailTitle,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: kGreen,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          detailSubtitle,
          style: const TextStyle(color: kMuted),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final option in const <(String, String)>[
              ('members', 'Members'),
              ('points', 'Points outstanding'),
              ('earn', 'Points earned'),
              ('redeem', 'Points redeemed'),
            ])
              ChoiceChip(
                label: Text(option.$2),
                selected: loyaltyDetail == option.$1,
                onSelected: (_) => _openLoyaltyDetail(option.$1),
              ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width >= 900 ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          mainAxisExtent: 64,
          children: <Widget>[
            _statCard(
              'Members',
              '${_branchLoyaltyAccounts.length}',
              Icons.card_membership,
              selected: loyaltyDetail == 'members',
              onTap: () => _openLoyaltyDetail('members'),
            ),
            _statCard(
              'Points outstanding',
              '${_branchLoyaltyPointsOutstanding}',
              Icons.stars,
              selected: loyaltyDetail == 'points',
              onTap: () => _openLoyaltyDetail('points'),
            ),
            _statCard(
              'Points earned (${branchFilter == 'all' ? 'both branches' : branchById(branchFilter).name})',
              '${store.loyaltyPointsForBranch(branchFilter, 'earn')}',
              Icons.trending_up,
              selected: loyaltyDetail == 'earn',
              onTap: () => _openLoyaltyDetail('earn'),
            ),
            _statCard(
              'Points redeemed (${branchFilter == 'all' ? 'both branches' : branchById(branchFilter).name})',
              '${store.loyaltyPointsForBranch(branchFilter, 'redeem')}',
              Icons.local_offer,
              selected: loyaltyDetail == 'redeem',
              onTap: () => _openLoyaltyDetail('redeem'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const SizedBox(height: 4),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => loyaltySearch = value),
          decoration: InputDecoration(
            hintText: loyaltyDetail == 'earn' || loyaltyDetail == 'redeem'
                ? 'Search member ID, reason, branch or order...'
                : 'Search name, member ID, phone or email...',
            prefixIcon: const Icon(Icons.search, color: kGreen),
            isDense: true,
          ),
        ),
        if (loyaltyDetail == 'earn' || loyaltyDetail == 'redeem') ...<Widget>[
        SectionTitle(
          key: loyaltyHistoryKey,
          title: loyaltyDetail == 'earn'
              ? 'Earned points transactions - $branchLabel (${transactions.length})'
              : loyaltyDetail == 'redeem'
                  ? 'Redeemed points transactions - $branchLabel (${transactions.length})'
                  : 'Recent points history - $branchLabel',
        ),
        if (transactions.isEmpty)
          Card(
            child: ListTile(
              leading: Icon(Icons.history, color: kGold),
              title: Text(
                loyaltyDetail == 'earn'
                    ? 'No earned-points transactions for $branchLabel'
                    : loyaltyDetail == 'redeem'
                        ? 'No redeemed-points transactions for $branchLabel'
                        : 'No points history for $branchLabel',
              ),
            ),
          )
        else
          for (final tx in transactions.take(loyaltyDetail == 'earn' || loyaltyDetail == 'redeem' ? 100 : 30))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: Icon(
                    tx.points >= 0 ? Icons.add_circle : Icons.remove_circle,
                    color: tx.points >= 0
                        ? kGreen
                        : const Color(0xFFB3261E),
                  ),
                  title: Text(
                    '${tx.typeLabel} ${tx.points > 0 ? '+' : ''}'
                    '${tx.points} - ${tx.memberId} - ${tx.branchName}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${tx.reason}\n'
                    '${DateFormat('d MMM yyyy h:mm a').format(tx.createdAt)}'
                    ' - Balance ${tx.balanceAfter}'
                    '${tx.isSample ? ' - sample' : ''}',
                  ),
                  isThreeLine: true,
                ),
              ),
            ),
        SectionTitle(
          key: loyaltyMembersKey,
          title: loyaltyDetail == 'points'
              ? 'Members by points balance - $branchLabel'
              : 'Members - $branchLabel (${members.length})',
        ),
        const SizedBox(height: 12),
        if (members.isEmpty)
          Card(
            child: ListTile(
              leading: Icon(Icons.card_membership, color: kGold),
              title: Text('No loyalty members found for $branchLabel'),
              subtitle: Text(
                'Members appear after customer sign-in, or add sample '
                'data from Dashboard to check this page.',
              ),
            ),
          )
        else
          for (final account in members)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: kGreen,
                    child: Text(
                      account.tier(store.loyaltySettings).substring(0, 1),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  title: Text(
                    '${account.name}'
                    '${account.isSample ? ' - SAMPLE' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  subtitle: Text(
                    '${account.memberId} - '
                    '${account.tier(store.loyaltySettings)} - '
                    'Home ${branchById(account.homeBranchId).name}\n'
                    '${account.phone} ${account.email}\n'
                    'Lifetime ${account.lifetimePoints} points',
                  ),
                  isThreeLine: true,
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        '${account.pointsBalance} pts',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                          fontSize: 16,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _adjustPointsDialog(account),
                        child: const Text('Adjust'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ] else ...<Widget>[
        SectionTitle(
          key: loyaltyMembersKey,
          title: loyaltyDetail == 'points'
              ? 'Members by points balance - $branchLabel'
              : 'Members - $branchLabel (${members.length})',
        ),
        const SizedBox(height: 12),
        if (members.isEmpty)
          Card(
            child: ListTile(
              leading: Icon(Icons.card_membership, color: kGold),
              title: Text('No loyalty members found for $branchLabel'),
              subtitle: Text(
                'Members appear after customer sign-in, or add sample '
                'data from Dashboard to check this page.',
              ),
            ),
          )
        else
          for (final account in members)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: kGreen,
                    child: Text(
                      account.tier(store.loyaltySettings).substring(0, 1),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  title: Text(
                    '${account.name}'
                    '${account.isSample ? ' - SAMPLE' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  subtitle: Text(
                    '${account.memberId} - '
                    '${account.tier(store.loyaltySettings)} - '
                    'Home ${branchById(account.homeBranchId).name}\n'
                    '${account.phone} ${account.email}\n'
                    'Lifetime ${account.lifetimePoints} points',
                  ),
                  isThreeLine: true,
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        '${account.pointsBalance} pts',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                          fontSize: 16,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _adjustPointsDialog(account),
                        child: const Text('Adjust'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        SectionTitle(
          key: loyaltyHistoryKey,
          title: loyaltyDetail == 'earn'
              ? 'Earned points transactions - $branchLabel (${transactions.length})'
              : loyaltyDetail == 'redeem'
                  ? 'Redeemed points transactions - $branchLabel (${transactions.length})'
                  : 'Recent points history - $branchLabel',
        ),
        if (transactions.isEmpty)
          Card(
            child: ListTile(
              leading: Icon(Icons.history, color: kGold),
              title: Text(
                loyaltyDetail == 'earn'
                    ? 'No earned-points transactions for $branchLabel'
                    : loyaltyDetail == 'redeem'
                        ? 'No redeemed-points transactions for $branchLabel'
                        : 'No points history for $branchLabel',
              ),
            ),
          )
        else
          for (final tx in transactions.take(loyaltyDetail == 'earn' || loyaltyDetail == 'redeem' ? 100 : 30))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: Icon(
                    tx.points >= 0 ? Icons.add_circle : Icons.remove_circle,
                    color: tx.points >= 0
                        ? kGreen
                        : const Color(0xFFB3261E),
                  ),
                  title: Text(
                    '${tx.typeLabel} ${tx.points > 0 ? '+' : ''}'
                    '${tx.points} - ${tx.memberId} - ${tx.branchName}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    '${tx.reason}\n'
                    '${DateFormat('d MMM yyyy h:mm a').format(tx.createdAt)}'
                    ' - Balance ${tx.balanceAfter}'
                    '${tx.isSample ? ' - sample' : ''}',
                  ),
                  isThreeLine: true,
                ),
              ),
            ),
        ],
        const SizedBox(height: 16),
        _loyaltySettingsCard(),
        _parityAdminSection(),
      ],
    );
  }



  void _adminSnack(String m)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(m),duration:Duration(seconds:m.contains('NOT saved')||m.contains('permission')?12:4)));
  Future<List<String>?> _parityDialog(String title, List<String> labels) async {
    final controllers=labels.map((_)=>TextEditingController()).toList();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:<Widget>[for(int i=0;i<labels.length;i++) Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:controllers[i],decoration:InputDecoration(labelText:labels[i])))] )),actions:<Widget>[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))]));
    if(ok!=true) return null; return controllers.map((c)=>c.text.trim()).toList();
  }
  Widget _parityAdminSection() {
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
      const SectionTitle(title:'Gift cards, promos, referral, notifications, reviews'),
      Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[
        Text('Gift cards: ${store.giftCards.length} - outstanding ${money(store.giftCardOutstanding)}',style:const TextStyle(fontWeight:FontWeight.w900,color:kGreen)),
        const Text('Stripe gift-card buy is TEST simulation until server verifies payment. Admin-created cards can be claimed in Customer Profile.',style:TextStyle(color:kMuted,fontSize:12.5)),
        Wrap(spacing:8,children:<Widget>[
          FilledButton.icon(onPressed:() async {final v=await _parityDialog('Create gift card',['Amount A\$','Recipient name','Branch both/cobblebank/delahey']); if(v==null) return; final amt=double.tryParse(v[0])??0; if(amt<=0){_adminSnack('Enter amount');return;} final code='KFGIFT${DateTime.now().millisecondsSinceEpoch%100000000}'; final giftError=await store.saveGiftCard(GiftCard(code:code,initialAmount:amt,balance:amt,recipientName:v[1],branchId:v[2].isEmpty?'both':v[2],history:<String>['Created by Admin'])); _adminSnack(giftError ?? 'Gift card $code created - Customer can claim it in Profile');},icon:const Icon(Icons.add),label:const Text('Create gift card')),
          OutlinedButton.icon(onPressed:() async {final v=await _parityDialog('Create promo code',['Code customer types e.g. KICKSTART101 (spaces removed)','Title shown to customer','Percent off','Amount off A\$','Minimum spend','Branch both/cobblebank/delahey','Expiry days (blank = 365)']); if(v==null||v[0].isEmpty) return; final expiryDays=int.tryParse(v[6])??365; if(expiryDays<=0){_adminSnack('Expiry days must be greater than zero');return;} final promoError=await store.savePromo(PromoCode(code:normalizePromoCode(v[0]),title:v[1].isEmpty?normalizePromoCode(v[0]):v[1],percentOff:double.tryParse(v[2])??0,amountOff:double.tryParse(v[3])??0,minimumSpend:double.tryParse(v[4])??0,branchId:v[5].isEmpty?'both':v[5].trim().toLowerCase(),expiresAt:DateTime.now().add(Duration(days:expiryDays)))); _adminSnack(promoError ?? 'Promo ${normalizePromoCode(v[0])} saved - Customer Home and Profile notified');},icon:const Icon(Icons.local_offer),label:const Text('Create promo')),
          OutlinedButton.icon(onPressed:() async {final v=await _parityDialog('Send notification / offer',['Title','Message','Branch both/cobblebank/delahey']); if(v==null||v[0].isEmpty) return; final notifError=await store.saveNotification(AppNotification(id:'notif-${DateTime.now().millisecondsSinceEpoch}',title:v[0],body:v[1],branchId:v[2].isEmpty?'both':v[2])); _adminSnack(notifError ?? 'Notification published to Customer app');},icon:const Icon(Icons.notifications),label:const Text('Notification')),
        ]),
        const SizedBox(height:8),
        const Text('Creating or enabling a promo sends an in-app promotion notification to Customer Home and Profile. Live sync appears immediately; if a save fails, the switch moves back and the error shows here.',style:TextStyle(color:kMuted,fontSize:12.5)),
        if(store.promoSaveError!=null) Padding(padding:const EdgeInsets.only(top:8),child:Container(width:double.infinity,padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xFFFDECEA),borderRadius:BorderRadius.circular(10),border:Border.all(color:Colors.red.shade300)),child:Text(store.promoSaveError!,style:TextStyle(color:Colors.red.shade900,fontWeight:FontWeight.w700,fontSize:12.5)))),
        if(store.hasUnpublishedDefaultPromos) Padding(padding:const EdgeInsets.only(top:8),child:Container(width:double.infinity,padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xFFFFF4E0),borderRadius:BorderRadius.circular(10),border:Border.all(color:kGold)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:<Widget>[Text('${store.missingDefaultPromos.map((p)=>p.code).join(' + ')} not in Firestore yet - Customer cannot use ${store.missingDefaultPromos.length==1?'it':'them'} until published.',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:12.5)),const SizedBox(height:6),FilledButton.icon(onPressed:() async {final e=await store.publishDefaultPromos(notifyCustomers:true);_adminSnack(e ?? 'Default promos published - Customer Home and Profile notified');},icon:const Icon(Icons.publish),label:const Text('Publish defaults to Customer'))]))),
        for(final promo in store.missingDefaultPromos) ListTile(dense:true,leading:const Icon(Icons.local_offer_outlined,color:kGold),title:Text('Code: ${promo.code} - ${promo.title}'),subtitle:Text('${promo.label} - min ${money(promo.minimumSpend)} - not published yet'),trailing:Switch(value:promo.isActive,onChanged:(v) async {promo.isActive=v;final e=await store.savePromo(promo);_adminSnack(e ?? '${promo.code} published to Firestore - ${v?'live and Customer notified':'hidden'} in Customer');})),
        for(final c in store.giftCards.take(20)) ListTile(dense:true,leading:const Icon(Icons.card_giftcard,color:kGold),title:Text('${c.code} - ${money(c.balance)} / ${money(c.initialAmount)}'),subtitle:Text('${c.ownerEmail.isEmpty?'Unclaimed':c.ownerEmail} - ${c.branchId} - ${c.paymentStatus}'),trailing:Switch(value:c.isActive,onChanged:(v) async {final old=c.isActive;c.isActive=v;final e=await store.saveGiftCard(c);if(e!=null){c.isActive=old;_adminSnack(e);}else{_adminSnack(v?'Gift card enabled in Customer':'Gift card disabled in Customer');}})),
        const Divider(),
        for(final promo in store.promoCodes) ListTile(dense:true,leading:const Icon(Icons.local_offer,color:kGold),title:Text('Code: ${normalizePromoCode(promo.code)} - ${promo.title}'),subtitle:Text('${promo.label} - min ${money(promo.minimumSpend)} - ${promo.branchId=='both'?'Cobblebank and Delahey':branchById(promo.branchId).name} - expires ${promo.expiresAt.day}/${promo.expiresAt.month}/${promo.expiresAt.year} - used ${promo.usedCount}'),trailing:Switch(value:promo.isActive,onChanged:(v) async {final old=promo.isActive;promo.isActive=v;final e=await store.savePromo(promo);if(e!=null){promo.isActive=old;_adminSnack(e);}else{_adminSnack(v?'${promo.code} now live - Customer Home and Profile notified':'${promo.code} hidden in Customer');}})),
        const Divider(),
        Text('Referrals pending: ${store.referrals.where((r)=>r.status=='pending').length}',style:const TextStyle(fontWeight:FontWeight.w900,color:kGreen)),
        for(final r in store.referrals.take(20)) ListTile(dense:true,leading:const Icon(Icons.people,color:kGold),title:Text('${r.referrerCode} -> ${r.friendEmail.isEmpty?r.friendId:r.friendEmail}'),subtitle:Text('${r.status} - friend ${r.friendPoints} pts, referrer ${r.referrerPoints} pts'),trailing:r.status=='pending'?FilledButton(onPressed:() async=>_adminSnack(await store.approveReferral(r)),child:const Text('Approve')):null),
        const Divider(),
        Text('Reviews: ${store.reviews.length}',style:const TextStyle(fontWeight:FontWeight.w900,color:kGreen)),
        for(final r in store.reviews.take(20)) ListTile(dense:true,leading:const Icon(Icons.star,color:kGold),title:Text('${r.rating} stars - ${r.customerName} - ${branchById(r.branchId).name}'),subtitle:Text('${r.text}${r.adminReply.isEmpty?'':'\nReply: ${r.adminReply}'}'),trailing:Wrap(children:<Widget>[IconButton(tooltip:r.status=='approved'?'Hide':'Approve',onPressed:() async {final old=r.status;r.status=r.status=='approved'?'hidden':'approved';final e=await store.saveReview(r);if(e!=null){r.status=old;_adminSnack(e);}},icon:Icon(r.status=='approved'?Icons.visibility_off:Icons.visibility)),IconButton(tooltip:'Reply',onPressed:() async {final v=await _parityDialog('Reply to review',['Reply']); if(v!=null){final old=r.adminReply;r.adminReply=v[0];final e=await store.saveReview(r);if(e!=null){r.adminReply=old;_adminSnack(e);}}},icon:const Icon(Icons.reply))])),
        for(final n in store.notifications.take(10)) ListTile(dense:true,leading:const Icon(Icons.notifications,color:kGold),title:Text(n.title),subtitle:Text('${n.body} - ${n.branchId}'),trailing:Switch(value:n.isActive,onChanged:(v) async {final old=n.isActive;n.isActive=v;final e=await store.saveNotification(n);if(e!=null){n.isActive=old;_adminSnack(e);}})),
      ]))),
    ]);
  }
  Widget _accountDetailRow(IconData icon, String label, String value,
      {VoidCallback? onCopy}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 19, color: kGold),
          const SizedBox(width: 10),
          SizedBox(
            width: 112,
            child: Text(label,
                style: const TextStyle(
                    color: kMuted, fontWeight: FontWeight.w700)),
          ),
          Expanded(
            child: Text(value.isEmpty ? '-' : value,
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          if (onCopy != null)
            IconButton(
              tooltip: 'Copy UID',
              visualDensity: VisualDensity.compact,
              onPressed: onCopy,
              icon: const Icon(Icons.copy, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _accountCard() {
    final user = store.user;
    final name = store.accountName;
    final photo = user?.photoURL;
    final uid = user?.uid ?? '';
    final maskedUid = uid.length > 10
        ? '${uid.substring(0, 6)}...${uid.substring(uid.length - 4)}'
        : uid;
    final role = store.effectiveRoleLabel;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Signed-in account',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: kGreen)),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                AccountAvatar(
                  photoUrl: photo,
                  initial: name.isEmpty ? 'K' : name,
                  radius: 30,
                  backgroundColor: kGreen,
                  foregroundColor: Colors.white,
                  fontSize: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(name,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w900)),
                      Text(store.accountEmail,
                          style: const TextStyle(color: kMuted)),
                    ],
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.verified_user, size: 17),
                  label: Text(role),
                ),
              ],
            ),
            const Divider(height: 24),
            _accountDetailRow(Icons.person_outline, 'Name', name),
            _accountDetailRow(Icons.email_outlined, 'Email', store.accountEmail),
            _accountDetailRow(Icons.badge_outlined, 'Role', role),
            _accountDetailRow(
                Icons.login_outlined, 'Provider', store.accountProvider),
            _accountDetailRow(Icons.storefront_outlined, 'Branch access',
                store.accountBranchAccess),
            _accountDetailRow(
                Icons.check_circle_outline,
                'Status',
                store.enteredSampleMode
                    ? 'Sample mode'
                    : store.staffActive == false
                        ? 'Inactive'
                        : 'Active'),
            if (uid.isNotEmpty)
              _accountDetailRow(Icons.fingerprint, 'UID', maskedUid,
                  onCopy: () async {
                await Clipboard.setData(ClipboardData(text: uid));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('UID copied.')),
                );
              }),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: store.clearTrustedTerminal,
              icon: const Icon(Icons.lock_reset_outlined),
              label: const Text(
                  'Clear trusted terminal and sign out Manager'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsPage() {
    final branch = branchById(settingsBranchId);
    final settings = store.settingsFor(settingsBranchId);
    final announcement =
        TextEditingController(text: settings.announcement);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _accountCard(),
        const SizedBox(height: 16),
        const Text(
          'Store settings',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: kGreen,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Edit one branch at a time. Saving writes only that branch '
          'settings document.',
          style: TextStyle(color: kMuted),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: <Widget>[
            for (final item in kBranches)
              ChoiceChip(
                label: Text(item.name),
                selected: settingsBranchId == item.id,
                onSelected: (_) =>
                    setState(() => settingsBranchId = item.id),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '${branch.name} - ${branch.address} - ${branch.phone}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: <Widget>[
              SwitchListTile(
                title: const Text('Store open'),
                subtitle: const Text(
                  'Off closes ordering even inside opening hours.',
                ),
                value: settings.isOpen,
                activeThumbColor: kGreen,
                onChanged: (value) {
                  settings.isOpen = value;
                  store.saveSettings(settingsBranchId);
                },
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('Opening hours'),
                subtitle: Text(
                  '${settings.openHour}:00 - ${settings.closeHour}:00 daily',
                ),
                trailing: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('10 am - 9 pm'),
                      selected:
                          settings.openHour == 10 && settings.closeHour == 21,
                      onSelected: (_) {
                        settings.openHour = 10;
                        settings.closeHour = 21;
                        store.saveSettings(settingsBranchId);
                      },
                    ),
                    ChoiceChip(
                      label: const Text('9 am - 9 pm'),
                      selected:
                          settings.openHour == 9 && settings.closeHour == 21,
                      onSelected: (_) {
                        settings.openHour = 9;
                        settings.closeHour = 21;
                        store.saveSettings(settingsBranchId);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('Pickup preparation time'),
                subtitle: Text('${settings.prepMinutes} minutes'),
                trailing: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    for (final minutes in <int>[15, 30, 45, 60])
                      ChoiceChip(
                        label: Text('$minutes min'),
                        selected: settings.prepMinutes == minutes,
                        onSelected: (_) {
                          settings.prepMinutes = minutes;
                          store.saveSettings(settingsBranchId);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Customer announcement',
                  style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: announcement,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: 'Example: Fresh paneer arrived today',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    settings.announcement = announcement.text.trim();
                    store.saveSettings(settingsBranchId);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Settings saved.')),
                    );
                  },
                  child: const Text('Save announcement'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const AdminColorIcon(
              emoji: '👥',
              colors: <Color>[Color(0xFF93C5FD), Color(0xFF2563EB)],
              compact: true,
            ),
            title: const Text(
              'Staff accounts',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            subtitle: const Text(
              'Super Admin/Manager create staff email accounts, role, '
              'branch, active status, trusted terminal and PIN unlock.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => StaffManagementPage(store: store),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.category_outlined, color: kGreen),
            title: const Text(
              'Categories',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            subtitle: const Text(
              'Add, edit or disable product categories. New '
              'categories appear in Add/Edit product and Customer chips.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openCategories,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const AdminColorIcon(
              emoji: '🧭',
              colors: <Color>[Color(0xFF5EEAD4), Color(0xFF0F766E)],
              compact: true,
            ),
            title: const Text(
              'Operations',
              style: TextStyle(fontWeight: FontWeight.w900, color: kGreen),
            ),
            subtitle: const Text(
              'Expiry batches, suppliers and purchase orders, reorder '
              'CSV, price history, staff roles and audit log, GST '
              'export, back-in-stock requests.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => OperationsPage(store: store),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Payments: Stripe test card, pay at counter, Zeller, '
              'EFTPOS, Square, cash and bank transfer are managed '
              'on the Payments tab. Live Stripe and automatic '
              'terminal sending need merchant/server setup. '
              'Delivery is not enabled until the owner confirms it.',
              style: TextStyle(color: kMuted),
            ),
          ),
        ),
      ],
    );
  }
}


/// Continuous camera scan-to-pick sheet. Each accepted scan adds
/// one unit; wrong/unknown items show the warning in the sheet and
/// the camera keeps running for the next unit.
class _PickingCameraSheet extends StatefulWidget {
  const _PickingCameraSheet({
    required this.orderCode,
    required this.onCode,
    this.title,
    this.subtitle,
  });

  final String orderCode;
  final String Function(String code) onCode;
  final String? title;
  final String? subtitle;

  @override
  State<_PickingCameraSheet> createState() =>
      _PickingCameraSheetState();
}

class _PickingCameraSheetState extends State<_PickingCameraSheet> {
  final MobileScannerController _controller =
      MobileScannerController();
  String? _message;
  bool _ok = true;
  String? _lastCode;
  DateTime? _lastAt;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detect(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null || value.trim().isEmpty) continue;
      final now = DateTime.now();
      // Same code held in view must not count many times; move it
      // away and back (or wait) to scan the next identical unit.
      if (_lastCode == value.trim() &&
          _lastAt != null &&
          now.difference(_lastAt!) <
              const Duration(milliseconds: 1600)) {
        return;
      }
      _lastCode = value.trim();
      _lastAt = now;
      final message = widget.onCode(value);
      if (!mounted) return;
      setState(() {
        _message = message;
        _ok = message.startsWith('Picked') ||
              message.startsWith('Verified');
      });
      break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            widget.title ?? 'Scan to pick - ${widget.orderCode}',
            style: const TextStyle(
              color: kGreen,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.subtitle ??
                'Scan each unit once. Wrong items warn and do not count.',
            style: const TextStyle(color: kMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 300,
              child: MobileScanner(
                controller: _controller,
                onDetect: _detect,
              ),
            ),
          ),
          if (_message != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: _ok
                    ? const Color(0xFFDDF3E4)
                    : const Color(0xFFFCE4E4),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                _message!,
                style: TextStyle(
                  color: _ok
                      ? const Color(0xFF166534)
                      : const Color(0xFF991B1B),
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done scanning'),
          ),
        ],
      ),
    );
  }
}
