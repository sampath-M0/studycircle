import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/user_avatar.dart';

/// Shows someone else's profile (people you share a group with only).
Future<void> showProfileSheet(
  BuildContext context, {
  required String userId,
  String? role,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final row = await Supabase.instance.client
        .from('profiles')
        .select('display_name, about, avatar_path')
        .eq('id', userId)
        .maybeSingle();
    if (!context.mounted) return;
    final name = (row?['display_name'] as String?) ?? tr('Member');
    final about = (row?['about'] as String?) ?? '';
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(
                name: name,
                avatarPath: row?['avatar_path'] as String?,
                size: 80,
              ),
              const SizedBox(height: 12),
              Text(name,
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              if (role != null)
                Text(tr(role[0].toUpperCase() + role.substring(1)),
                    style: TextStyle(fontSize: 13, color: AppColors.muted)),
              const SizedBox(height: 12),
              Text(
                about.isEmpty ? tr('No bio yet.') : about,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 15,
                    color: about.isEmpty ? AppColors.muted : AppColors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not load the profile: {0}', {'0': e}))));
  }
}
