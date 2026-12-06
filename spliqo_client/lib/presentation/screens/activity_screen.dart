import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';

/// Blank Activity screen placeholder for the Activity navigation tab.
class ActivityScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(AppStrings.activityTitle),
      ),
      body: const SizedBox.expand(),
    );
  }
}
