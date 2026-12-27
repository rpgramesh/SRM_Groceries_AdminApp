// Admin sign-in page: Google, Facebook, email staff sign-in, plus
// clearly labelled sample manager mode until Firebase is configured.
// Real access always needs staff/{uid} role manager or staff.

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'desktop_support.dart';
import 'firebase_options.dart';
import 'store.dart';

class AdminSignInPage extends StatefulWidget {
  const AdminSignInPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<AdminSignInPage> createState() => _AdminSignInPageState();
}

class _AdminSignInPageState extends State<AdminSignInPage> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    setState(() => _message = null);
    final message = await action();
    if (!mounted) return;
    if (message != null) setState(() => _message = message);
  }

  Widget _button({
    required String label,
    required IconData icon,
    required Color background,
    required Color foreground,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: widget.store.checkingAccess ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE3D5B8)),
          ),
        ),
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Center(child: KisaanLogo()),
                    const SizedBox(height: 14),
                    const Center(
                      child: Text(
                        'Kisaan Foods Admin',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: kGreen,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      kFirebaseConfigured
                          ? isWindows
                              ? 'Windows POS real-data mode. Sign in '
                                  'with your staff email and password. '
                                  'Your account must have a staff role '
                                  '(Super Admin, Manager or Staff) in Firestore. '
                                  'After Manager authorizes this trusted '
                                  'terminal once, staff use front-page PIN.'
                              : 'Staff sign-in required. Manager signs in '
                                  'once to authorize this trusted terminal; '
                                  'after that staff select their name and '
                                  'enter PIN on the front page.'
                          : 'Sample mode: Firebase setup is pending, '
                              'so sign-in buttons explain the setup. '
                              'Sample manager entry is for prototype '
                              'checking only and is not secure.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 16),
                    if (store.trustedTerminal) ...<Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF4E0),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE3D5B8)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Trusted terminal authorized by '
                              '${store.trustedManagerLabel}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w900, color: kGreen),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'The Firebase Manager session has expired or '
                              'is not active on this device, so PIN cannot '
                              'be verified securely yet. Manager sign in '
                              'once below to re-authorize this terminal. '
                              'After that, reopening Admin shows staff '
                              'names and PIN entry without email. No PIN '
                              'or PIN hash is stored on this device.',
                              style: TextStyle(color: kMuted),
                            ),
                            if (store.trustedPinStaff.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: <Widget>[
                                  for (final member in store.trustedPinStaff)
                                    Chip(
                                      avatar: const Icon(Icons.pin_outlined,
                                          size: 16),
                                      label: Text(member.name.isEmpty
                                          ? member.email
                                          : member.name),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await store.clearTrustedTerminal();
                                if (!mounted) return;
                                setState(() => _message =
                                    'Trusted terminal cleared. Manager must '
                                    'sign in again to authorize this device.');
                              },
                              icon: const Icon(Icons.lock_reset_outlined),
                              label: const Text('Clear trusted terminal'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (!isWindows) ...<Widget>[
                    _button(
                      label: store.checkingAccess
                          ? 'Checking access...'
                          : 'Continue with Google',
                      icon: Icons.g_mobiledata,
                      background: Colors.white,
                      foreground: kGreen,
                      onPressed: () => _run(store.signInWithGoogle),
                    ),
                    const SizedBox(height: 10),
                    _button(
                      label: 'Continue with Facebook',
                      icon: Icons.facebook,
                      background: const Color(0xFF1877F2),
                      foreground: Colors.white,
                      onPressed: () => _run(store.signInWithFacebook),
                    ),
                    ],
                    const SizedBox(height: 14),
                    const Row(
                      children: <Widget>[
                        Expanded(child: Divider()),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text('or staff email',
                              style: TextStyle(color: kMuted)),
                        ),
                        Expanded(child: Divider()),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Staff email',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Password',
                        prefixIcon: Icon(Icons.lock_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: store.checkingAccess
                            ? null
                            : () => _run(() => store.signInWithEmail(
                                  _email.text,
                                  _password.text,
                                )),
                        child: const Text('Sign in with email'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _message =
                          store.trustedTerminal
                              ? 'Staff PIN unlock is ready on this trusted '
                                  'terminal after Manager re-authorizes the '
                                  'expired Firebase session below. Then '
                                  'reopen Admin, select staff name and enter '
                                  'PIN - no staff email needed.'
                              : 'Manager/Super Admin sign in once below to '
                                  'authorize this trusted terminal and set '
                                  'staff PINs. After that, reopening Admin '
                                  'shows the front Staff PIN page.'),
                      icon: const Icon(Icons.pin_outlined),
                      label: const Text('Staff PIN unlock'),
                    ),
                    if (!kFirebaseConfigured) ...<Widget>[
                      const Divider(height: 28),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: store.enterSampleMode,
                          icon: const Icon(Icons.play_arrow),
                          label: const Text(
                              'Enter sample Admin (manager, sample data)'),
                        ),
                      ),
                    ],
                    if (_message != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6E3E0),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _message!,
                          style: const TextStyle(
                            color: Color(0xFF7A1F1A),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
