import '../../core/i18n/tr.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/link_utils.dart';

const _imageExtensions = ['jpg', 'jpeg', 'png', 'webp', 'gif'];
const _videoExtensions = ['mp4', 'm4v', 'mov', 'webm'];

/// Shows a shared item inside the app: photo, PDF, uploaded video,
/// YouTube video or web page. Nothing opens in another app by itself.
class ResourceViewerScreen extends StatelessWidget {
  const ResourceViewerScreen({
    super.key,
    required this.title,
    this.url,
    this.assetPath,
    this.body,
  });

  final String title;
  final String? url;
  final String? assetPath;
  final String? body; // text of a note

  Widget _body() {
    final text = body;
    if (assetPath == null && url == null && text != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: SelectableText(text,
            style: const TextStyle(fontSize: 16, height: 1.5)),
      );
    }
    final path = assetPath;
    if (path != null) {
      final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
      if (ext == 'pdf') {
        return _FileBytes(
          path: path,
          builder: (bytes) => PdfViewer.data(bytes, sourceName: path),
        );
      }
      if (_imageExtensions.contains(ext)) {
        return _FileBytes(
          path: path,
          builder: (bytes) => InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Center(child: Image.memory(bytes)),
          ),
        );
      }
      if (_videoExtensions.contains(ext)) return _VideoFile(path: path);
      return Center(child: Text(tr('This file type cannot be shown here.')));
    }
    final target = url;
    if (target == null) return Center(child: Text(tr('Nothing to show.')));
    final link = parseLink(target);
    if (link != null && link.provider == 'youtube' && link.providerId != null) {
      return _Youtube(videoId: link.providerId!, watchUrl: link.url);
    }
    return _WebPage(url: target);
  }

  @override
  Widget build(BuildContext context) {
    final external = url;
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
        actions: [
          if (external != null)
            IconButton(
              tooltip: tr('Open outside the app'),
              icon: const Icon(Icons.open_in_new),
              onPressed: () => launchUrl(Uri.parse(external),
                  mode: LaunchMode.externalApplication),
            ),
        ],
      ),
      body: _body(),
    );
  }
}

/// Downloads a file from the private locker (permission is checked with your
/// login) and shows it. No link is created, so nothing can be shared outside.
class _FileBytes extends StatefulWidget {
  const _FileBytes({required this.path, required this.builder});

  final String path;
  final Widget Function(Uint8List bytes) builder;

  @override
  State<_FileBytes> createState() => _FileBytesState();
}

class _FileBytesState extends State<_FileBytes> {
  late Future<Uint8List> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _load();
  }

  Future<Uint8List> _load() => Supabase.instance.client.storage
      .from('group-resources')
      .download(widget.path);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError || snap.data == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('Could not open the file.')),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _bytes = _load();
                    });
                  },
                  child: Text(tr('Try again')),
                ),
              ],
            ),
          );
        }
        return widget.builder(snap.data!);
      },
    );
  }
}

/// A video uploaded to the group, streamed from the private locker.
class _VideoFile extends StatefulWidget {
  const _VideoFile({required this.path});

  final String path;

  @override
  State<_VideoFile> createState() => _VideoFileState();
}

class _VideoFileState extends State<_VideoFile> {
  VideoPlayerController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      // A video needs a link that lasts while it plays and buffers.
      final url = await Supabase.instance.client.storage
          .from('group-resources')
          .createSignedUrl(widget.path, 3600);
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
      });
      await controller.play();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = tr('Could not play this video.');
        });
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_error != null) return Center(child: Text(_error!));
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio,
              child: VideoPlayer(controller),
            ),
          ),
        ),
        VideoProgressIndicator(
          controller,
          allowScrubbing: true,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        ),
        ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, value, _) => IconButton(
            iconSize: 48,
            tooltip: value.isPlaying ? tr('Pause') : tr('Play'),
            icon: Icon(value.isPlaying ? Icons.pause_circle : Icons.play_circle),
            onPressed: () {
              if (value.isPlaying) {
                controller.pause();
              } else {
                controller.play();
              }
            },
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// A YouTube link, played inside the app with the official player.
/// Some videos do not allow embedding, so there is always a way out.
class _Youtube extends StatefulWidget {
  const _Youtube({required this.videoId, required this.watchUrl});

  final String videoId;
  final String watchUrl;

  @override
  State<_Youtube> createState() => _YoutubeState();
}

class _YoutubeState extends State<_Youtube> {
  late final YoutubePlayerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = YoutubePlayerController.fromVideoId(
      videoId: widget.videoId,
      autoPlay: false,
      params: const YoutubePlayerParams(showFullscreenButton: true),
    );
  }

  @override
  void dispose() {
    _controller.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        YoutubePlayer(controller: _controller, aspectRatio: 16 / 9),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Some videos do not allow playing inside other apps.'),
                style: TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              TextButton(
                onPressed: () => launchUrl(Uri.parse(widget.watchUrl),
                    mode: LaunchMode.externalApplication),
                child: Text(tr('Open in YouTube')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Any other link, shown as a web page inside the app.
class _WebPage extends StatefulWidget {
  const _WebPage({required this.url});

  final String url;

  @override
  State<_WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<_WebPage> {
  late final WebViewController _controller;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) {
              setState(() {
                _progress = p;
              });
            }
          },
          // Only normal web addresses; no jumping into other apps.
          onNavigationRequest: (request) => request.url.startsWith('http')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _controller.canGoBack()) {
          await _controller.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Column(
        children: [
          if (_progress < 100) LinearProgressIndicator(value: _progress / 100),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
