import 'package:Auras/screen/screen/admin_dashboard_screen.dart';
import 'package:Auras/screen/screen/assigned_reports_screen.dart';
import 'package:Auras/screen/screen/forgotpassword_screen.dart';
import 'package:Auras/screen/screen/register_screen.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/service/sync_service.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoading = false;

  static final RegExp _emailRegex = RegExp(
    r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
  );

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Please enter Email';
    if (!_emailRegex.hasMatch(email)) {
      return 'Please enter a valid email address';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if ((value ?? '').trim().isEmpty) return 'Please enter Password';
    return null;
  }

  Future<void> _login() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate() || _isLoading) return;

    setState(() => _isLoading = true);
    try {
      final result = await ApiService.login(
        _emailController.text.trim(),
        _passwordController.text.trim(),
      );

      final token = result['token']?.toString() ?? '';
      final Map<String, dynamic> user = Map<String, dynamic>.from(
        result['user'],
      );
      final userId =
          int.tryParse((user['userId'] ?? user['id'] ?? 0).toString()) ?? 0;

      final role = (user['role'] ??
              user['Role'] ??
              user['roleName'] ??
              user['RoleName'] ??
              '')
          .toString()
          .trim()
          .toLowerCase();
      final userWithId = {...user, 'userId': userId, 'role': role};
      final fullName =
          userWithId['fullName']?.toString() ??
          userWithId['name']?.toString() ??
          userWithId['username']?.toString() ??
          '';
      final email = userWithId['email']?.toString() ?? '';
      final projectName =
          (userWithId['projectName'] ?? userWithId['ProjectName'] ?? '')
              .toString();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('isLoggedIn', true);
      await prefs.setString('userRole', role);
      await prefs.setInt('userId', userId);
      await prefs.setString('fullName', fullName);
      await prefs.setString('email', email);
      await prefs.setString('projectName', projectName);
      await prefs.setString('token', token);
      SyncService.startAutoSync();

      if (!mounted) return;
      final isGlobalAdminRole = role == 'admin' ||
          role == 'global admin' ||
          role == 'globaladmin' ||
          role == 'administrator';

      if (isGlobalAdminRole || role == 'manager' || role == 'surveyor') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => AdminDashboardScreen(user: userWithId),
          ),
        );
      } else if (role == 'client') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => AssignedReportsScreen(user: userWithId),
          ),
        );
      } else if (role == 'user') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => DashboardScreen(user: userWithId)),
        );
      } else {
        throw Exception('Unknown role: $role');
      }
    } catch (e) {
      if (!mounted) return;
      _showLoginProblem(_LoginProblem.from(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showLoginProblem(_LoginProblem problem) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        icon: CircleAvatar(
          radius: 26,
          backgroundColor: problem.color.withValues(alpha: 0.12),
          child: Icon(problem.icon, color: problem.color, size: 28),
        ),
        title: Text(problem.title, textAlign: TextAlign.center),
        content: Text(problem.message, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          if (problem.action == _LoginAction.register)
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RegisterScreen()),
                );
              },
              child: const Text('Register'),
            ),
          if (problem.action == _LoginAction.forgotPassword)
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ForgotPasswordScreen()),
                );
              },
              child: const Text('Forgot Password'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(problem.action == _LoginAction.none ? 'OK' : 'Try again'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF081A31), Color(0xFF174EA6), Color(0xFF6A5ACD)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: _loginCard(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _loginCard(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.20),
            blurRadius: 32,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0xFFEFF4FF),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(Icons.lock_rounded, color: Color(0xFF2563EB)),
            ),
            const SizedBox(height: 20),
            const Text(
              'Welcome Back',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: Color(0xFF10233F),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Sign in to continue your survey workflow.',
              style: TextStyle(color: Color(0xFF6B7890), fontSize: 14),
            ),
            const SizedBox(height: 26),
            TextFormField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              validator: _validateEmail,
              decoration: _inputDecoration(
                label: 'Email address',
                icon: Icons.alternate_email_rounded,
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              validator: _validatePassword,
              onFieldSubmitted: (_) => _login(),
              decoration: _inputDecoration(
                label: 'Password',
                icon: Icons.password_rounded,
                suffix: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_rounded,
                  ),
                  onPressed: () {
                    setState(() => _obscurePassword = !_obscurePassword);
                  },
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _isLoading
                    ? null
                    : () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ForgotPasswordScreen(),
                          ),
                        );
                      },
                child: const Text('Forgot Password?'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: _isLoading ? null : _login,
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.login_rounded),
                label: Text(_isLoading ? 'Signing in...' : 'Login'),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  "Don't have an account? ",
                  style: TextStyle(color: Color(0xFF6B7890)),
                ),
                TextButton(
                  onPressed: _isLoading
                      ? null
                      : () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RegisterScreen(),
                            ),
                          );
                        },
                  child: const Text('Register Here'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    required IconData icon,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFFF5F7FB),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFFD7DFEA)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFFD7DFEA)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Color(0xFFE11D48)),
      ),
    );
  }
}


