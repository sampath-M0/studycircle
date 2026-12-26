import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

String typeLabel(String type) {
  switch (type) {
    case 'pdf':
      return 'PDF';
    case 'image':
      return 'Photo';
    case 'video':
      return 'Video';
    case 'link':
      return 'Link';
    case 'note':
      return 'Note';
    default:
      return type.isEmpty ? '' : type[0].toUpperCase() + type.substring(1);
  }
}

/// Opens a link, or a file from the private locker.
/// File links work for 5 minutes only, so an old link cannot be reused.
Future<void> openResource(
  BuildContext context, {
  String? url,
  String? assetPath,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    var target = url;
    if (assetPath != null) {
      target = await Supabase.instance.client.storage
          .from('group-resources')
          .createSignedUrl(assetPath, 300);
    }
    if (target == null) return;
    final ok =
        await launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication);
    if (!ok) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not open it.')));
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Could not open it: $e')));
  }
}
