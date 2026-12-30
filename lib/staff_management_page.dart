// Staff accounts: Super Admin/Manager create Firebase Auth staff
// accounts + staff/{uid} profiles, set/reset PINs, and manage role,
// branch access and active state. PIN hashes are stored separately
// in staff_pin_credentials (manager/super_admin read only).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'models.dart';
import 'operations_models.dart';
import 'store.dart';

/// PIN keypad with automatic verification: when the entered PIN
/// reaches its exact length it submits by itself - no Continue tap.
/// [expectedLength] is the staff member's stored PIN length (4-6).
/// When it is unknown (PIN set before lengths were stored) entry
/// auto-submits at 6 digits, and Continue remains for a 4-5 digit
/// PIN; the length is backfilled after that successful sign-in, so
/// every later entry is fully automatic. In [confirm] (set PIN)
/// mode the first entry uses Continue (the length is being chosen)
/// and the confirmation entry auto-submits at the same length.
/// [onVerify] runs inside the dialog: return an error message to
/// clear the PIN and show it here, or null on success.
Future<String?> showPinKeypadDialog(
  BuildContext context, {
  required String title,
  required String subtitle,
  bool confirm = false,
  int? expectedLength,
  Future<String?> Function(String pin)? onVerify,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PinKeypadDialog(
      title: title,
      subtitle: subtitle,
      confirm: confirm,
      expectedLength: expectedLength,
      onVerify: onVerify,
    ),
  );
}

class _PinKeypadDialog extends StatefulWidget {
  const _PinKeypadDialog({
    required this.title,
    required this.subtitle,
    required this.confirm,
    required this.expectedLength,
    required this.onVerify,
  });

  final String title;
  final String subtitle;
  final bool confirm;
  final int? expectedLength;
  final Future<String?> Function(String pin)? onVerify;

  @override
  State<_PinKeypadDialog> createState() => _PinKeypadDialogState();
}

class _PinKeypadDialogState extends State<_PinKeypadDialog> {
  final FocusNode _keyboardFocusNode = FocusNode();
  String _pin = '';
  String? _firstPin;
  String? _error;
  bool _checking = false;

  bool get _confirming => widget.confirm && _firstPin != null;

  /// Length at which entry submits automatically, or null while a
  /// new PIN length is still being chosen (set PIN, first entry).
  int? get _autoLength {
    if (_confirming) return _firstPin!.length;
    if (widget.confirm) return null;
    final expected = widget.expectedLength;
    if (expected != null && expected >= 4 && expected <= 6) {
      return expected;
    }
    return 6;
  }

  bool get _showContinue {
    if (_checking || _pin.length < 4) return false;
    if (_confirming) return false;
    if (widget.confirm) return true;
    // Exact length known: auto-submit only, a shorter PIN is
    // certainly wrong and must not waste a lockout attempt.
    // Length unknown: Continue covers a legacy 4-5 digit PIN.
    return widget.expectedLength == null && _pin.length < 6;
  }

