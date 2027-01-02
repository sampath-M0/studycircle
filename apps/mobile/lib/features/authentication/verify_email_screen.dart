import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/i18n/tr.dart';
import '../../core/theme/app_colors.dart';
import 'auth_helpers.dart';

class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key, required this.email});

  final String email;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  final _code = TextEditingController();
  Timer? _timer;
  int _wait = 60;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startWait();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _startWait() {
    _timer?.cancel();
    _wait = 60;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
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

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (!isValidCode(code)) {
      setState(() => _error = tr('Enter the code from your email.'));
      return;
    }
    await _run(() async {
      await Supabase.instance.client.auth
          .verifyOTP(type: OtpType.signup, email: widget.email, token: code);
      // Signed in now: close this page so Home is visible.
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    });
  }

  Future<void> _resend() => _run(() async {
        await Supabase.instance.client.auth
            .resend(type: OtpType.signup, email: widget.email);
        if (mounted) setState(_startWait);
      });

  @override
  Widget build(BuildContext context) {
    return AuthPage(
      title: tr('Verify your email'),
      subtitle: tr('We sent a code to {0}. Check spam too.', {'0': widget.email}),
      children: [
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(
              labelText: tr('Code'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        Text(tr('No code? You may already have an account with this email.'),
            style: TextStyle(color: AppColors.muted)),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: AppColors.error)),
        ],
        const SizedBox(height: 20),
        authButton(tr('Verify'), _busy, _verify),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy || _wait > 0 ? null : _resend,
          child: Text(_wait > 0
              ? tr('Resend code in {0}s', {'0': _wait})
              : tr('Resend code')),
        ),
      ],
    );
  }
}
