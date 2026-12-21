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

  bool _obscureTextPassword = true;
  AnimationController? _animationController;
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  String errorMsg = "";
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
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Widget showEmail() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 40),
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
            if (errorMsg.isNotEmpty) {
              setState(() => errorMsg = "");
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
            hintText: 'user@wijayaholding.com',
          ),
        ),
      ),
    );
  }

  Widget showPassword() {
    return Container(
      margin: EdgeInsets.symmetric(
          horizontal: MediaQuery.of(context).size.width / 12,
          vertical: MediaQuery.of(context).size.width / 40),
      child: SlideAnimation(
        position: 4,
        itemCount: 10,
        slideDirection: SlideDirection.fromRight,
        animationController: _animationController,
        child: TextFormField(
          validator: (val) {
            if (val != null && val.isNotEmpty) {
              return null;
            }
            return AppLocalizations.of(context)!.errorPassword;
          },
          onChanged: (_) {
            if (errorMsg.isNotEmpty) {
              setState(() => errorMsg = "");
            }
          },
          onFieldSubmitted: (_) => login(),
          obscureText: _obscureTextPassword,
          controller: passwordController,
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

  Future<void> login() async {
    if (loader) return;
    if (!formKey.currentState!.validate()) return;

    FocusScope.of(context).unfocus();
    setState(() {
      loader = true;
      errorMsg = "";
    });

    final result = await FirebaseAuthHelper.signInWithEmailAndPassword(
      email: emailController.text.trim(),
      password: passwordController.text,
    );

    if (!mounted) return;

    if (result.success) {
      Navigator.pushNamedAndRemoveUntil(
        context,
        DashScreen.routeName,
        (route) => false,
      );
    } else {
      setState(() {
        loader = false;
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
                          top: MediaQuery.of(context).size.height / 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.all(Radius.circular(10)),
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
                            top: MediaQuery.of(context).size.width / 12,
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
                                  AppLocalizations.of(context)!.login,
                                  textAlign: TextAlign.start,
                                  style: TextStyle(
                                    color: ColorsRes.purpalColor,
                                    fontSize: 28,
                                    fontWeight: FontWeight.normal,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Wijaya Holding Inventory',
                                  style: TextStyle(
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
                      SizedBox(height: MediaQuery.of(context).size.height / 25),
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
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.error_outline,
                                  color: Colors.red.shade700, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  errorMsg,
                                  style: TextStyle(
                                    color: Colors.red.shade800,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      showEmail(),
                      const SizedBox(height: 1),
                      showPassword(),
                      SizedBox(height: MediaQuery.of(context).size.height / 60),
                      GestureDetector(
                        onTap: () {
                          Fluttertoast.showToast(
                            msg: AppLocalizations.of(context)!.contactAdministrator,
                            toastLength: Toast.LENGTH_LONG,
                          );
                        },
                        child: SlideAnimation(
                          position: 5,
                          itemCount: 10,
                          slideDirection: SlideDirection.fromRight,
                          animationController: _animationController,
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
                      ),
                      SizedBox(height: MediaQuery.of(context).size.height / 20),
                      Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              loader
                                  ? const Center(
                                      child: CircularProgressIndicator(
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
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
                                    onTap: loader ? null : login,
                                    child: Container(
                                      margin: EdgeInsets.only(
                                          right: MediaQuery.of(context)
                                                  .size
                                                  .width /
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
                        ],
                      ),
                      SizedBox(height: MediaQuery.of(context).size.height / 25),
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
