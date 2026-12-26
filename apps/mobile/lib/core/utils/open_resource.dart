import 'package:flutter/material.dart';

import '../../features/viewer/resource_viewer.dart';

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

/// Opens a shared item inside the app (photo, PDF, video, YouTube, web page).
Future<void> openResource(
  BuildContext context, {
  String? url,
  String? assetPath,
  String? title,
}) async {
  if (url == null && assetPath == null) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ResourceViewerScreen(
        title: title ?? 'Viewer',
        url: url,
        assetPath: assetPath,
      ),
    ),
  );
}