  @override
  void dispose() {
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  void _backspace() {
    if (_checking || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final digitKeys = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.digit0: '0',
      LogicalKeyboardKey.digit1: '1',
      LogicalKeyboardKey.digit2: '2',
      LogicalKeyboardKey.digit3: '3',
      LogicalKeyboardKey.digit4: '4',
      LogicalKeyboardKey.digit5: '5',
      LogicalKeyboardKey.digit6: '6',
      LogicalKeyboardKey.digit7: '7',
      LogicalKeyboardKey.digit8: '8',
      LogicalKeyboardKey.digit9: '9',
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
    };
    final digit = digitKeys[key] ??
        ((event.character != null &&
                event.character!.length == 1 &&
                '0123456789'.contains(event.character!))
            ? event.character
            : null);
    if (digit != null) {
      _add(digit);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      _backspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      // Enter only where Continue would show; with a known exact
      // length a shorter PIN must not waste a lockout attempt.
      if (_showContinue) _submit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (!_checking) Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _add(String digit) {
    if (_checking) return;
    final limit = _autoLength ?? 6;
    if (_pin.length >= limit) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length >= limit && _autoLength != null) {
      // Last digit entered: verify automatically, no Continue tap.
      _submit();
    }
  }

  Future<void> _submit() async {
    if (_checking) return;
    if (_pin.length < 4) {
      setState(() => _error = 'PIN must be 4 to 6 digits.');
      return;
    }
    if (widget.confirm && _firstPin == null) {
      setState(() {
        _firstPin = _pin;
        _pin = '';
        _error = null;
      });
      return;
    }
    if (widget.confirm && _firstPin != _pin) {
      setState(() {
        _firstPin = null;
        _pin = '';
        _error = 'PINs did not match. Enter the new PIN again.';
      });
      return;
    }
    final verify = widget.onVerify;
    if (verify == null) {
      Navigator.of(context).pop(_pin);
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final error = await verify(_pin);
    if (!mounted) return;
    if (error != null) {
      // Wrong PIN: clear the entry and show the error in place so
      // staff can immediately type the PIN again.
      setState(() {
        _checking = false;
        _pin = '';
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop(_pin);
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _confirming;
    final dotCount = _autoLength ?? 6;
    return Focus(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: AlertDialog(
      title: Text(confirming ? 'Confirm PIN' : widget.title),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(widget.subtitle, style: const TextStyle(color: kMuted)),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                for (var i = 0; i < dotCount; i++)
                  Container(
                    width: 18,
                    height: 18,
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pin.length ? kGreen : Colors.white,
                      border: Border.all(color: kGold, width: 2),
                    ),
                  ),
              ],
            ),
            if (_checking) ...<Widget>[
              const SizedBox(height: 10),
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 8),
                  Text('Checking PIN...',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                ],
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(_error!,
                  style: const TextStyle(
                      color: Color(0xFFB3261E), fontWeight: FontWeight.w800)),
            ],
            const SizedBox(height: 14),
            for (final row in const <List<String>>[
              <String>['1', '2', '3'],
              <String>['4', '5', '6'],
              <String>['7', '8', '9'],
              <String>['clear', '0', 'back'],
            ])
              Row(
                children: <Widget>[
                  for (final key in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: ExcludeFocus(
                          child: OutlinedButton(
                          onPressed: _checking
                              ? null
                              : () {
                            if (key == 'clear') {
                              setState(() {
                                _pin = '';
                                _error = null;
                              });
                            } else if (key == 'back') {
                              _backspace();
                            } else {
                              _add(key);
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 52),
                            textStyle: const TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w900),
                          ),
                          child: key == 'back'
                              ? const Icon(Icons.backspace_outlined)
                              : Text(key == 'clear' ? 'Clear' : key),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
      actions: <Widget>[
        ExcludeFocus(
          child: TextButton(
            onPressed:
                _checking ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        if (_showContinue)
          ExcludeFocus(
            child: FilledButton(
              onPressed: _submit,
              child: const Text('Continue'),
            ),
          ),
      ],
      ),
    );
  }
}

class StaffManagementPage extends StatefulWidget {
  const StaffManagementPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<StaffManagementPage> createState() => _StaffManagementPageState();
}

class _StaffManagementPageState extends State<StaffManagementPage> {
  AdminStore get store => widget.store;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _createStaff() async {
    final name = TextEditingController();
    final email = TextEditingController();
    final password = TextEditingController();
    final existingUid = TextEditingController();
    var role = 'staff';
    var branch = 'both';
    var active = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create staff account'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Creates a Firebase email/password account and staff '
                    'profile. Staff can sign in with email/password. PIN '
                    'unlock works on the front page after Manager '
                    'authorizes this trusted terminal.',
                    style: TextStyle(color: kMuted),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                      controller: name,
                      decoration:
                          const InputDecoration(labelText: 'Staff name')),
                  TextField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      decoration:
                          const InputDecoration(labelText: 'Staff email')),
                  TextField(
                      controller: password,
                      obscureText: true,
                      decoration: const InputDecoration(
                          labelText: 'Temporary password')),
                  TextField(
                      controller: existingUid,
                      decoration: const InputDecoration(
                          labelText:
                              'Existing Firebase UID (only if email already exists)')),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem(
                          value: 'staff', child: Text('Staff')),
                      if (store.isSuperAdmin)
                        const DropdownMenuItem(
                            value: 'manager', child: Text('Manager')),
                      if (store.isSuperAdmin)
                        const DropdownMenuItem(
                            value: 'super_admin',
                            child: Text('Super Admin')),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => role = value ?? 'staff'),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: branch,
                    decoration:
                        const InputDecoration(labelText: 'Branch access'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                          value: 'both',
                          child: Text('Cobblebank and Delahey')),
                      DropdownMenuItem(
                          value: 'cobblebank', child: Text('Cobblebank')),
                      DropdownMenuItem(
                          value: 'delahey', child: Text('Delahey')),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => branch = value ?? 'both'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    value: active,
                    onChanged: (value) =>
                        setDialogState(() => active = value),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Continue to PIN')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final pin = await showPinKeypadDialog(
      context,
      title: 'Set staff PIN',
      subtitle:
          'Optional but recommended. Enter a 4 to 6 digit PIN for ${name.text.trim()}. Cancel to create without PIN.',
      confirm: true,
    );
    if (!mounted) return;
    final error = await store.createStaffAccount(
      name: name.text,
      email: email.text,
      temporaryPassword: password.text,
      role: role,
      branchIds: branch == 'both' ? <String>[] : <String>[branch],
      active: active,
      pin: pin ?? '',
      existingUid: existingUid.text,
    );
    _snack(error ??
        'Staff account created. Email/password sign-in and PIN unlock are ready.');
  }

  Future<void> _editStaff(StaffMemberView member) async {
    final name = TextEditingController(text: member.name);
    final email = TextEditingController(text: member.email);
    var role = member.role;
    var branch = member.branchIds.length == 1
        ? member.branchIds.first
        : 'both';
    var active = member.active;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Edit ${member.name}'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                      controller: name,
                      decoration:
                          const InputDecoration(labelText: 'Staff name')),
                  TextField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      decoration:
                          const InputDecoration(labelText: 'Staff email')),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem(
                          value: 'staff', child: Text('Staff')),
                      if (store.isSuperAdmin || role == 'manager')
                        const DropdownMenuItem(
                            value: 'manager', child: Text('Manager')),
                      if (store.isSuperAdmin || role == 'super_admin')
                        const DropdownMenuItem(
                            value: 'super_admin',
                            child: Text('Super Admin')),
                    ],
                    onChanged: store.isSuperAdmin
                        ? (value) =>
                            setDialogState(() => role = value ?? role)
                        : null,
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: branch,
                    decoration:
                        const InputDecoration(labelText: 'Branch access'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                          value: 'both',
                          child: Text('Cobblebank and Delahey')),
                      DropdownMenuItem(
                          value: 'cobblebank', child: Text('Cobblebank')),
                      DropdownMenuItem(
                          value: 'delahey', child: Text('Delahey')),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => branch = value ?? 'both'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    subtitle: const Text(
                        'Inactive staff cannot sign in or PIN unlock.'),
                    value: active,
                    onChanged: (value) =>
                        setDialogState(() => active = value),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Save profile')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final error = await store.saveStaffProfile(
      uid: member.id,
      name: name.text,
      email: email.text,
      role: role,
      branchIds: branch == 'both' ? <String>[] : <String>[branch],
      active: active,
    );
    _snack(error ?? 'Staff profile saved.');
  }

