// Kisaan Foods Stripe configuration (TEST mode only).
//
// SECURITY RULES:
// - The Stripe SECRET key (sk_test_...) lives only in Vercel project
//   delhinights-payments as KISAAN_STRIPE_... variables. Never in this app,
//   Firestore, Git or chat.
// - Customer checkout uses Stripe hosted Checkout through the payment
//   server, so card numbers never touch the Flutter app or Firestore.
// - AU domestic test Visa: 4000 0003 6000 0006, any future expiry/CVC.

/// One multi-tenant payment server on Vercel; Kisaan tenant routes
/// under /kisaan, Delhi under /delhi. Endpoints:
///   GET  /config
///   POST /create-checkout-session
///   GET  /checkout-session/:id
///   GET  /admin/payments          (manager only)
///   POST /admin/refunds           (manager only)
///   POST /webhook                 (Stripe signature verified)
const String kPaymentServerBaseUrl =
    'https://delhinights-payments.vercel.app/kisaan';

/// True while Stripe is test keys only. The server rejects live keys.
const bool kStripeTestMode = true;

bool get stripeConfigured => kPaymentServerBaseUrl.isNotEmpty;

String get stripeStatusLabel =>
    'Real Stripe test checkout via secure Stripe page';
