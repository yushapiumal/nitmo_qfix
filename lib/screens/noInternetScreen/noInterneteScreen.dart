import 'package:flutter/material.dart';

class NoInternetScreen extends StatefulWidget {
  static String routeName = "/no-internet";

  const NoInternetScreen({super.key});

  @override
  State<NoInternetScreen> createState() => _NoInternetScreenState();
}

class _NoInternetScreenState extends State<NoInternetScreen> {
  @override
  Widget build(BuildContext context) {
    return const Text('No Internet');
  }
}
