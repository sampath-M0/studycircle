import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

/// Placeholder until the AI helper is built (the next big step).
class AiTab extends StatelessWidget {
  const AiTab({super.key, this.embedded = false, this.trailing});

  final bool embedded;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (!embedded)
          ScreenHeader(
            title: 'Group AI',
            subtitle: 'Answers use only this group’s materials',
            trailing: trailing,
          ),
        const Expanded(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'The AI helper is coming next. It will answer from your '
                'group’s notes, PDFs and links, and show the page as proof.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: 15),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
