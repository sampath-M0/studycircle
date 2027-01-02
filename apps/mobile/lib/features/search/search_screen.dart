import '../../core/i18n/tr.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/open_resource.dart';
import '../../core/widgets/app_widgets.dart';
import '../groups/group_shell.dart';

class _Hit {
  const _Hit({
    required this.kind,
    required this.groupId,
    required this.groupName,
    required this.title,
    this.snippet,
    this.url,
    this.assetPath,
    this.body,
  });

  final String kind;
  final String groupId;
  final String groupName;
  final String title;
  final String? snippet;
  final String? url;
  final String? assetPath;
  final String? body;
}

const _sections = [
  ('Groups', ['group']),
  ('Study map', ['subject', 'unit', 'topic']),
  ('Shared items', ['link', 'video', 'pdf', 'image', 'note']),
  ('Messages', ['message']),
];

/// Searches groups, the study map, shared items and messages in your groups.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _sb = Supabase.instance.client;
  final _controller = TextEditingController();
  Timer? _debounce;
  List<_Hit> _hits = [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(text));
  }

  Future<void> _run(String text) async {
    final q = text.trim();
    if (q.length < 2) {
      if (mounted) {
        setState(() {
          _hits = [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _sb.rpc('search_all', params: {'p_query': q}) as List;
      if (!mounted || _controller.text.trim() != q) return; // an older search
      setState(() {
        _hits = [
          for (final r in rows)
            () {
              final m = Map<String, dynamic>.from(r as Map);
              return _Hit(
                kind: m['kind'] as String,
                groupId: m['group_id'] as String,
                groupName: m['group_name'] as String,
                title: m['title'] as String,
                snippet: m['snippet'] as String?,
                url: m['url'] as String?,
                assetPath: m['asset_path'] as String?,
                body: m['body'] as String?,
              );
            }(),
        ];
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = tr('Search failed: {0}', {'0': e});
        });
      }
    }
  }

  String _label(String kind) {
    switch (kind) {
      case 'group':
        return tr('Group');
      case 'subject':
        return tr('Subject');
      case 'unit':
        return tr('Unit');
      case 'topic':
        return tr('Topic');
      case 'message':
        return tr('Message');
      default:
        return typeLabel(kind);
    }
  }

  Future<void> _openGroup(_Hit h, int tab) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GroupShell(
          groupId: h.groupId,
          groupName: h.groupName,
          initialTab: tab,
        ),
      ),
    );
  }

  Future<void> _open(_Hit h) async {
    const items = ['link', 'video', 'pdf', 'image', 'note'];
    if (items.contains(h.kind)) {
      if (h.url != null || h.assetPath != null || h.body != null) {
        await openResource(context,
            url: h.url, assetPath: h.assetPath, title: h.title, body: h.body);
      } else {
        await _openGroup(h, 2);
      }
    } else if (h.kind == 'subject' || h.kind == 'unit' || h.kind == 'topic') {
      await _openGroup(h, 1);
    } else {
      await _openGroup(h, 0);
    }
  }

  Widget _card(_Hit h) {
    final snippet = h.snippet;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        onTap: () => _open(h),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(h.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            Text(
              h.kind == 'group' ? tr('Group') : '${_label(h.kind)} · ${h.groupName}',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            if (snippet != null && snippet.isNotEmpty && h.kind != 'group')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(snippet,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: AppColors.ink)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _results() {
    final q = _controller.text.trim();
    if (q.length < 2) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            tr('Search your groups, subjects, notes, links and messages.\nType at least 2 letters.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
        ),
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!));
    if (_hits.isEmpty) {
      return Center(
        child: Text(tr('Nothing found for "{0}".', {'0': q}),
            style: TextStyle(color: AppColors.muted)),
      );
    }
    final children = <Widget>[];
    for (final section in _sections) {
      final hits = _hits.where((h) => section.$2.contains(h.kind)).toList();
      if (hits.isEmpty) continue;
      children.add(SectionLabel(section.$1));
      children.addAll(hits.map(_card));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: children,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: tr('Search'),
              leading: IconButton(
                tooltip: tr('Back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: TextField(
                controller: _controller,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onChanged,
                onSubmitted: _run,
                decoration: InputDecoration(
                  hintText: tr('Search'),
                  prefixIcon: const Icon(Icons.search),
                  filled: true,
                  fillColor: AppColors.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.chipBorder),
                  ),
                ),
              ),
            ),
            Expanded(child: _results()),
          ],
        ),
      ),
    );
  }
}
