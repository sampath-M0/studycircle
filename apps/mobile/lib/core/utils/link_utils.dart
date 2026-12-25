/// A web address cleaned up for sharing, plus a key used to spot repeats.
class ParsedLink {
  const ParsedLink({
    required this.url,
    required this.normalized,
    required this.provider,
    required this.type,
    this.providerId,
  });

  final String url; // cleaned address to open
  final String normalized; // same key for the same page, used to detect repeats
  final String provider; // 'youtube' or 'web'
  final String? providerId; // YouTube video id
  final String type; // 'video' or 'link'
}

/// Returns null when the text is not a usable web address.
ParsedLink? parseLink(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  var host = uri.host.toLowerCase();
  if (host.startsWith('www.')) host = host.substring(4);
  if (!host.contains('.')) return null;

  String? videoId;
  if (host == 'youtu.be' && uri.pathSegments.isNotEmpty) {
    videoId = uri.pathSegments.first;
  } else if (host == 'youtube.com' ||
      host == 'm.youtube.com' ||
      host == 'music.youtube.com') {
    if (uri.path == '/watch') {
      videoId = uri.queryParameters['v'];
    } else if (uri.pathSegments.length >= 2 &&
        (uri.pathSegments.first == 'shorts' ||
            uri.pathSegments.first == 'embed')) {
      videoId = uri.pathSegments[1];
    }
  }
  if (videoId != null && videoId.isNotEmpty) {
    return ParsedLink(
      url: 'https://www.youtube.com/watch?v=$videoId',
      normalized: 'youtube:$videoId',
      provider: 'youtube',
      providerId: videoId,
      type: 'video',
    );
  }

  // Other pages: drop tracking parameters and the #fragment.
  final keys = uri.queryParameters.keys.where((k) {
    final lower = k.toLowerCase();
    return !lower.startsWith('utm_') && lower != 'fbclid' && lower != 'gclid';
  }).toList()
    ..sort();
  final keep = <String, String>{
    for (final k in keys) k: uri.queryParameters[k] ?? '',
  };
  var path = uri.path;
  if (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path == '/') path = '';
  final query = keep.isEmpty
      ? ''
      : '?${keep.entries.map((e) => '${e.key}=${e.value}').join('&')}';
  final clean = Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
    queryParameters: keep.isEmpty ? null : keep,
  ).toString();
  return ParsedLink(
    url: clean,
    normalized: 'web:$host$path$query',
    provider: 'web',
    type: 'link',
  );
}
