# Kisaan Foods - Admin App

Flutter Admin app for Kisaan Foods, a client's grocery business
with TWO branches (confirmed by Ramesh 2026-12-21):

| Branch | Address | Hours | Phone |
|---|---|---|---|
| Cobblebank (default) | 5/223 Bridge Road, Cobblebank VIC 3338 | 9am-9pm daily | 0468 431 127 |
| Delahey | Shop 1/350 Taylors Rd, Delahey VIC 3037 | 10am-9pm daily | (03) 7300 6703 |

Branch facts are search/social-derived and still owner-to-confirm.
Indian, Pakistani, Fiji and Sri Lankan products. See
`EXTRACTED_DATA.md` in this repo for extracted products/sources.
Companion Customer app: repo `rpgramesh/SRM_Groceries_CustomerApp`.
Package / bundle ID: `com.kisaanfoods.admin` (different from
Customer, so both apps can install on the same phone).

GitHub repo: `rpgramesh/SRM_Groceries_AdminApp` (v8, 1.7.0+8). Changes are checked
in to GitHub by Muse; Ramesh pulls on his Mac.

## Run (sample mode, no Firebase needed)

```bash
flutter pub get
flutter run -d chrome --web-port 7361
```

Opens immediately in sample/local mode: dashboard, All/Cobblebank/
Delahey branch filter, order packing flow, products with branch
availability and per-branch stock, offers, per-branch store
settings. Prices/stock are labelled SAMPLE values. Sample Admin
entry is prototype-only and not secure; with Firebase configured,
Admin requires Google sign-in plus a staff role. In sample mode
Admin and Customer do not share live data yet.

## Firebase

`lib/firebase_options.dart` is a placeholder with
`kFirebaseConfigured = false`. A NEW client-owned Firebase project
is required before live shared data. Never reuse the Delhi Nights
Firebase project, its config files, keys, keystores or assets.
Never commit `.env`, `key.properties`, keystores or service-account
keys. Shared contract with Customer: `products`, `orders`,
`offers`, `store_settings/cobblebank`, `store_settings/delahey`,
`staff/{uid}`; one identical merged `firestore.rules` in both apps.

## Assets note

Exact logo supplied by Ramesh 2026-12-21 belongs at
`assets/images/kisaan_logo.png`. Binary files (37: logo + launcher/web/iOS /macOS/Windows icons)
cannot be pushed by the GitHub connector (UTF-8 text only) and still
need a separate binary upload; until then a clone alone will miss
logo/icons and will not build/run cleanly.

## Stock maintenance (v3)

Stock tab: total units / low stock / out of stock summary per branch
filter, search, All/Low/Out filters, Cobblebank + Delahey stock with
In/Low/Out chips per product, quick -/+ adjust and Set stock dialog
(quantity + reason: Stock received, Correction, Damaged or expired,
Manual), never below zero. Recent stock movements list below
(Firestore `stock_movements`, staff read/create only, no customer
access, no edit/delete; labelled sample entries in sample mode).
Completing an order auto-deducts branch stock once only
(`stockDeducted` flag); Cancel + restock on a completed order puts
back exactly what was deducted. Short stock deducts to zero with a
shortfall note on the movement.

## Bill scan + barcode scan import (v4)

Admin Stock tab has **Import bill** and **Scan barcode** buttons.

**Bill import:** choose stock destination branch (Cobblebank or
Delahey) first. On Android/iOS, Scan bill photo / Bill from gallery
reads the supplier bill with on-device ML Kit OCR. **On web/Chrome
photo OCR is not available** (ML Kit is mobile-only; the OCR code is
isolated behind conditional imports so the web build does not
break) - paste the bill text instead, or tap Load sample bill to
test. Parser handles lines like `24 x Maggi ... @ 0.85 20.40`,
`Aashirvaad Atta 10kg 12 15.40 184.80` and
`MDH ... Qty 36 Rate 2.10 Amount 75.60`, ignoring totals/GST/headers.
Every row is reviewed before import: editable name, qty, cost,
selling price (suggested cost x 1.3 rounded - Admin must check),
category, unit, barcode, Existing/New product badge (matched by
barcode, then name), include checkbox, delete/add row, totals.
Import asks to confirm, then existing products get stock added at
the chosen branch (selling price kept unless "Update selling price"
is ticked; cost/barcode update) and new products are created. Each
line writes a `stock_movements` entry, reason
"Stock received - bill import". The same review cannot be imported
twice; load a new bill to import again.

