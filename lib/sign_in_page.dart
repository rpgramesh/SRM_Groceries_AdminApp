// Admin sign-in page: standalone Staff PIN login FIRST - anyone
// selects their name and enters their keypad PIN on this first page,
// no email/password and no Manager session needed first. The trusted
// server verifies the PIN hash in groceriesapps and mints a Firebase
// custom token; firestore.rules still gate access by staff/{uid} role.
// Google/Facebook/email remain below as Manager fallback.

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'desktop_support.dart';
import 'firebase_options.dart';
import 'operations_models.dart';
import 'staff_management_page.dart';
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
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.store.loadPinDirectory();
    });
  }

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

  Future<void> _pinSignIn(StaffMemberView member) async {
    // Auto-login: the keypad verifies by itself on the last PIN
    // digit. A wrong PIN clears and shows the error in the dialog.
    await showPinKeypadDialog(
      context,
      title: 'Enter PIN',
      subtitle: 'Enter ${member.name} PIN. '
          'It signs in automatically - no Continue needed.',
      expectedLength: member.pinLength,
      onVerify: (pin) => widget.store.signInWithPin(member, pin),
    );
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

  Widget _pinSection(AdminStore store) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Icon(Icons.pin_outlined, color: kGreen),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Staff PIN sign in',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: kGreen,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Refresh staff list',
              onPressed:
                  store.pinDirectoryLoading ? null : store.loadPinDirectory,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const Text(
          'Select your name and enter your PIN. No email needed.',
          style: TextStyle(color: kMuted),
        ),
        const SizedBox(height: 10),
        if (store.pinDirectoryLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (store.pinDirectory.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4E0),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE3D5B8)),
            ),
            child: Text(
              store.pinDirectoryError ??
                  'Staff PIN list is empty. Manager sign in below.',
              style: const TextStyle(
                color: Color(0xFF7A4A00),
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        else
          for (final member in store.pinDirectory)
            Card(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFFF3E8C8),
                  child: Text(
                    member.name[0].toUpperCase(),
                    style: const TextStyle(
                      color: kGreen,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                title: Text(
                  member.name,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                subtitle:
                    Text('${member.roleLabel} - ${member.branchLabel}'),
                trailing: const Icon(Icons.pin_outlined),
                onTap: store.checkingAccess ? null : () => _pinSignIn(member),
              ),
            ),
      ],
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
                          ? 'Anyone can sign in with staff PIN below. '
                              'Manager email/Google sign-in is also available.'
                          : 'Sample mode: Firebase setup is pending, '
                              'so sign-in buttons explain the setup. '
                              'Sample manager entry is for prototype '
                              'checking only and is not secure.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 16),
                    if (kFirebaseConfigured) _pinSection(store),
                    const SizedBox(height: 16),
                    const Row(
                      children: <Widget>[
                        Expanded(child: Divider()),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            'or Manager sign in',
                            style: TextStyle(color: kMuted),
                          ),
                        ),
                        Expanded(child: Divider()),
                      ],
                    ),
                    const SizedBox(height: 12),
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
                      const SizedBox(height: 12),
                    ],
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
