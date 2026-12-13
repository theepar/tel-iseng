import 'package:flutter/material.dart';

import '../../core/strings/app_strings.dart';

class MagmaAttribution extends StatelessWidget {
  const MagmaAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      AppStrings.magmaAttribution,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}
