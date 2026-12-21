import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Password reset flow using an emailed 6-digit OTP.
///
/// The user requests a code for their email, receives it through the
/// Resend-backed Supabase Auth "Send Email" hook, then verifies the code and
/// sets a new password:
///
/// ```
/// resetPasswordForEmail(email)
///   -> verifyOTP(type: OtpType.recovery, email: email, token: code)
///   -> updateUser(UserAttributes(password: newPassword))
/// ```
class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({
    super.key,
    required this.client,
    this.initialEmail,
    this.recoveryLinkVerified = false,
  });

  final SupabaseClient client;
  final String? initialEmail;
  final bool recoveryLinkVerified;

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  late bool _codeSent = widget.recoveryLinkVerified;
  bool _showPassword = false;
  bool _showConfirm = false;
  bool _isBusy = false;
  String? _error;

  Timer? _resendTimer;
  int _secondsRemaining = 0;

  String get _redirectTo =>
      kIsWeb ? Uri.base.origin : 'com.campy.app.campy://login-callback/';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialEmail?.trim();
    if (initial != null && initial.isNotEmpty) {
      _emailController.text = initial;
    }
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _startCountdown() {
    _resendTimer?.cancel();
    setState(() => _secondsRemaining = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        setState(() => _secondsRemaining = 0);
      } else {
        setState(() => _secondsRemaining -= 1);
      }
    });
  }

  Future<void> _sendCode() async {
    final email = _emailController.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }

    setState(() {
      _error = null;
      _isBusy = true;
    });
    try {
      await widget.client.auth.resetPasswordForEmail(
        email,
        redirectTo: _redirectTo,
      );
      if (!mounted) return;
      setState(() => _codeSent = true);
      _startCountdown();
      _showMessage('We sent a password-reset email to $email.');
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not send the code. Please try again.');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _resendCode() async {
    final email = _emailController.text.trim();
    setState(() {
      _error = null;
      _isBusy = true;
    });
    try {
      await widget.client.auth.resetPasswordForEmail(
        email,
        redirectTo: _redirectTo,
      );
      if (!mounted) return;
      _startCountdown();
      _showMessage('We sent a new password-reset email to $email.');
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not resend the code. Please try again.');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    final code = _codeController.text.trim();
    final password = _passwordController.text;
    final confirm = _confirmController.text;

    if (!widget.recoveryLinkVerified && code.length != 6) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    if (password.length < 6) {
      setState(() => _error = 'Use a password of at least 6 characters.');
      return;
    }
    if (password != confirm) {
      setState(() => _error = 'The two passwords do not match.');
      return;
    }

    setState(() {
      _error = null;
      _isBusy = true;
    });
    try {
      if (!widget.recoveryLinkVerified) {
        await widget.client.auth.verifyOTP(
          type: OtpType.recovery,
          email: email,
          token: code,
        );
      }
      await widget.client.auth.updateUser(UserAttributes(password: password));
      if (!mounted) return;
      _showMessage('Password updated. You can sign in now.');
      Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not reset the password. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _editEmail() {
    _resendTimer?.cancel();
    setState(() {
      _codeSent = false;
      _secondsRemaining = 0;
      _error = null;
      _codeController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Reset password')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _buildHeader(theme),
          const SizedBox(height: 20),
          if (_codeSent)
            ..._buildVerifyPhase(theme)
          else
            ..._buildRequestPhase(theme),
        ],
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: _orange.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.lock_reset, color: _orange, size: 30),
        ),
        const SizedBox(height: 16),
        Text(
          _codeSent ? 'Enter your code' : 'Forgot your password?',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w900,
            color: theme.brightness == Brightness.dark ? null : _navy,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _codeSent
              ? widget.recoveryLinkVerified
                    ? 'Your reset link is verified. Choose a new password.'
                    : 'Enter the 6-digit code we emailed to '
                          '${_emailController.text.trim()} and choose a new password.'
              : 'We will email you a reset link or a 6-digit code, depending on your '
                    'email app.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildRequestPhase(ThemeData theme) {
    return [
      TextField(
        controller: _emailController,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) {
          if (!_isBusy) _sendCode();
        },
        decoration: const InputDecoration(
          labelText: 'Email',
          hintText: 'you@example.com',
          prefixIcon: Icon(Icons.mail_outline),
        ),
      ),
      const SizedBox(height: 12),
      _buildInfoBanner(
        theme,
        'The code is sent by email and expires shortly, so enter it as soon as '
        'it arrives.',
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        _buildError(theme, _error!),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _isBusy ? null : _sendCode,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: _isBusy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Send reset email'),
      ),
    ];
  }

  List<Widget> _buildVerifyPhase(ThemeData theme) {
    return [
      if (!widget.recoveryLinkVerified) ...[
        TextField(
          controller: _codeController,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: 12,
          ),
          decoration: const InputDecoration(
            counterText: '',
            hintText: '000000',
          ),
        ),
        const SizedBox(height: 12),
        _buildInfoBanner(
          theme,
          'Use the code from your email, or open its password-reset link.',
        ),
      ],
      const SizedBox(height: 16),
      TextField(
        controller: _passwordController,
        obscureText: !_showPassword,
        autofillHints: const [AutofillHints.newPassword],
        decoration: InputDecoration(
          labelText: 'New password',
          hintText: 'At least 6 characters',
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _confirmController,
        obscureText: !_showConfirm,
        autofillHints: const [AutofillHints.newPassword],
        onSubmitted: (_) {
          if (!_isBusy) _resetPassword();
        },
        decoration: InputDecoration(
          labelText: 'Confirm password',
          prefixIcon: const Icon(Icons.lock_reset),
          suffixIcon: IconButton(
            icon: Icon(_showConfirm ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showConfirm = !_showConfirm),
          ),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        _buildError(theme, _error!),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _isBusy ? null : _resetPassword,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: _isBusy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Reset password'),
      ),
      if (!widget.recoveryLinkVerified) ...[
        TextButton(
          onPressed: (_isBusy || _secondsRemaining > 0) ? null : _resendCode,
          child: Text(
            _secondsRemaining > 0
                ? 'Resend in ${_secondsRemaining}s'
                : 'Resend reset email',
          ),
        ),
        TextButton.icon(
          onPressed: _isBusy ? null : _editEmail,
          icon: const Icon(Icons.arrow_back, size: 18),
          label: const Text('Change email'),
        ),
      ],
    ];
  }

  Widget _buildInfoBanner(ThemeData theme, String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: _teal, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: _teal),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(ThemeData theme, String message) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
      ],
    );
  }
}