enum _LoginAction { none, register, forgotPassword }

/// A clear, user-facing explanation of why login failed.
class _LoginProblem {
  final String title;
  final String message;
  final IconData icon;
  final Color color;
  final _LoginAction action;

  const _LoginProblem({
    required this.title,
    required this.message,
    required this.icon,
    required this.color,
    this.action = _LoginAction.none,
  });

  static const _notFound = _LoginProblem(
    title: 'Account not found',
    message:
        'No account is registered with this email. Check the email, or register a new account.',
    icon: Icons.person_search_outlined,
    color: Color(0xFF1E88E5),
    action: _LoginAction.register,
  );

  static const _wrongPassword = _LoginProblem(
    title: 'Incorrect password',
    message:
        'The password you entered is not correct. Try again, or reset it with Forgot Password.',
    icon: Icons.lock_outline_rounded,
    color: Color(0xFFE53935),
    action: _LoginAction.forgotPassword,
  );

  static const _pending = _LoginProblem(
    title: 'Waiting for approval',
    message:
        'Your registration was received and is waiting for admin approval. You can log in once it is approved.',
    icon: Icons.hourglass_top_rounded,
    color: Color(0xFFFB8C00),
  );

  static const _rejected = _LoginProblem(
    title: 'Registration not approved',
    message:
        'Your registration was not approved. Please contact your administrator.',
    icon: Icons.block_rounded,
    color: Color(0xFF757575),
  );

  static const _offline = _LoginProblem(
    title: 'No connection',
    message:
        'Cannot reach the server. Check mobile data or Wi-Fi and try again. If you are online, turn off Private DNS or any VPN / ad blocker.',
    icon: Icons.wifi_off_rounded,
    color: Color(0xFF546E7A),
  );

  factory _LoginProblem.from(Object error) {
    if (error is LoginFailure) {
      switch (error.code) {
        case 'user_not_found':
          return _notFound;
        case 'wrong_password':
          return _wrongPassword;
        case 'pending_approval':
          return _pending;
        case 'account_rejected':
          return _rejected;
      }
    }

    final text = error.toString();
    final lower = text.toLowerCase();

    // Also understand the older server messages.
    if (lower.contains('invalid email') || lower.contains('no account found')) {
      return _notFound;
    }
    if (lower.contains('invalid password') ||
        lower.contains('incorrect password') ||
        lower.contains('password hash')) {
      return _wrongPassword;
    }
    if (lower.contains('pending') || lower.contains('approval')) {
      return _pending;
    }
    if (lower.contains('rejected') || lower.contains('not approved')) {
      return _rejected;
    }
    if (lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('socketfailed') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection timed out') ||
        lower.contains('clientexception')) {
      return _offline;
    }

    final message = text
        .replaceFirst('Exception: Login error: ', '')
        .replaceFirst('Exception: ', '')
        .trim();
    return _LoginProblem(
      title: 'Login failed',
      message: message.isEmpty ? 'Something went wrong. Please try again.' : message,
      icon: Icons.error_outline_rounded,
      color: const Color(0xFFE53935),
    );
  }
}
