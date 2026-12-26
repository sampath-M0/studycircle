import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_colors.dart';
import 'share_screen.dart';

class _Item {
  const _Item({
    required this.title,
    required this.type,
    required this.url,
    required this.path,
    required this.assetPath,
  });

  final String title;
  final String type;
  final String? url;
  final String? path;
  final String? assetPath; // file in the private locker, if any
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    this.embedded = false,
  });

  final String groupId;
  final String groupName;
  final bool embedded; // true inside the group tabs: no app bar

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<_Item>> _items;

  @override
  void initState() {
    super.initState();
    _items = _load();
  }

  Future<List<_Item>> _load() async {
    final resources = await _sb
        .from('resources')
        .select('id, title, resource_type, source_url, deleted_at')
        .eq('group_id', widget.groupId)
        .order('created_at', ascending: false);
    final assets = await _sb
        .from('resource_assets')
        .select('resource_id, storage_path')
        .eq('group_id', widget.groupId);
    final placements = await _sb
        .from('resource_placements')
        .select('resource_id, subject_id, unit_id, topic_id')
        .eq('group_id', widget.groupId);
    final subjects = await _sb
        .from('subjects')
        .select('id, name')
        .eq('group_id', widget.groupId);
    final units = await _sb
        .from('units')
        .select('id, subject_id, title')
        .eq('group_id', widget.groupId);
    final topics = await _sb
        .from('topics')
        .select('id, unit_id, title')
        .eq('group_id', widget.groupId);

    final subjectName = {
      for (final s in subjects) s['id'] as String: s['name'] as String,
    };
    final unitById = {for (final u in units) u['id'] as String: u};
    final topicById = {for (final t in topics) t['id'] as String: t};

    String? pathFor(Map<String, dynamic> p) {
      final topicId = p['topic_id'] as String?;
      final unitId = p['unit_id'] as String?;
      final subjectId = p['subject_id'] as String?;
      if (topicId != null) {
        final t = topicById[topicId];
        final u = t == null ? null : unitById[t['unit_id'] as String];
        final s = u == null ? null : subjectName[u['subject_id'] as String];
        return [s, u?['title'], t?['title']].whereType<Object>().join(' › ');
      }
      if (unitId != null) {
        final u = unitById[unitId];
        final s = u == null ? null : subjectName[u['subject_id'] as String];
        return [s, u?['title']].whereType<Object>().join(' › ');
      }
      if (subjectId != null) return subjectName[subjectId];
      return null;
    }

    final assetByResource = <String, String>{};
    for (final a in assets) {
      assetByResource.putIfAbsent(
          a['resource_id'] as String, () => a['storage_path'] as String);
    }
    final pathByResource = <String, String?>{};
    for (final p in placements) {
      pathByResource.putIfAbsent(p['resource_id'] as String, () => pathFor(p));
    }

    return [
      for (final r in resources)
        if (r['deleted_at'] == null)
          _Item(
            title: r['title'] as String,
            type: r['resource_type'] as String,
            url: r['source_url'] as String?,
            path: pathByResource[r['id'] as String],
            assetPath: assetByResource[r['id'] as String],
          ),
    ];
  }

  void _reload() {
    setState(() {
      _items = _load();
    });
  }

  Future<void> _share() async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ShareScreen(
          groupId: widget.groupId,
          groupName: widget.groupName,
        ),
      ),
    );
    if (shared == true && mounted) _reload();
  }

  Future<void> _open(_Item item) async {
    try {
      var url = item.url;
      final path = item.assetPath;
      if (path != null) {
        // Files live in a private locker. The link works for 5 minutes only,
        // so someone removed from the group cannot keep using an old link.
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
    final body = Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder<List<_Item>>(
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
                      child: Text('Nothing shared yet. Share the first one.',
                          style: TextStyle(color: AppColors.muted)),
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
                                  '${_typeLabel(item.type)} · ${item.path ?? 'General feed'}',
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
                onPressed: _share,
                child: const Text('Share something'),
              ),
            ),
          ],
        ),
      );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: body,
    );
  }
}
