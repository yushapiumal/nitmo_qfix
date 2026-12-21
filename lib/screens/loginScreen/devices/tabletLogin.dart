import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:qfix_nitmo_new/Constant/Slideanimation.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';
import 'package:qfix_nitmo_new/l10n/app_localizations.dart';
import 'package:qfix_nitmo_new/screens/dashScreen/dashScreen.dart';

class TabletLogin extends StatefulWidget {
  const TabletLogin({super.key});

  @override
  State<TabletLogin> createState() => _TabletLoginState();
}

class _TabletLoginState extends State<TabletLogin>
    with SingleTickerProviderStateMixin {
  final formKey = GlobalKey<FormState>();

  bool _isSignUpMode = false;
  bool _obscureTextPassword = true;
  bool _obscureConfirmPassword = true;
  AnimationController? _animationController;
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController =
      TextEditingController();
  String errorMsg = "";
  String infoMsg = "";
  bool isPendingNotice = false;
  bool loader = false;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000));
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  @override
  void dispose() {
    _animationController!.dispose();
    usernameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  void _toggleAuthMode() {
    if (loader) return;
    setState(() {
      _isSignUpMode = !_isSignUpMode;
      errorMsg = "";
      infoMsg = "";
      isPendingNotice = false;
      passwordController.clear();
      confirmPasswordController.clear();
    });
  }

  Widget showUsername() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 45),
      child: TextFormField(
        validator: (val) {
          if (!_isSignUpMode) return null;
          if ((val ?? '').trim().isEmpty) {
            return 'Please enter your username';
          }
          return null;
        },
        onChanged: (_) {
          if (errorMsg.isNotEmpty || infoMsg.isNotEmpty) {
            setState(() {
              errorMsg = "";
              infoMsg = "";
              isPendingNotice = false;
            });
          }
        },
        controller: usernameController,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          errorStyle: const TextStyle(fontSize: 18),
          contentPadding: EdgeInsets.symmetric(
            vertical: MediaQuery.of(context).size.height / 60,
            horizontal: MediaQuery.of(context).size.height / 60,
          ),
          hintStyle: TextStyle(
              color: ColorsRes.purpalColor,
              fontSize: 18,
              fontWeight: FontWeight.normal),
          labelStyle: const TextStyle(
              color: ColorsRes.warmGreyColor,
              fontSize: 18,
              fontWeight: FontWeight.normal),
          filled: false,
          focusColor: ColorsRes.black,
          focusedBorder: OutlineInputBorder(
            gapPadding: 0.0,
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: ColorsRes.warmGreyColor),
          ),
          border: OutlineInputBorder(
            gapPadding: 0.0,
            borderRadius: BorderRadius.circular(14),
            borderSide:
                const BorderSide(color: ColorsRes.warmGreyColor, width: 1),
          ),
          labelText: 'Username',
          hintText: 'e.g. Kamal, Yushan',
        ),
      ),
    );
  }

  Widget showEmail() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 45),
      child: SlideAnimation(
        position: 3,
        itemCount: 10,
        slideDirection: SlideDirection.fromRight,
        animationController: _animationController,
        child: TextFormField(
          validator: (val) {
            final v = (val ?? '').trim();
            if (v.isEmpty) {
              return 'Please enter your email address';
            }
            if (!v.contains('@') || !v.contains('.')) {
              return AppLocalizations.of(context)!.errorEmail;
            }
            return null;
          },
          onChanged: (_) {
            if (errorMsg.isNotEmpty || infoMsg.isNotEmpty) {
              setState(() {
                errorMsg = "";
                infoMsg = "";
                isPendingNotice = false;
              });
            }
          },
          controller: emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            errorStyle: const TextStyle(fontSize: 18),
            contentPadding: EdgeInsets.symmetric(
              vertical: MediaQuery.of(context).size.height / 60,
              horizontal: MediaQuery.of(context).size.height / 60,
            ),
            hintStyle: TextStyle(
                color: ColorsRes.purpalColor,
                fontSize: 18,
                fontWeight: FontWeight.normal),
            labelStyle: const TextStyle(
                color: ColorsRes.warmGreyColor,
                fontSize: 18,
                fontWeight: FontWeight.normal),
            filled: false,
            focusColor: ColorsRes.black,
            focusedBorder: OutlineInputBorder(
              gapPadding: 0.0,
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(
                color: ColorsRes.warmGreyColor,
              ),
            ),
            border: OutlineInputBorder(
              gapPadding: 0.0,
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(
                color: ColorsRes.warmGreyColor,
                width: 1,
              ),
            ),
            labelText: 'Email',
            hintText: 'user@gmail.com',
          ),
        ),
      ),
    );
  }

  Widget showPassword() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 45),
      child: SlideAnimation(
        position: 4,
        itemCount: 10,
        slideDirection: SlideDirection.fromRight,
        animationController: _animationController,
        child: TextFormField(
          validator: (val) {
            if (val == null || val.isEmpty) {
              return AppLocalizations.of(context)!.errorPassword;
            }
            if (_isSignUpMode && val.length < 6) {
              return 'Password must be at least 6 characters';
            }
            return null;
          },
          onChanged: (_) {
            if (errorMsg.isNotEmpty || infoMsg.isNotEmpty) {
              setState(() {
                errorMsg = "";
                infoMsg = "";
                isPendingNotice = false;
              });
            }
          },
          onFieldSubmitted: (_) {
            if (!_isSignUpMode) submitAuth();
          },
          obscureText: _obscureTextPassword,
          controller: passwordController,
          keyboardType: TextInputType.text,
          textInputAction:
              _isSignUpMode ? TextInputAction.next : TextInputAction.done,
          decoration: InputDecoration(
            errorStyle: const TextStyle(fontSize: 18),
            contentPadding: EdgeInsets.symmetric(
              vertical: MediaQuery.of(context).size.height / 60,
              horizontal: MediaQuery.of(context).size.height / 60,
            ),
            hintStyle: TextStyle(
                color: ColorsRes.purpalColor,
                fontSize: 18,
                fontWeight: FontWeight.normal),
            labelStyle: const TextStyle(
                color: ColorsRes.warmGreyColor,
                fontSize: 18,
                fontWeight: FontWeight.normal),
            filled: false,
            focusColor: ColorsRes.black,
            focusedBorder: OutlineInputBorder(
              gapPadding: 0.0,
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(
                color: ColorsRes.warmGreyColor,
              ),
            ),
            border: OutlineInputBorder(
              gapPadding: 0.0,
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(
                color: ColorsRes.warmGreyColor,
                width: 1,
              ),
            ),
            labelText: AppLocalizations.of(context)!.password,
            hintText: "",
            suffixIcon: GestureDetector(
              onTap: () {
                setState(() {
                  _obscureTextPassword = !_obscureTextPassword;
                });
              },
              child: Icon(
                _obscureTextPassword ? Icons.visibility_off : Icons.visibility,
                color: ColorsRes.black,
                size: 30,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget showConfirmPassword() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 45),
      child: TextFormField(
        validator: (val) {
          if (!_isSignUpMode) return null;
          if (val == null || val.isEmpty) {
            return 'Please confirm your password';
          }
          if (val != passwordController.text) {
            return 'Passwords do not match';
          }
          return null;
        },
        onFieldSubmitted: (_) => submitAuth(),
        obscureText: _obscureConfirmPassword,
        controller: confirmPasswordController,
        keyboardType: TextInputType.text,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          errorStyle: const TextStyle(fontSize: 18),
          contentPadding: EdgeInsets.symmetric(
            vertical: MediaQuery.of(context).size.height / 60,
            horizontal: MediaQuery.of(context).size.height / 60,
          ),
          hintStyle: TextStyle(
              color: ColorsRes.purpalColor,
              fontSize: 18,
              fontWeight: FontWeight.normal),
          labelStyle: const TextStyle(
              color: ColorsRes.warmGreyColor,
              fontSize: 18,
              fontWeight: FontWeight.normal),
          filled: false,
          focusColor: ColorsRes.black,
          focusedBorder: OutlineInputBorder(
            gapPadding: 0.0,
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: ColorsRes.warmGreyColor),
          ),
          border: OutlineInputBorder(
            gapPadding: 0.0,
            borderRadius: BorderRadius.circular(14),
            borderSide:
                const BorderSide(color: ColorsRes.warmGreyColor, width: 1),
          ),
          labelText: 'Confirm Password',
          suffixIcon: GestureDetector(
            onTap: () {
              setState(() {
                _obscureConfirmPassword = !_obscureConfirmPassword;
              });
            },
            child: Icon(
              _obscureConfirmPassword ? Icons.visibility_off : Icons.visibility,
              color: ColorsRes.black,
              size: 30,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showApprovalWelcomeDialog(AppUserProfile profile) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.verified_user_rounded,
                  color: Colors.green.shade700, size: 26),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Account Approved!',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your signup request has been approved by the Administrator. You can now use the Wijaya Holding Inventory app.',
              style: TextStyle(fontSize: 15, height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Username: ${profile.username}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Assigned Role: ${profile.role.displayLabel}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: Colors.green.shade900,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Continue to App'),
          ),
        ],
      ),
    );
  }

  Future<void> submitAuth() async {
    if (loader) return;
    if (!formKey.currentState!.validate()) return;

    FocusScope.of(context).unfocus();
    setState(() {
      loader = true;
      errorMsg = "";
      infoMsg = "";
      isPendingNotice = false;
    });

    if (_isSignUpMode) {
      final result = await FirebaseAuthHelper.signUpWithEmailAndPassword(
        username: usernameController.text.trim(),
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;

      if (result.success) {
        setState(() {
          loader = false;
          _isSignUpMode = false;
          passwordController.clear();
          confirmPasswordController.clear();
          infoMsg =
              'Signup request sent to Admin! Once approved, sign in with your email and password.';
        });
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade800),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Waiting for Admin Approval',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: const Text(
              'Your account request has been sent to the Admin Dashboard. After the Admin reviews your request and sets your role, you will be notified on your first login.',
              style: TextStyle(fontSize: 15, height: 1.4),
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      } else {
        setState(() {
          loader = false;
          errorMsg = result.errorMessage ?? 'Sign up failed. Please try again.';
        });
      }
      return;
    }

    // Login mode
    final result = await FirebaseAuthHelper.signInWithEmailAndPassword(
      email: emailController.text.trim(),
      password: passwordController.text,
    );

    if (!mounted) return;

    if (result.success && result.profile != null) {
      if (result.justApproved) {
        await _showApprovalWelcomeDialog(result.profile!);
        if (!mounted) return;
      }
      Navigator.pushNamedAndRemoveUntil(
        context,
        DashScreen.routeName,
        (route) => false,
      );
    } else {
      setState(() {
        loader = false;
        isPendingNotice = result.isPendingApproval;
        errorMsg = result.errorMessage ?? 'Sign in failed. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarIconBrightness: Brightness.light,
      ),
      child: WillPopScope(
        onWillPop: () async => false,
        child: Scaffold(
          backgroundColor: ColorsRes.backgroundColor,
          appBar: AppBar(
            backgroundColor: ColorsRes.backgroundColor,
            shadowColor: Colors.transparent,
            automaticallyImplyLeading: false,
          ),
          body: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Form(
                  key: formKey,
                  child: Column(
                    children: [
                      Container(
                        margin: EdgeInsets.only(
                          top: MediaQuery.of(context).size.height / 14,
                        ),
                        decoration: BoxDecoration(
                          borderRadius:
                              const BorderRadius.all(Radius.circular(10)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.grey.withOpacity(0.5),
                              spreadRadius: 5,
                              blurRadius: 7,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/icon/qfix-logo.png',
                          width: MediaQuery.of(context).size.width / 8,
                        ),
                      ),
                      Align(
                        alignment: Alignment.topLeft,
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: MediaQuery.of(context).size.width / 16,
                            left: MediaQuery.of(context).size.height / 22,
                            right: MediaQuery.of(context).size.height / 22,
                          ),
                          child: SlideAnimation(
                            position: 2,
                            itemCount: 10,
                            slideDirection: SlideDirection.fromRight,
                            animationController: _animationController,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isSignUpMode
                                      ? 'Sign Up'
                                      : AppLocalizations.of(context)!.login,
                                  textAlign: TextAlign.start,
                                  style: TextStyle(
                                    color: ColorsRes.purpalColor,
                                    fontSize: 28,
                                    fontWeight: FontWeight.normal,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _isSignUpMode
                                      ? 'Request Wijaya Holding Staff Account'
                                      : 'Wijaya Holding Inventory',
                                  style: const TextStyle(
                                    color: ColorsRes.warmGreyColor,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: MediaQuery.of(context).size.height / 35),
                      if (infoMsg.isNotEmpty)
                        Container(
                          width: double.infinity,
                          margin: EdgeInsets.symmetric(
                            horizontal: MediaQuery.of(context).size.width / 12,
                            vertical: 8,
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.green.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.green.shade300),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.check_circle_outline,
                                  color: Colors.green.shade700, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  infoMsg,
                                  style: TextStyle(
                                    color: Colors.green.shade900,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (errorMsg.isNotEmpty)
                        Container(
                          width: double.infinity,
                          margin: EdgeInsets.symmetric(
                            horizontal: MediaQuery.of(context).size.width / 12,
                            vertical: 8,
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isPendingNotice
                                ? Colors.amber.shade50
                                : Colors.red.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isPendingNotice
                                  ? Colors.amber.shade400
                                  : Colors.red.shade200,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isPendingNotice
                                    ? Icons.hourglass_top_rounded
                                    : Icons.error_outline,
                                color: isPendingNotice
                                    ? Colors.amber.shade900
                                    : Colors.red.shade700,
                                size: 22,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  errorMsg,
                                  style: TextStyle(
                                    color: isPendingNotice
                                        ? Colors.amber.shade900
                                        : Colors.red.shade800,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_isSignUpMode) showUsername(),
                      showEmail(),
                      const SizedBox(height: 1),
                      showPassword(),
                      if (_isSignUpMode) showConfirmPassword(),
                      if (!_isSignUpMode) ...[
                        SizedBox(
                            height: MediaQuery.of(context).size.height / 70),
                        GestureDetector(
                          onTap: () {
                            Fluttertoast.showToast(
                              msg: AppLocalizations.of(context)!
                                  .contactAdministrator,
                              toastLength: Toast.LENGTH_LONG,
                            );
                          },
                          child: Align(
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: MediaQuery.of(context).size.height / 99,
                                right: MediaQuery.of(context).size.width / 12,
                              ),
                              child: Text(
                                AppLocalizations.of(context)!.forgotPassword,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: ColorsRes.purpalColor,
                                  fontSize: 18,
                                  fontWeight: FontWeight.normal,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      SizedBox(height: MediaQuery.of(context).size.height / 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          loader
                              ? const Center(
                                  child: CircularProgressIndicator(
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        Colors.blue),
                                  ),
                                )
                              : const SizedBox(),
                          const SizedBox(width: 20),
                          SlideAnimation(
                            position: 6,
                            itemCount: 10,
                            slideDirection: SlideDirection.fromRight,
                            animationController: _animationController,
                            child: Align(
                              alignment: Alignment.topRight,
                              child: GestureDetector(
                                onTap: loader ? null : submitAuth,
                                child: Container(
                                  margin: EdgeInsets.only(
                                      right: MediaQuery.of(context).size.width /
                                          15),
                                  padding: EdgeInsets.all(
                                    MediaQuery.of(context).size.width / 40,
                                  ),
                                  decoration: BoxDecoration(
                                      color: ColorsRes.secondaryButton,
                                      shape: BoxShape.circle),
                                  child: const Icon(Icons.arrow_forward,
                                      color: ColorsRes.black),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _isSignUpMode
                                ? 'Already have an account? '
                                : "Don't have an account? ",
                            style: const TextStyle(
                              color: ColorsRes.greyColor,
                              fontSize: 17,
                            ),
                          ),
                          GestureDetector(
                            onTap: _toggleAuthMode,
                            child: Text(
                              _isSignUpMode ? 'Login' : 'Sign Up',
                              style: TextStyle(
                                color: ColorsRes.purpalColor,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
