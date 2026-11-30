import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';

String? _checkNew(String password, String confirm) {
  if (password.length < 8) return 'The new password needs at least 8 characters.';
  if (password != confirm) return 'The two new passwords are not the same.';
  return null;
}

Widget _errorText(String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, style: const TextStyle(color: AppColors.red)),
    );

/// Forgot password: a code is e-mailed, then the new password is set with it. Pops `true` when done.
class ForgotPasswordScreen extends StatefulWidget {
  final StationApi api;
  final String initialEmail;
  const ForgotPasswordScreen({super.key, required this.api, this.initialEmail = ''});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final TextEditingController _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _devCode;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_email.text.trim().isEmpty) {
      setState(() => _error = 'Enter your staff e-mail.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final dev = await widget.api.forgotPassword(_email.text);
      if (!mounted) return;
      setState(() {
        _codeSent = true;
        _devCode = dev;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final problem = _checkNew(_password.text, _confirm.text);
    if (_code.text.trim().length != 6) {
      setState(() => _error = 'Enter the 6-digit code from the e-mail.');
      return;
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.resetPassword(_email.text, _code.text, _password.text);
      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Forgot password')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        if (!_codeSent) ...[
          const Text('Enter your staff e-mail. We send a 6-digit code to it.'),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: fieldDec('E-mail', Icons.email_outlined),
          ),
          if (_error != null) _errorText(_error!),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _ask, child: Text(_busy ? 'Sending…' : 'Send code')),
        ] else ...[
          Text('If an account exists for ${_email.text.trim()}, a 6-digit code was e-mailed to it. It works for 10 minutes.'),
          if (_devCode != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Demo mode: your code is $_devCode', style: const TextStyle(color: AppColors.green)),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: fieldDec('6-digit code', Icons.pin_outlined).copyWith(counterText: ''),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: fieldDec('New password', Icons.lock_outline_rounded),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: fieldDec('Confirm new password', Icons.lock_outline_rounded),
          ),
          if (_error != null) _errorText(_error!),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _reset, child: Text(_busy ? 'Saving…' : 'Change password')),
          TextButton(
            onPressed: _busy ? null : () => setState(() { _codeSent = false; _error = null; }),
            child: const Text('Use a different e-mail or send a new code'),
          ),
        ],
      ]),
    );
  }

}

/// Signed in: change the password. Pops `true` when done, `'expired'` when the session ended.
class ChangePasswordScreen extends StatefulWidget {
  final StationApi api;
  const ChangePasswordScreen({super.key, required this.api});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final problem = _current.text.isEmpty ? 'Enter your current password.' : _checkNew(_password.text, _confirm.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.changePassword(_current.text, _password.text);
      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.unauthorized) {
        Navigator.pop(context, 'expired');
        return;
      }
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Change password')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        TextField(
          controller: _current,
          obscureText: true,
          decoration: fieldDec('Current password', Icons.lock_outline_rounded),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: true,
          decoration: fieldDec('New password (8+ characters)', Icons.lock_outline_rounded),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirm,
          obscureText: true,
          decoration: fieldDec('Confirm new password', Icons.lock_outline_rounded),
        ),
        if (_error != null) _errorText(_error!),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Change password')),
      ]),
    );
  }
}