**Barcode scan:** camera scan (`mobile_scanner`, web + mobile;
Chrome camera works on localhost and needs permission) or type the
code manually. Known barcode: quantity stepper + Add to branch,
movement reason "Stock received - barcode scan". Unknown barcode:
create-product form prefilled with the code (name, category, unit,
cost, selling price, starting qty). Continuous toggle keeps the
scanner ready for the next pallet item, with a session log.
Sample test codes (type manually): `KF-MAGGI-TEST`,
`KF-ATTA-TEST`. Products now carry `barcode` and `costPrice`
(cost is Admin-only, never shown to customers); both are editable
in the product form.

Dependencies (Admin only): `mobile_scanner`, `image_picker`,
`google_mlkit_text_recognition`. Camera permission is declared on
Android and iOS; iOS deployment target is 15.5 for ML Kit.

Test: Stock tab, Import bill, Load sample bill (5 items: Maggi,
Aashirvaad and MDH match existing; Haldiram's Aloo Bhujia and Fresh
Curry Leaves are new), keep Cobblebank, Import, confirm, then check
Stock tab quantities increased and movements say bill import. Then
Scan barcode, type `KF-MAGGI-TEST`, Look up, add 10 to Cobblebank,
check session log and stock. Type a new code like `TEST-999` to see
the create-product form. On a phone, test camera scan and bill
photo OCR for real.

## Loyalty points (v5)

Kisaan Rewards: earn 1 point per A$1 paid on a completed pickup
order, redeem 200 points = A$10 off at cart/checkout (minimum 200
points, maximum 50% of cart). Tiers Bronze / Silver (500 lifetime)
/ Gold (1500 lifetime). Firestore: `loyalty_accounts/{uid}`,
`loyalty_transactions/{id}`, `loyalty_settings/main` in the shared
merged `firestore.rules`. Sample members are labelled SAMPLE.


## POS payment providers (v7)

Admin POS supports Cash, External EFTPOS, Zeller, Square, Bank transfer and Other, including split parts with provider/status/reference/auth. Terminal payments are manual confirmations until merchant API setup is connected server-side; credentials never go in the app. See root README v7 section.

## v9 auth + payments (1.8.0+9)

Google/Facebook/email sign-in pages, guest/sample mode, Stripe test
checkout (Customer) and Admin Payments tab. See root README v9
section for Firebase/Meta/Stripe setup. Secrets never in app/chat.

## Barcode labels (v12-v13, 1.12.0+13)

Every product gets a Kisaan internal barcode: in-store EAN-13
(prefix 20, real check digit) derived from the product id, printed
as "KF <code>", saved to Firestore `internalBarcode`. The
manufacturer pack barcode stays separate (`manufacturerBarcode`,
legacy `barcode`). Admin Products/Stock -> Barcode labels:
generate for all, select all/category, quantities, branch,
38x25 / 50x30 mm / A4 sheet preview. **Print labels** builds a PDF
(name, price, size, branch, real EAN-13 bars) and opens the
browser/system print preview: 38x25 and 50x30 are one label per
page for a label-printer roll, A4 is a 3-across sheet. **Share PDF**
is the Mac/Windows fallback; copy label sheet is kept for Excel or
label-printer software. Dependencies: `pdf`, `printing` (Admin
only); macOS print entitlement is declared.
POS and stock scan accept both internal and manufacturer codes
(UPC-A = EAN-13 with leading zero).
