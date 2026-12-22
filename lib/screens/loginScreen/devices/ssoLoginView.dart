import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qfix_nitmo_new/Constant/Slideanimation.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/helper/centauth_sso_service.dart';
import 'package:qfix_nitmo_new/screens/dashScreen/dashScreen.dart';

/// CentAuth Mobile SSO (OAuth 2.0 + PKCE) login screen for Mobile & Tablet.
///
/// Replaces the active login UI in [LoginScreen] while keeping the legacy
/// Firebase login screens (`mobileLogin.dart` / `tabletLogin.dart`) untouched.
class SsoLoginView extends StatefulWidget {
  final bool isTablet;

  const SsoLoginView({
    super.key,
    this.isTablet = false,
  });

  @override
  State<SsoLoginView> createState() => _SsoLoginViewState();
}

class _SsoLoginViewState extends State<SsoLoginView>
    with SingleTickerProviderStateMixin {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _tenantController =
      TextEditingController(text: CentAuthSsoService.defaultTenant);

  AnimationController? _animationController;
  bool _isLoading = false;

  String _errorMsg = '';
  bool _isPendingApproval = false;
  String _pendingMessage = '';
  SsoUser? _pendingUser;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _loadInitialState();
  }

  Future<void> _loadInitialState() async {
    final config = await CentAuthSsoService.loadSavedConnectionConfig();
    final pending = await CentAuthSsoService.loadPendingApprovalNotice();
    if (!mounted) return;

    final savedTenant = config['tenant'] ?? CentAuthSsoService.defaultTenant;

    setState(() {
      _tenantController.text =
          savedTenant.isNotEmpty ? savedTenant : CentAuthSsoService.defaultTenant;
      if (pending != null) {
        _isPendingApproval = true;
        _pendingMessage = (pending['message'] ?? '').toString();
        _pendingUser = pending['user'] as SsoUser?;
      }
    });
  }

  @override
  void dispose() {
    _animationController?.dispose();
    _tenantController.dispose();
    super.dispose();
  }

  void _showShortSnack(String message, {bool isError = true}) {
    if (!mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message.trim()),
          backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          showCloseIcon: true,
        ),
      );
  }

  Future<void> _startCentAuthSso() async {
    if (_isLoading) return;
    if (!_isPendingApproval && !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final tenant = _tenantController.text.trim().toLowerCase();

    FocusScope.of(context).unfocus();
    setState(() {
      _isLoading = true;
      _errorMsg = '';
    });

    final result = await CentAuthSsoService.signInWithSso(
      tenant: tenant,
    );

    if (!mounted) return;

    if (result.success && result.user != null) {
      setState(() {
        _isLoading = false;
        _isPendingApproval = false;
        _pendingMessage = '';
        _pendingUser = null;
      });
      Navigator.pushNamedAndRemoveUntil(
        context,
        DashScreen.routeName,
        (route) => false,
      );
      return;
    }

    if (result.isPending) {
      setState(() {
        _isLoading = false;
        _isPendingApproval = true;
        _pendingUser = result.user;
        _pendingMessage = result.message ??
            'Your account is pending administrator approval in QFix Settings.';
        _errorMsg = '';
      });
      return;
    }

    setState(() {
      _isLoading = false;
      if (!result.isCancelled) {
        _errorMsg = result.message ?? 'CentAuth SSO sign in failed.';
      }
    });

    if (!result.isCancelled && _errorMsg.isNotEmpty) {
      _showShortSnack(_errorMsg);
    }
  }

  Future<void> _resetPendingAccount() async {
    await CentAuthSsoService.clearPendingApprovalNotice();
    if (!mounted) return;
    setState(() {
      _isPendingApproval = false;
      _pendingMessage = '';
      _pendingUser = null;
      _errorMsg = '';
    });
  }

  Widget _buildPendingApprovalCard(double horizontalMargin) {
    final userDisplay = _pendingUser?.displayName ?? '';
    final userEmail = _pendingUser?.email ?? '';

    return Container(
      margin: EdgeInsets.symmetric(horizontal: horizontalMargin, vertical: 8),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.amber.shade400, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.amber.withOpacity(0.14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Icon(
              Icons.hourglass_top_rounded,
              color: Colors.amber.shade800,
              size: 32,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Account Pending Admin Approval',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.isTablet ? 22 : 18,
              fontWeight: FontWeight.w700,
              color: Colors.amber.shade900,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _pendingMessage.isNotEmpty
                ? _pendingMessage
                : 'Your account is pending administrator approval in QFix Settings → User Management.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.isTablet ? 15 : 14,
              height: 1.45,
              color: Colors.grey.shade800,
            ),
          ),
          if (userDisplay.isNotEmpty || userEmail.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  if (userDisplay.isNotEmpty)
                    Text(
                      userDisplay,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: Colors.black87,
                      ),
                    ),
                  if (userEmail.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      userEmail,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: widget.isTablet ? 52 : 48,
            child: ElevatedButton.icon(
              onPressed: _isLoading ? null : _startCentAuthSso,
              icon: _isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded, color: Colors.white),
              label: Text(
                _isLoading ? 'Checking...' : 'Check Approval Status',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: widget.isTablet ? 16 : 15,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: ColorsRes.purpalColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _isLoading ? null : _resetPendingAccount,
            child: const Text(
              'Sign in with a different account',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: ColorsRes.warmGreyColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final horizontalMargin =
        widget.isTablet ? screenWidth / 6 : screenWidth / 12;
    final logoWidth = widget.isTablet ? screenWidth / 7 : screenWidth / 4.5;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarIconBrightness: Brightness.dark,
      ),
      child: WillPopScope(
        onWillPop: () async => false,
        child: Scaffold(
          backgroundColor: ColorsRes.backgroundColor,
          appBar: AppBar(
            backgroundColor: ColorsRes.backgroundColor,
            shadowColor: Colors.transparent,
            elevation: 0,
            automaticallyImplyLeading: false,
          ),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 28),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        decoration: BoxDecoration(
                          borderRadius:
                              const BorderRadius.all(Radius.circular(12)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.grey.withOpacity(0.35),
                              spreadRadius: 4,
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.asset(
                            'assets/icon/qfix-logo.png',
                            width: logoWidth,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: horizontalMargin),
                        child: SlideAnimation(
                          position: 2,
                          itemCount: 8,
                          slideDirection: SlideDirection.fromRight,
                          animationController: _animationController,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                'Sign In with CentAuth',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: ColorsRes.purpalColor,
                                  fontSize: widget.isTablet ? 30 : 25,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'QFix Mobile Single Sign-On',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: ColorsRes.warmGreyColor,
                                  fontSize: widget.isTablet ? 16 : 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (_isPendingApproval)
                        _buildPendingApprovalCard(horizontalMargin)
                      else ...[
                        // Tenant Input
                        Container(
                          margin: EdgeInsets.symmetric(
                            horizontal: horizontalMargin,
                            vertical: 6,
                          ),
                          child: TextFormField(
                            controller: _tenantController,
                            enabled: !_isLoading,
                            textInputAction: TextInputAction.done,
                            onChanged: (_) => setState(() {
                              if (_errorMsg.isNotEmpty) _errorMsg = '';
                            }),
                            onFieldSubmitted: (_) => _startCentAuthSso(),
                            validator: (val) {
                              final v = (val ?? '').trim();
                              if (v.isEmpty) {
                                return 'Please enter your tenant name (e.g. wijaya)';
                              }
                              if (v.contains(' ')) {
                                return 'Tenant name cannot contain spaces';
                              }
                              return null;
                            },
                            decoration: InputDecoration(
                              prefixIcon: Icon(
                                Icons.business_rounded,
                                color: ColorsRes.purpalColor,
                              ),
                              labelText: 'Tenant',
                              hintText: 'e.g. wijaya',
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: ColorsRes.warmGreyColor,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: ColorsRes.purpalColor,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),

                        // Inline error banner (dismissible)
                        if (_errorMsg.isNotEmpty)
                          Container(
                            width: double.infinity,
                            margin: EdgeInsets.symmetric(
                              horizontal: horizontalMargin,
                              vertical: 8,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.red.shade50,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.red.shade300),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.error_outline_rounded,
                                  color: Colors.red.shade700,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMsg,
                                    style: TextStyle(
                                      color: Colors.red.shade900,
                                      fontSize: 13,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => setState(() => _errorMsg = ''),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: Colors.red.shade700,
                                  ),
                                ),
                              ],
                            ),
                          ),

                        const SizedBox(height: 14),

                        // Primary CentAuth SSO Sign-In Button
                        Container(
                          width: double.infinity,
                          height: widget.isTablet ? 56 : 52,
                          margin: EdgeInsets.symmetric(
                            horizontal: horizontalMargin,
                          ),
                          child: ElevatedButton.icon(
                            onPressed: _isLoading ? null : _startCentAuthSso,
                            icon: _isLoading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.verified_user_rounded,
                                    color: Colors.white,
                                  ),
                            label: Text(
                              _isLoading
                                  ? 'Signing in with CentAuth...'
                                  : 'Sign in with CentAuth SSO',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: widget.isTablet ? 18 : 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ColorsRes.purpalColor,
                              disabledBackgroundColor:
                                  ColorsRes.purpalColor.withOpacity(0.65),
                              elevation: 3,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: horizontalMargin,
                          ),
                          child: Text(
                            'Opens secure browser sign-in (OAuth 2.0 + PKCE) and returns automatically to QFix.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
