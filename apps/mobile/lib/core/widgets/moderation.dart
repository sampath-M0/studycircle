import '../i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_colors.dart';

const _reasons = {
  'spam': 'Spam',
  'harassment': 'Harassment or bullying',
  'inappropriate': 'Inappropriate content',
  'copyright': 'Copyright problem',
  'other': 'Something else',
};

/// Asks why, then sends a report to the group's owners and admins.
/// targetType is 'message', 'resource' or 'user'.
Future<void> showReportSheet(
  BuildContext context, {
  required String groupId,
  required String targetType,
  required String targetId,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final reason = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.all(16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tr('Why are you reporting this?'),
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink),
              ),
            ),
          ),
          for (final r in _reasons.entries)
            ListTile(
              title: Text(tr(r.value)),
              onTap: () => Navigator.pop(ctx, r.key),
            ),
        ],
      ),
    ),
  );
  if (reason == null) return;
  try {
    final sb = Supabase.instance.client;
    await sb.from('content_reports').insert({
      'group_id': groupId,
      'reporter_id': sb.auth.currentUser?.id,
      'target_type': targetType,
      'target_id': targetId,
      'reason': reason,
    });
    messenger.showSnackBar(
      SnackBar(content: Text(tr('Thanks. The group admins will review it.'))),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not send the report: {0}', {'0': e}))));
  }
}

/// A yes/no question. Returns true only when the person confirms.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Hides a person's messages from you (they are not told).
Future<bool> blockUser(BuildContext context, String userId) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final sb = Supabase.instance.client;
    await sb.from('user_blocks').insert({
      'blocker_id': sb.auth.currentUser?.id,
      'blocked_id': userId,
    });
    return true;
  } on PostgrestException catch (e) {
    if (e.code == '23505') return true; // already blocked
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not block: {0}', {'0': e.message}))));
    return false;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not block: {0}', {'0': e}))));
    return false;
  }
}
