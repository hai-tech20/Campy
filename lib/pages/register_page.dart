import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'legal_pages.dart';
import '../services/username_rules.dart';

/// Full-page registration flow.
///
/// Collects email, password (entered twice), a Ugandan phone number, date of
/// birth, course, the student/vendor account type, and a single acceptance of
/// the Terms of Service and Privacy Policy. Values are sent as Supabase sign-up
/// metadata so the profile trigger can persist them immediately.
class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final _emailController = TextEditingController();
  final _nameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _phoneController = TextEditingController();
  final _courseController = TextEditingController();

  DateTime? _dateOfBirth;
  String _accountType = 'student';
  bool _agreed = false;
  bool _showPassword = false;
  bool _showConfirm = false;
  bool _isBusy = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _nameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _phoneController.dispose();
    _courseController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateOfBirth ?? DateTime(now.year - 19, 1, 1),
      firstDate: DateTime(1940),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: 'Select your date of birth',
    );
    if (picked != null) setState(() => _dateOfBirth = picked);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final name = _nameController.text.trim();
    final username = normalizeUsername(_usernameController.text);
    final password = _passwordController.text;
    final confirm = _confirmController.text;
    final phoneDigits = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    final course = _courseController.text.trim();

    setState(() => _error = null);
    if (!email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    if (name.length < 2) {
      setState(() => _error = 'Enter your name.');
      return;
    }
    final usernameError = usernameValidationError(username);
    if (usernameError != null) {
      setState(() => _error = usernameError);
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'Use a password of at least 8 characters.');
      return;
    }
    if (password != confirm) {
      setState(() => _error = 'The two passwords do not match.');
      return;
    }
    if (phoneDigits.length != 9) {
      setState(() => _error = 'Enter the 9 digits after +256.');
      return;
    }
    if (_dateOfBirth == null) {
      setState(() => _error = 'Select your date of birth.');
      return;
    }
    if (course.length < 2) {
      setState(() => _error = 'Enter the course you are studying.');
      return;
    }
    if (!_agreed) {
      setState(() => _error = 'Please accept the Terms and Privacy Policy.');
      return;
    }

    setState(() => _isBusy = true);
    try {
      final response = await widget.client.auth.signUp(
        email: email,
        password: password,
        data: {
          'name': name,
          'username': username,
          'phone': '+256$phoneDigits',
          'date_of_birth': _formatDate(_dateOfBirth!),
          'course': course,
          'account_type': _accountType,
          'accepted_legal': true,
        },
      );

      if (!mounted) return;
      if (response.session != null) {
        Navigator.of(context).pop(true);
        _showMessage('Welcome to Campy.');
      } else {
        Navigator.of(context).pop(false);
        _showMessage('Check your email to confirm your account, then sign in.');
      }
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not create the account. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Create your account')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text(
            'Join Campy',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Buy and sell around campus, and find tutors for your course.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),

          Text('Name', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _nameController,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            decoration: const InputDecoration(
              hintText: 'Your name',
              prefixIcon: Icon(Icons.person_outline),
            ),
          ),
          const SizedBox(height: 16),

          Text('Username', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _usernameController,
            textCapitalization: TextCapitalization.none,
            autocorrect: false,
            decoration: const InputDecoration(
              hintText: 'e.g. brian.kato',
              prefixText: '@',
              prefixIcon: Icon(Icons.alternate_email),
              helperText:
                  'Unique; lowercase letters, numbers, periods, underscores.',
            ),
          ),
          const SizedBox(height: 16),

          Text('Email', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              hintText: 'you@example.com',
              prefixIcon: Icon(Icons.mail_outline),
            ),
          ),
          const SizedBox(height: 16),

          Text('Password', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _passwordController,
            obscureText: !_showPassword,
            decoration: InputDecoration(
              hintText: 'At least 8 characters',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _showPassword = !_showPassword),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmController,
            obscureText: !_showConfirm,
            decoration: InputDecoration(
              labelText: 'Confirm password',
              prefixIcon: const Icon(Icons.lock_reset),
              suffixIcon: IconButton(
                icon: Icon(
                  _showConfirm ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _showConfirm = !_showConfirm),
              ),
            ),
          ),
          const SizedBox(height: 16),

          Text('Phone number', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            maxLength: 12,
            decoration: const InputDecoration(
              counterText: '',
              hintText: '7XX XXX XXX',
              prefixIcon: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Text('🇺🇬  +256', style: TextStyle(fontSize: 16)),
              ),
              prefixIconConstraints: BoxConstraints(minWidth: 0, minHeight: 0),
            ),
          ),
          const SizedBox(height: 16),

          Text('Date of birth', style: labelStyle),
          const SizedBox(height: 6),
          InkWell(
            onTap: _pickDateOfBirth,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.cake_outlined),
              ),
              child: Text(
                _dateOfBirth == null
                    ? 'Select a date'
                    : _formatDate(_dateOfBirth!),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: _dateOfBirth == null
                      ? theme.colorScheme.onSurfaceVariant
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          Text('Course', style: labelStyle),
          const SizedBox(height: 6),
          TextField(
            controller: _courseController,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              hintText: 'e.g. BSc Computer Science',
              prefixIcon: Icon(Icons.menu_book_outlined),
            ),
          ),
          const SizedBox(height: 16),

          Text('I am joining as', style: labelStyle),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'student',
                label: Text('Student'),
                icon: Icon(Icons.school_outlined),
              ),
              ButtonSegment(
                value: 'vendor',
                label: Text('Vendor'),
                icon: Icon(Icons.storefront_outlined),
              ),
            ],
            selected: {_accountType},
            onSelectionChanged: (value) =>
                setState(() => _accountType = value.first),
          ),
          const SizedBox(height: 8),
          Text(
            _accountType == 'vendor'
                ? 'Vendors run campus shops and get the vendor package.'
                : 'Students can buy, sell, post requests and offer tutoring.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),

          CheckboxListTile(
            value: _agreed,
            onChanged: (value) => setState(() => _agreed = value ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('I agree to the '),
                _LegalLink(
                  label: 'Terms of Service',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const TermsOfServicePage(),
                    ),
                  ),
                ),
                const Text(' and '),
                _LegalLink(
                  label: 'Privacy Policy',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrivacyPolicyPage(),
                    ),
                  ),
                ),
                const Text('.'),
              ],
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),

          FilledButton(
            onPressed: _isBusy ? null : _submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: _isBusy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Create account'),
          ),
          TextButton(
            onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
            child: const Text('Already have an account? Sign in'),
          ),
        ],
      ),
    );
  }
}

class _LegalLink extends StatelessWidget {
  const _LegalLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
        ),
      ),
    );
  }
}
