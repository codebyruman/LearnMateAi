import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../services/auth_service.dart';
import '../../widgets/lm_components.dart';

/// Email/password Login & Sign Up screen aligned with LearnMate AI's Warm Scholar theme.
class AuthScreen extends StatefulWidget {
  final AuthService? authService;
  final String? initialNotice;

  const AuthScreen({
    super.key,
    this.authService,
    this.initialNotice,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _isSignUp = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _infoMessage;

  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  AuthService get _auth => widget.authService ?? AuthService.instance;

  @override
  void initState() {
    super.initState();
    _errorMessage = widget.initialNotice;
  }

  @override
  void didUpdateWidget(covariant AuthScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialNotice != null &&
        widget.initialNotice != oldWidget.initialNotice) {
      _errorMessage = widget.initialNotice;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _switchMode(int index) {
    if (_isSubmitting) return;
    final nextIsSignUp = index == 1;
    if (_isSignUp == nextIsSignUp) return;
    setState(() {
      _isSignUp = nextIsSignUp;
      _errorMessage = null;
      _infoMessage = null;
      _confirmPasswordController.clear();
    });
  }

  String? _validateEmail(String? value) {
    final cleaned = (value ?? '').trim();
    if (cleaned.isEmpty) {
      return 'Please enter your email address.';
    }
    if (!_emailRegex.hasMatch(cleaned)) {
      return 'Please enter a valid email address.';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    final raw = value ?? '';
    if (raw.isEmpty) {
      return 'Please enter your password.';
    }
    if (_isSignUp) {
      if (raw.length < 8) {
        return 'Password must be at least 8 characters long.';
      }
      if (!RegExp(r'[A-Za-z]').hasMatch(raw) ||
          !RegExp(r'\d').hasMatch(raw)) {
        return 'Include at least one letter and one number.';
      }
    }
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    if (!_isSignUp) return null;
    if ((value ?? '').isEmpty) {
      return 'Please confirm your password.';
    }
    if (value != _passwordController.text) {
      return 'Passwords do not match.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _errorMessage = null;
      _infoMessage = null;
    });

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() => _isSubmitting = true);
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    try {
      if (_isSignUp) {
        final result = await _auth.signUpWithEmailPassword(
          email: email,
          password: password,
          fullName: _nameController.text.trim(),
        );
        if (!mounted) return;
        if (result.requiresEmailConfirmation) {
          setState(() {
            _isSubmitting = false;
            _isSignUp = false;
            _passwordController.clear();
            _confirmPasswordController.clear();
            _infoMessage = result.message;
          });
          return;
        }
      } else {
        await _auth.signInWithEmailPassword(
          email: email,
          password: password,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = AuthService.mapAuthError(error);
        _isSubmitting = false;
      });
      return;
    }

    if (mounted) {
      setState(() => _isSubmitting = false);
    }
  }

  Future<void> _openPasswordResetDialog() async {
    final resetController = TextEditingController(
      text: _emailController.text.trim(),
    );
    String? dialogError;
    var sending = false;

    final sentEmail = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Reset Password'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Enter your account email and we will send a password reset link.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: resetController,
                    keyboardType: TextInputType.emailAddress,
                    enabled: !sending,
                    style: const TextStyle(color: AppTheme.textMain),
                    decoration: const InputDecoration(
                      labelText: 'Email Address',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                  ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      dialogError!,
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: sending ? null : () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: sending
                      ? null
                      : () async {
                          final email = resetController.text.trim();
                          final validation = _validateEmail(email);
                          if (validation != null) {
                            setDialogState(() => dialogError = validation);
                            return;
                          }
                          setDialogState(() {
                            sending = true;
                            dialogError = null;
                          });
                          try {
                            await _auth.sendPasswordReset(email: email);
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext, email);
                            }
                          } catch (error) {
                            setDialogState(() {
                              sending = false;
                              dialogError = AuthService.mapAuthError(error);
                            });
                          }
                        },
                  child: Text(sending ? 'Sending...' : 'Send Link'),
                ),
              ],
            );
          },
        );
      },
    );

    resetController.dispose();
    if (sentEmail != null && mounted) {
      setState(() {
        _errorMessage = null;
        _infoMessage =
            'Password reset instructions sent to $sentEmail if an account exists.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: AppTheme.pastelPeach,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.pastelPeachBorder),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(19),
                          child: Image.asset(
                            'assets/images/learnmate_app_icon.png',
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.auto_awesome_rounded,
                              color: AppTheme.primary,
                              size: 34,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Center(
                      child: LmTwoToneTitle(
                        leading: 'LearnMate ',
                        accent: 'AI',
                        fontSize: 28,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isSignUp
                          ? 'Create your study account to keep your PDFs synced safely.'
                          : 'Sign in to access your AI study workspace.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 22),
                    LmSegmentedPill(
                      firstLabel: 'Sign In',
                      secondLabel: 'Sign Up',
                      selectedIndex: _isSignUp ? 1 : 0,
                      onChanged: _switchMode,
                    ),
                    const SizedBox(height: 16),
                    if (_errorMessage != null) ...[
                      _AuthFeedbackBanner(
                        key: const Key('auth_error_banner'),
                        message: _errorMessage!,
                        isError: true,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_infoMessage != null) ...[
                      _AuthFeedbackBanner(
                        key: const Key('auth_info_banner'),
                        message: _infoMessage!,
                        isError: false,
                      ),
                      const SizedBox(height: 12),
                    ],
                    LmSurfaceCard(
                      color: AppTheme.surfaceElevated,
                      padding: const EdgeInsets.all(18),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_isSignUp) ...[
                              TextFormField(
                                key: const Key('auth_name_field'),
                                controller: _nameController,
                                enabled: !_isSubmitting,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.name],
                                style:
                                    const TextStyle(color: AppTheme.textMain),
                                decoration: const InputDecoration(
                                  labelText: 'Full Name (optional)',
                                  prefixIcon: Icon(Icons.person_outline_rounded),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                            TextFormField(
                              key: const Key('auth_email_field'),
                              controller: _emailController,
                              enabled: !_isSubmitting,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              autocorrect: false,
                              autofillHints: const [AutofillHints.email],
                              validator: _validateEmail,
                              style: const TextStyle(color: AppTheme.textMain),
                              decoration: const InputDecoration(
                                labelText: 'Email Address',
                                hintText: 'student@example.com',
                                prefixIcon: Icon(Icons.email_outlined),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              key: const Key('auth_password_field'),
                              controller: _passwordController,
                              enabled: !_isSubmitting,
                              obscureText: _obscurePassword,
                              textInputAction: _isSignUp
                                  ? TextInputAction.next
                                  : TextInputAction.done,
                              autofillHints: _isSignUp
                                  ? const [AutofillHints.newPassword]
                                  : const [AutofillHints.password],
                              validator: _validatePassword,
                              onFieldSubmitted: (_) {
                                if (!_isSignUp) _submit();
                              },
                              style: const TextStyle(color: AppTheme.textMain),
                              decoration: InputDecoration(
                                labelText: 'Password',
                                helperText: _isSignUp
                                    ? 'Minimum 8 characters with letters and numbers'
                                    : null,
                                prefixIcon: const Icon(Icons.lock_outline_rounded),
                                suffixIcon: IconButton(
                                  key: const Key('auth_password_visibility'),
                                  tooltip: _obscurePassword
                                      ? 'Show password'
                                      : 'Hide password',
                                  onPressed: _isSubmitting
                                      ? null
                                      : () => setState(
                                            () => _obscurePassword =
                                                !_obscurePassword,
                                          ),
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                  ),
                                ),
                              ),
                            ),
                            if (_isSignUp) ...[
                              const SizedBox(height: 14),
                              TextFormField(
                                key: const Key('auth_confirm_password_field'),
                                controller: _confirmPasswordController,
                                enabled: !_isSubmitting,
                                obscureText: _obscureConfirm,
                                textInputAction: TextInputAction.done,
                                autofillHints: const [AutofillHints.newPassword],
                                validator: _validateConfirmPassword,
                                onFieldSubmitted: (_) => _submit(),
                                style:
                                    const TextStyle(color: AppTheme.textMain),
                                decoration: InputDecoration(
                                  labelText: 'Confirm Password',
                                  prefixIcon:
                                      const Icon(Icons.lock_reset_rounded),
                                  suffixIcon: IconButton(
                                    key: const Key('auth_confirm_visibility'),
                                    tooltip: _obscureConfirm
                                        ? 'Show confirm password'
                                        : 'Hide confirm password',
                                    onPressed: _isSubmitting
                                        ? null
                                        : () => setState(
                                              () => _obscureConfirm =
                                                  !_obscureConfirm,
                                            ),
                                    icon: Icon(
                                      _obscureConfirm
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (!_isSignUp) ...[
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  key: const Key('auth_forgot_password_button'),
                                  onPressed: _isSubmitting
                                      ? null
                                      : _openPasswordResetDialog,
                                  child: const Text('Forgot password?'),
                                ),
                              ),
                            ] else
                              const SizedBox(height: 18),
                            ElevatedButton(
                              key: const Key('auth_submit_button'),
                              onPressed: _isSubmitting ? null : _submit,
                              child: _isSubmitting
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      _isSignUp ? 'Create Account' : 'Sign In',
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _isSignUp
                              ? 'Already have an account?'
                              : 'New to LearnMate AI?',
                          style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 13,
                          ),
                        ),
                        TextButton(
                          key: const Key('auth_toggle_mode_button'),
                          onPressed: _isSubmitting
                              ? null
                              : () => _switchMode(_isSignUp ? 0 : 1),
                          child: Text(
                            _isSignUp ? 'Sign In' : 'Create Account',
                          ),
                        ),
                      ],
                    ),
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

class _AuthFeedbackBanner extends StatelessWidget {
  final String message;
  final bool isError;

  const _AuthFeedbackBanner({
    super.key,
    required this.message,
    required this.isError,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor =
        isError ? AppTheme.danger.withValues(alpha: 0.08) : AppTheme.pastelMint;
    final borderColor = isError
        ? AppTheme.danger.withValues(alpha: 0.28)
        : AppTheme.pastelMintBorder;
    final fgColor = isError ? AppTheme.danger : AppTheme.success;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: fgColor,
            size: 19,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: isError ? AppTheme.danger : AppTheme.textMain,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
