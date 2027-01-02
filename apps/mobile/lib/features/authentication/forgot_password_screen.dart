import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/i18n/tr.dart';
import '../../core/theme/app_colors.dart';
import 'auth_helpers.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});

  final String email;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _sent = false;
  bool _verified = false;
  bool _saved = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    // A correct code signs the person in. If they leave before saving a new
    // password, sign them out again.
    if (_verified && !_saved) Supabase.instance.client.auth.signOut();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = serverError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    final email = _email.text.trim().toLowerCase();
    if (!isValidEmail(email)) {
      setState(() => _error = tr('Enter a valid email address.'));
      return;
    }
    await _run(() async {
      await Supabase.instance.client.auth.resetPasswordForEmail(email);
      if (mounted) setState(() => _sent = true);
    });
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    if (!_verified && !isValidCode(code)) {
      setState(() => _error = tr('Enter the code from your email.'));
      return;
    }
    if (_password.text.length < 8) {
      setState(() => _error = tr('Use a password of at least 8 characters.'));
      return;
    }
    await _run(() async {
      final auth = Supabase.instance.client.auth;
      // A code works only once, so don't verify again if saving is retried.
      if (!_verified) {
        await auth.verifyOTP(
            type: OtpType.recovery,
            email: _email.text.trim().toLowerCase(),
            token: code);
        _verified = true;
      }
      await auth.updateUser(UserAttributes(password: _password.text));
      _saved = true;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Password changed.'))));
      Navigator.of(context).popUntil((route) => route.isFirst);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AuthPage(
      title: tr('Reset password'),
      subtitle: _sent
          ? tr('If {0} has an account, a code is on its way.',
              {'0': _email.text.trim()})
          : tr('Enter your email and we will send you a code.'),
      children: [
        if (!_sent)
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(
                labelText: tr('Email'), border: const OutlineInputBorder()),
          )
        else ...[
          TextField(
            controller: _code,
            enabled: !_verified,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: InputDecoration(
                labelText: tr('Code'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(
                labelText: tr('New password (8+ characters)'),
                border: const OutlineInputBorder()),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: AppColors.error)),
        ],
        const SizedBox(height: 20),
        authButton(_sent ? tr('Save new password') : tr('Send code'), _busy,
            _sent ? _save : _sendCode),
        if (_sent && !_verified)
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                      _sent = false;
                      _error = null;
                      _code.clear();
                    }),
            child: Text(tr('Send a new code')),
          ),
      ],
    );
  }
}
