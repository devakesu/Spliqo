import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';

/// Blank Activity screen placeholder for the Activity navigation tab.
class ActivityScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      appBar: SpliqoTabHeader(
        title: AppStrings.activityTitle,
        subtitle: 'Your splits & settlements',
      ),
      body: SizedBox.expand(),
    );
  }
}
