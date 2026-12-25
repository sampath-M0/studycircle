import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_colors.dart';
import '../library/share_screen.dart';

class _TopicItem {
  const _TopicItem({
    required this.title,
    required this.type,
    required this.url,
    required this.assetPath,
  });

  final String title;
  final String type;
  final String? url;
  final String? assetPath;
}

/// Everything shared in one topic, plus a button to share more right here.
class TopicScreen extends StatefulWidget {
  const TopicScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.subjectId,
    required this.unitId,
    required this.topicId,
    required this.topicTitle,
  });

  final String groupId;
  final String groupName;
  final String subjectId;
  final String unitId;
  final String topicId;
  final String topicTitle;

  @override
  State<TopicScreen> createState() => _TopicScreenState();
}

class _TopicScreenState extends State<TopicScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<_TopicItem>> _items;

  @override
  void initState() {
    super.initState();
    _items = _load();
  }

  Future<List<_TopicItem>> _load() async {
    final placements = await _sb
        .from('resource_placements')
        .select('resource_id')
        .eq('topic_id', widget.topicId);
    final ids = {for (final p in placements) p['resource_id'] as String};
    if (ids.isEmpty) return [];
    final resources = await _sb
        .from('resources')
        .select('id, title, resource_type, source_url, deleted_at')
        .eq('group_id', widget.groupId)
        .order('created_at', ascending: false);
    final assets = await _sb
        .from('resource_assets')
        .select('resource_id, storage_path')
        .eq('group_id', widget.groupId);
    final assetBy = <String, String>{};
    for (final a in assets) {
      assetBy.putIfAbsent(
          a['resource_id'] as String, () => a['storage_path'] as String);
    }
    return [
      for (final r in resources)
        if (r['deleted_at'] == null && ids.contains(r['id']))
          _TopicItem(
            title: r['title'] as String,
            type: r['resource_type'] as String,
            url: r['source_url'] as String?,
            assetPath: assetBy[r['id'] as String],
          ),
    ];
  }

  void _reload() {
    setState(() {
      _items = _load();
    });
  }

  Future<void> _shareHere() async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ShareScreen(
          groupId: widget.groupId,
          groupName: widget.groupName,
          initialSubjectId: widget.subjectId,
          initialUnitId: widget.unitId,
          initialTopicId: widget.topicId,
        ),
      ),
    );
    if (shared == true && mounted) _reload();
  }

  Future<void> _open(_TopicItem item) async {
    try {
      var url = item.url;
      final path = item.assetPath;
      if (path != null) {
        // The link works for 5 minutes only, so old links cannot be reused.
        url = await _sb.storage
            .from('group-resources')
            .createSignedUrl(path, 300);
      }
      if (url == null) return;
      final ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open it.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open it: $e')),
        );
      }
    }
  }

  String _typeLabel(String type) {
    switch (type) {
      case 'pdf':
        return 'PDF';
      case 'image':
        return 'Photo';
      case 'video':
        return 'Video';
      case 'link':
        return 'Link';
      default:
        return type.isEmpty ? '' : type[0].toUpperCase() + type.substring(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.topicTitle),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder<List<_TopicItem>>(
                future: _items,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return Center(
                        child: Text('Could not load.\n${snap.error}'));
                  }
                  final items = snap.data!;
                  if (items.isEmpty) {
                    return const Center(
                      child: Text(
                        'Nothing here yet. Tap Share here to add the first one.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.muted),
                      ),
                    );
                  }
                  return ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final item = items[i];
                      return Material(
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: AppColors.border),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _open(item),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _typeLabel(item.type),
                                  style: const TextStyle(
                                      color: AppColors.muted, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _shareHere,
                child: const Text('Share here'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
