// Payment configuration placeholders (v9 auth + payments).
//
// SECURITY RULES:
// - The Stripe SECRET key (sk_...) must NEVER be put in this app,
//   in Firestore client documents, or sent in chat. It belongs only
//   on the payment server / Cloud Functions environment.
// - Only the Stripe PUBLISHABLE key (pk_test_... / pk_live_...) may
//   be placed here, and only after the client Stripe account exists.
// - Until the server endpoint below is deployed, Stripe checkout in
//   the Customer app runs in clearly labelled TEST MODE simulation:
//   test card 4242 4242 4242 4242 approves, 4000 0000 0000 0002
//   declines. No real card is charged and no card number is stored.
// - Saved cards later must use Stripe Customer + SetupIntent on the
//   server; card numbers/CVC are never stored in the app/Firestore.

/// Stripe publishable key placeholder. Replace with pk_test_... from
/// the client Stripe account for test mode. Empty = not configured.
const String kStripePublishableKey = '';

/// Payment server base URL placeholder, e.g.
/// https://asia-southeast1-<project>.cloudfunctions.net or the
/// hosted Node server URL. Endpoints the server must provide:
///   POST /create-payment-intent  {amountCents, currency, orderId,
///        branchId, customerEmail} -> {clientSecret, paymentIntentId}
///   POST /create-setup-intent    (saved cards, signed-in customer)
///   POST /admin/refunds          (manager only, Stripe refund)
///   POST /stripe-webhook         (payment_intent.succeeded/failed,
///        charge.refunded -> update orders paymentStatus)
/// The server verifies the Firebase ID token, creates the
/// PaymentIntent with the secret key, and confirms payment by
/// webhook before an order is marked paid.
const String kPaymentServerBaseUrl = '';

/// True while Stripe is test-mode simulation / test keys only.
const bool kStripeTestMode = true;

bool get stripeConfigured =>
    kStripePublishableKey.isNotEmpty && kPaymentServerBaseUrl.isNotEmpty;

String get stripeStatusLabel => stripeConfigured
    ? (kStripeTestMode ? 'Stripe test mode connected' : 'Stripe connected')
    : 'Stripe setup pending - test mode simulation only';