  Future<void> _resetPin(StaffMemberView member) async {
    final pin = await showPinKeypadDialog(
      context,
      title: member.pinSet ? 'Reset PIN' : 'Set PIN',
      subtitle: 'Enter a new 4 to 6 digit PIN for ${member.name}.',
      confirm: true,
    );
    if (pin == null || !mounted) return;
    final error = await store.setStaffPin(member, pin);
    _snack(error ?? 'PIN saved for ${member.name}.');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final members = List<StaffMemberView>.from(store.staffMembers)
          ..sort((a, b) {
            final roleOrder = <String, int>{
              'super_admin': 0,
              'manager': 1,
              'staff': 2,
            };
            final byRole =
                (roleOrder[a.role] ?? 3).compareTo(roleOrder[b.role] ?? 3);
            return byRole != 0 ? byRole : a.name.compareTo(b.name);
          });
        return Scaffold(
          appBar: AppBar(title: const Text('Staff accounts')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                color: const Color(0xFFFFF4E0),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Email/password OR PIN unlock',
                        style: TextStyle(
                            fontWeight: FontWeight.w900, color: kGreen),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        store.trustedTerminal
                            ? 'Trusted terminal is authorized by '
                                '${store.trustedManagerLabel}. Reopening or '
                                'refreshing Admin shows the front Staff PIN '
                                'page while the Firebase Manager session is '
                                'valid. PINs are verified against '
                                'manager-only Firestore credentials; no PIN '
                                'or hash is stored on this device. If the '
                                'Manager session expires, Manager signs in '
                                'once again to re-authorize.'
                            : 'Manager/Super Admin sign-in authorizes this '
                                'trusted terminal. After staff PINs are set, '
                                'reopening Admin shows the front Staff PIN '
                                'page without staff email.',
                        style: const TextStyle(color: kMuted),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          FilledButton.icon(
                            onPressed: () {
                              final error = store.lockOperator();
                              if (error != null) {
                                _snack(error);
                              } else {
                                Navigator.of(context)
                                    .popUntil((route) => route.isFirst);
                              }
                            },
                            icon: const Icon(Icons.lock_outline),
                            label: const Text('Lock terminal / Staff PIN'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await store.clearTrustedTerminal();
                              if (!mounted) return;
                              Navigator.of(context)
                                  .popUntil((route) => route.isFirst);
                            },
                            icon: const Icon(Icons.lock_reset_outlined),
                            label: const Text(
                                'Clear trusted terminal and sign out Manager'),
                          ),
                        ],
                      ),
                      if (!store.hasSuperAdmin &&
                          store.staffRole == 'manager') ...<Widget>[
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: () async {
                            final error = await store.claimSuperAdmin();
                            _snack(error ??
                                'You are now Super Admin. You can create Manager accounts.');
                          },
                          icon: const Icon(Icons.admin_panel_settings),
                          label: const Text('Claim first Super Admin'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (store.canManageStaff)
                FilledButton.icon(
                  onPressed: _createStaff,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Create staff account'),
                )
              else
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.lock_outline, color: kGold),
                    title: Text('Manager access required'),
                    subtitle: Text(
                        'Only Super Admin or Manager can create and edit staff accounts.'),
                  ),
                ),
              const SizedBox(height: 12),
              if (members.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.badge_outlined, color: kGold),
                    title: Text('No staff profiles loaded'),
                    subtitle: Text(
                        'Publish latest Firestore rules, then reopen Admin.'),
                  ),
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
                                  : member.email.isNotEmpty
                                      ? member.email
                                      : '?')[0]
                              .toUpperCase(),
                          style: const TextStyle(
                              color: kGreen, fontWeight: FontWeight.w900),
                        ),
                      ),
                      title: Text(
                        member.name.isEmpty ? member.email : member.name,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Text(
                        '${member.roleLabel} - ${member.email}\n'
                        '${member.branchLabel} - '
                        '${member.active ? 'Active' : 'Inactive'} - '
                        '${member.pinSet ? 'PIN set' : 'No PIN'}',
                      ),
                      isThreeLine: true,
                      trailing: store.canManageStaff
                          ? PopupMenuButton<String>(
                              onSelected: (value) async {
                                if (value == 'edit') {
                                  await _editStaff(member);
                                } else if (value == 'pin') {
                                  await _resetPin(member);
                                } else if (value == 'password') {
                                  final error =
                                      await store.sendStaffPasswordReset(
                                          member.email);
                                  _snack(error ??
                                      'Password reset email sent to ${member.email}.');
                                }
                              },
                              itemBuilder: (_) =>
                                  const <PopupMenuEntry<String>>[
                                PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Edit profile')),
                                PopupMenuItem(
                                    value: 'pin',
                                    child: Text('Set / reset PIN')),
                                PopupMenuItem(
                                    value: 'password',
                                    child: Text('Send password reset email')),
                              ],
                            )
                          : null,
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}
