import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/i18n/tr.dart';
import '../../core/theme/app_colors.dart';
import 'auth_helpers.dart';
import 'forgot_password_screen.dart';
import 'verify_email_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signUp = false;
  bool _busy = false;
  bool _hidden = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _openVerify(String email) {
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => VerifyEmailScreen(email: email)));
  }

  Future<void> _submit() async {
    final email = _email.text.trim().toLowerCase();
    final password = _password.text;
    if (!isValidEmail(email)) {
      setState(() => _error = tr('Enter a valid email address.'));
      return;
    }
    if (_signUp ? password.length < 8 : password.isEmpty) {
      setState(() => _error = _signUp
          ? tr('Use a password of at least 8 characters.')
          : tr('Enter your password.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = Supabase.instance.client.auth;
    try {
      if (_signUp) {
        final res = await auth.signUp(email: email, password: password);
        // No session means the email still has to be confirmed with a code.
        if (res.session == null && mounted) _openVerify(email);
      } else {
        await auth.signInWithPassword(email: email, password: password);
      }
    } on AuthException catch (e) {
      if (e.code == 'email_not_confirmed' ||
          e.message.toLowerCase().contains('email not confirmed')) {
        // Registered but never verified: send a fresh code.
        try {
          await auth.resend(type: OtpType.signup, email: email);
        } catch (_) {
          // The verify screen has its own resend button.
        }
        if (mounted) _openVerify(email);
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (_) {
      if (mounted) setState(() => _error = serverError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthPage(
      showBack: false,
      title: tr('StudyCircle'),
      subtitle: tr('Share knowledge. Organize learning. Study together.'),
      children: [
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          autofillHints: const [AutofillHints.email],
          decoration: InputDecoration(
              labelText: tr('Email'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: _hidden,
          onSubmitted: (_) => _busy ? null : _submit(),
          decoration: InputDecoration(
            labelText: tr('Password'),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
              onPressed: () => setState(() => _hidden = !_hidden),
            ),
          ),
        ),
        if (!_signUp)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => ForgotPasswordScreen(
                          email: _email.text.trim()))),
              child: Text(tr('Forgot password?')),
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: AppColors.error)),
        ],
        const SizedBox(height: 20),
        authButton(
            _signUp ? tr('Create account') : tr('Log in'), _busy, _submit),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                    _signUp = !_signUp;
                    _error = null;
                  }),
          child: Text(_signUp
              ? tr('I already have an account')
              : tr('Create account')),
        ),
      ],
    );
  }
}
