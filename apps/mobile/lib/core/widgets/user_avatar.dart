import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/app_colors.dart';
import 'app_widgets.dart';

// Photos are downloaded once per session and kept in memory.
final Map<String, Future<Uint8List?>> _avatarCache = {};

Future<Uint8List?> _loadAvatar(String path) {
  return _avatarCache.putIfAbsent(path, () async {
    try {
      return await Supabase.instance.client.storage.from('avatars').download(path);
    } catch (_) {
      return null;
    }
  });
}

void forgetAvatar(String? path) {
  if (path != null) _avatarCache.remove(path);
}

/// A person's profile photo, or their initials when they have none.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.name,
    this.avatarPath,
    this.size = 44,
  });

  final String name;
  final String? avatarPath;
  final double size;

  Widget _initials() => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.accentTint,
          borderRadius: BorderRadius.circular(size * 0.27),
        ),
        child: Text(
          initialsOf(name),
          style: TextStyle(
            color: AppColors.accentDark,
            fontWeight: FontWeight.w700,
            fontSize: size * 0.32,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final path = avatarPath;
    if (path == null) return _initials();
    return FutureBuilder<Uint8List?>(
      future: _loadAvatar(path),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null) return _initials();
        return ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.27),
          child: Image.memory(bytes, width: size, height: size, fit: BoxFit.cover),
        );
      },
    );
  }
}
