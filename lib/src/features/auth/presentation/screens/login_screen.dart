import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../core/utils/phone_utils.dart';
import '../../../../shared/widgets/brand_logo.dart';
import '../../../../shared/widgets/roadix_pressable.dart';
import '../../../../app/router/app_routes.dart';
import '../../../../app/router/route_guards.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../mechanic/presentation/screens/mechanic_home_screen.dart';
import '../../../motorist_home/presentation/screens/emergency_home_screen.dart';
import 'account_status_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  bool _isSignUp = false;
  String _selectedRole = 'motorist';
  String? _activeAction;
  bool _obscurePassword = true;
  String? _errorMessage;
  StreamSubscription<AuthState>? _authSubscription;
  bool _hasNavigated = false;

  bool get _isLoading => _activeAction != null;

  @override
  void initState() {
    super.initState();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen(
      (data) {
        if (data.session != null && mounted && !_hasNavigated) {
          _proceedBasedOnRole();
        }
      },
      onError: (Object err) {
        if (mounted) _showError(ErrorFormatter.format(err));
      },
    );
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _proceedBasedOnRole() async {
    if (_hasNavigated) return;
    final db = SupabaseService();
    final user = db.currentUser;
    if (user == null) return;

    var ctx = await db.getAccountContext();
    // Only bootstrap a missing profile row on initial sign-up / OAuth when no
    // profile exists yet; never override an active, suspended, or admin record.
    if (ctx == null || (ctx.isUnknownOrIncomplete && !ctx.isAdmin)) {
      final assignedRole =
          (_isSignUp && _selectedRole == 'mechanic' && !user.isAnonymous)
              ? 'mechanic'
              : 'motorist';
      final meta = user.userMetadata;
      final fullName = meta?['full_name'] as String? ??
          meta?['name'] as String? ??
          (_nameController.text.trim().isNotEmpty
              ? _nameController.text.trim()
              : user.email?.split('@').first ?? 'Motorist');
      try {
        await db.createOrUpdateProfile(
          fullName: fullName,
          phone: user.isAnonymous ? null : user.phone,
          role: assignedRole,
          avatarUrl: user.isAnonymous
              ? null
              : (meta?['avatar_url']?.toString() ??
                  meta?['picture']?.toString()),
        );
      } catch (_) {}
      ctx = await db.getAccountContext();
    }

    if (!mounted || _hasNavigated) return;
    _hasNavigated = true;

    if (ctx == null || !ctx.canAccessMobileExperience) {
      navigateRoot(
        context,
        route: AppRoutes.accountStatus,
        fallbackWidget: AccountStatusScreen(accountContext: ctx),
      );
      return;
    }

    if (ctx.isActiveMechanic) {
      navigateRoot(
        context,
        route: AppRoutes.mechanic,
        fallbackWidget: const MechanicHomeScreen(),
      );
    } else {
      navigateRoot(
        context,
        route: AppRoutes.home,
        fallbackWidget: const EmergencyHomeScreen(),
      );
    }
  }

  Future<void> _signInAsAnonymousGuest({String? phone}) async {
    if (_isLoading || _hasNavigated) return;
    setState(() {
      _activeAction = 'guest';
      _errorMessage = null;
    });
    try {
      HapticFeedback.mediumImpact();
      final db = SupabaseService();
      await db.signInAnonymously();
      db.setGuestCallbackPhone(phone);
      await db.createOrUpdateProfile(fullName: 'Guest Motorist');
      if (mounted) await _proceedBasedOnRole();
    } catch (e) {
      if (mounted) _showError(ErrorFormatter.format(e));
    } finally {
      if (mounted) setState(() => _activeAction = null);
    }
  }

  void _openGuestEmergencySheet() {
    if (_isLoading || _hasNavigated) return;
    HapticFeedback.mediumImpact();
    final guestPhoneController = TextEditingController();
    String? localError;
    bool isSubmitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
              decoration: const BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.slateBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Emergency Guest Dispatch',
                        style: TextStyle(
                          color: AppColors.chassisText,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close, color: AppColors.slateMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Enter an optional callback phone so the assigned mechanic can contact you on arrival.',
                    style: TextStyle(
                      color: AppColors.slateMuted,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: guestPhoneController,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Callback Mobile Number (Optional)',
                      hintText: '017XXXXXXXX',
                      prefixText: '+880 ',
                      prefixIcon: Icon(
                        Icons.phone_in_talk_outlined,
                        color: AppColors.slateMuted,
                        size: 20,
                      ),
                    ),
                  ),
                  if (localError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      localError!,
                      style: const TextStyle(
                        color: AppColors.crimsonHover,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: isSubmitting
                          ? null
                          : () async {
                              final rawPhone = guestPhoneController.text.trim();
                              String? normalized;
                              if (rawPhone.isNotEmpty) {
                                normalized = PhoneUtils.normalize(rawPhone);
                                if (!PhoneUtils.isValidBangladeshPhone(normalized)) {
                                  setSheetState(() {
                                    localError =
                                        'Enter a valid 11-digit Bangladesh number (01XXXXXXXXX).';
                                  });
                                  return;
                                }
                              }
                              setSheetState(() {
                                isSubmitting = true;
                                localError = null;
                              });
                              Navigator.pop(ctx);
                              await _signInAsAnonymousGuest(phone: normalized);
                            },
                      child: const Text('CONTINUE AS GUEST'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        guestPhoneController.dispose();
      });
    });
  }

  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  Future<void> _handleEmailAuth() async {
    if (_isLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final fullName = _nameController.text.trim();

    if (!_emailRegex.hasMatch(email)) {
      _showError('Please enter a valid email address.');
      return;
    }
    if (password.length < 6) {
      _showError('Password must be at least 6 characters.');
      return;
    }
    if (_isSignUp && fullName.length < 2) {
      _showError('Please enter your full name.');
      return;
    }

    setState(() {
      _activeAction = 'email';
      _errorMessage = null;
    });

    try {
      HapticFeedback.lightImpact();
      final db = SupabaseService();
      if (_isSignUp) {
        final res = await db.signUpWithEmail(
          email: email,
          password: password,
          fullName: fullName,
          role: _selectedRole,
        );
        if (res.session == null && res.user != null) {
          final hasIdentities = res.user!.identities?.isNotEmpty ?? false;
          if (mounted) {
            if (!hasIdentities) {
              setState(() {
                _isSignUp = false;
                _errorMessage =
                    'An account with this email already exists. Please sign in with its existing password or use Google Sign-In.';
              });
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Account created! Verify the confirmation email sent to $email before signing in.',
                  ),
                  backgroundColor: AppColors.emeraldDark,
                ),
              );
              setState(() {
                _isSignUp = false;
                _errorMessage =
                    'Verification required: open the confirmation link sent to $email before signing in.';
              });
            }
          }
          return;
        }
      } else {
        await db.signInWithEmail(email: email, password: password);
      }

      if (mounted) {
        await _proceedBasedOnRole();
      }
    } catch (e) {
      if (mounted) _showError(ErrorFormatter.format(e));
    } finally {
      if (mounted) setState(() => _activeAction = null);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    if (_isLoading) return;
    setState(() {
      _activeAction = 'google';
      _errorMessage = null;
    });

    try {
      HapticFeedback.lightImpact();
      final launched = await SupabaseService().signInWithGoogle();
      if (!launched && mounted) {
        _showError('Could not launch Google sign-in browser.');
      }
    } catch (e) {
      if (mounted) {
        _showError('Google Sign-In failed: ${ErrorFormatter.format(e)}');
      }
    } finally {
      if (mounted) setState(() => _activeAction = null);
    }
  }

  void _showError(String message) {
    setState(() => _errorMessage = message);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.porcelainBg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight - 40),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: AppColors.cardWhite,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.slateBorder),
                      ),
                      child: Center(
                        child: Image.asset(
                          'assets/images/logo.png',
                          width: 36,
                          height: 36,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.car_crash_outlined,
                            color: AppColors.caliperCrimson,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Center(
                    child: Text(
                      'ROADIX',
                      style: TextStyle(
                        color: AppColors.chassisText,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.2,
                        height: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Center(
                    child: Text(
                      'Rapid Highway Emergency Assistance',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.slateMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Quick Emergency Guest Access (Supabase Anonymous Auth)
                  RoadixPressable(
                    key: const Key('guest_access_btn'),
                    onTap: _isLoading ? null : _openGuestEmergencySheet,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.crimsonLight,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.crimsonBorder),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: const BoxDecoration(
                              color: AppColors.caliperCrimson,
                              shape: BoxShape.circle,
                            ),
                            child: _activeAction == 'guest'
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.flash_on,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Continue as Guest',
                                  style: TextStyle(
                                    color: AppColors.chassisText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Immediate anonymous emergency dispatch session',
                                  style: TextStyle(
                                    color: AppColors.crimsonHover,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: AppColors.crimsonHover,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Email & Password Card
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.cardWhite,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.slateBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _isSignUp
                              ? (_selectedRole == 'mechanic'
                                  ? 'Create Technician Account'
                                  : 'Create Motorist Account')
                              : 'Sign In with Email',
                          style: const TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 14),

                        if (_errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.crimsonLight,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.crimsonBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.error_outline,
                                  color: AppColors.crimsonHover,
                                  size: 16,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMessage!,
                                    style: const TextStyle(
                                      color: AppColors.crimsonHover,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        if (_isSignUp) ...[
                          const Text(
                            'Choose your account role (one role per account)',
                            style: TextStyle(
                              color: AppColors.slateMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: AppColors.porcelainBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.slateBorder),
                            ),
                            child: Row(
                              children: [
                                _buildRoleChip(
                                  chipKey: const Key('signup_role_motorist'),
                                  label: 'Motorist',
                                  icon: Icons.directions_car,
                                  selected: _selectedRole == 'motorist',
                                  onTap: () =>
                                      setState(() => _selectedRole = 'motorist'),
                                ),
                                _buildRoleChip(
                                  chipKey: const Key('signup_role_technician'),
                                  label: 'Technician',
                                  icon: Icons.build,
                                  selected: _selectedRole == 'mechanic',
                                  onTap: () =>
                                      setState(() => _selectedRole = 'mechanic'),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            key: const Key('signup_role_guidance'),
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: _selectedRole == 'mechanic'
                                  ? AppColors.asphaltBg
                                  : AppColors.porcelainBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _selectedRole == 'mechanic'
                                    ? AppColors.steelBorder
                                    : AppColors.slateBorder,
                              ),
                            ),
                            child: Text(
                              _selectedRole == 'mechanic'
                                  ? 'Mechanic accounts access the workshop dispatch console, NID & trade-license KYC, and earnings. Email & password registration is required.'
                                  : 'Motorist accounts request roadside rescue, track live mechanic ETA, and manage vehicles & payment wallets.',
                              style: TextStyle(
                                color: _selectedRole == 'mechanic'
                                    ? AppColors.industrialTextPrimary
                                    : AppColors.slateMuted,
                                fontSize: 11.5,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          TextField(
                            controller: _nameController,
                            textInputAction: TextInputAction.next,
                            style: const TextStyle(
                              color: AppColors.chassisText,
                              fontSize: 14,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Full Name',
                              prefixIcon: Icon(
                                Icons.person_outline,
                                color: AppColors.slateMuted,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          style: const TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 14,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Email Address',
                            prefixIcon: Icon(
                              Icons.email_outlined,
                              color: AppColors.slateMuted,
                              size: 20,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _handleEmailAuth(),
                          style: const TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 14,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(
                              Icons.lock_outline,
                              color: AppColors.slateMuted,
                              size: 20,
                            ),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                                color: AppColors.slateMuted,
                                size: 20,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: _isLoading ? null : _handleEmailAuth,
                            child: _activeAction == 'email'
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(_isSignUp ? 'CREATE ACCOUNT' : 'SIGN IN'),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Center(
                          child: TextButton(
                            onPressed: () => setState(() {
                              _isSignUp = !_isSignUp;
                              _errorMessage = null;
                            }),
                            child: Text(
                              _isSignUp
                                  ? 'Already have an account? Sign In'
                                  : 'Need a new account? Sign Up',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (!(_isSignUp && _selectedRole == 'mechanic'))
                    SizedBox(
                      height: 50,
                      child: OutlinedButton.icon(
                        key: const Key('google_signin_btn'),
                        onPressed: _isLoading ? null : _handleGoogleSignIn,
                        icon: _activeAction == 'google'
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const BrandLogo(brand: 'google', size: 20),
                        label: const Text(
                          'Continue with Google',
                          style: TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppColors.cardWhite,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRoleChip({
    required Key chipKey,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: '$label role',
        child: InkWell(
          key: chipKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: BoxDecoration(
                color: selected ? AppColors.cardWhite : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected
                        ? AppColors.caliperCrimson
                        : AppColors.slateMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: selected
                          ? AppColors.chassisText
                          : AppColors.slateMuted,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
