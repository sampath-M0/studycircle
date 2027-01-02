import '../i18n/tr.dart';
import 'package:flutter/material.dart';

import '../../features/viewer/resource_viewer.dart';

String typeLabel(String type) {
  switch (type) {
    case 'pdf':
      return tr('PDF');
    case 'image':
      return tr('Photo');
    case 'video':
      return tr('Video');
    case 'link':
      return tr('Link');
    case 'note':
      return tr('Note');
    default:
      return type.isEmpty ? '' : type[0].toUpperCase() + type.substring(1);
  }
}

/// Opens a shared item inside the app (photo, PDF, video, YouTube, web page).
Future<void> openResource(
  BuildContext context, {
  String? url,
  String? assetPath,
  String? title,
  String? body,
}) async {
  if (url == null && assetPath == null && body == null) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ResourceViewerScreen(
        title: title ?? tr('Viewer'),
        url: url,
        assetPath: assetPath,
        body: body,
      ),
    ),
  );
}
