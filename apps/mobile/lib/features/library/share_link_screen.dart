import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/link_utils.dart';

class _Tree {
  const _Tree({
    required this.usesPeriods,
    required this.labels,
    required this.periodTitles,
    required this.subjects,
    required this.units,
    required this.topics,
  });

  final bool usesPeriods;
  final Map<String, String> labels;
  final Map<String, String> periodTitles;
  final List<Map<String, dynamic>> subjects;
  final List<Map<String, dynamic>> units;
  final List<Map<String, dynamic>> topics;
}

class ShareLinkScreen extends StatefulWidget {
  const ShareLinkScreen({
    super.key,
    required this.groupId,
    required this.groupName,
  });

  final String groupId;
  final String groupName;

  @override
  State<ShareLinkScreen> createState() => _ShareLinkScreenState();
}

class _ShareLinkScreenState extends State<ShareLinkScreen> {
  final _sb = Supabase.instance.client;
  final _url = TextEditingController();
  final _title = TextEditingController();
  late Future<_Tree> _tree;
  String? _subjectId;
  String? _unitId;
  String? _topicId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tree = _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<_Tree> _load() async {
    final profile = await _sb
        .from('group_academic_profiles')
        .select('uses_periods, label_config')
        .eq('group_id', widget.groupId)
        .single();
    final labels = Map<String, dynamic>.from(profile['label_config'] as Map)
        .map((k, v) => MapEntry(k, v.toString()));
    final periods = await _sb
        .from('academic_periods')
        .select('id, title')
        .eq('group_id', widget.groupId);
    final subjects = await _sb
        .from('subjects')
        .select('id, period_id, name')
        .eq('group_id', widget.groupId)
        .order('name');
    final units = await _sb
        .from('units')
        .select('id, subject_id, unit_number, title')
        .eq('group_id', widget.groupId)
        .order('unit_number');
    final topics = await _sb
        .from('topics')
        .select('id, unit_id, title')
        .eq('group_id', widget.groupId)
        .order('title');
    return _Tree(
      usesPeriods: profile['uses_periods'] as bool,
      labels: labels,
      periodTitles: {
        for (final p in periods) p['id'] as String: p['title'] as String,
      },
      subjects: List<Map<String, dynamic>>.from(subjects),
      units: List<Map<String, dynamic>>.from(units),
      topics: List<Map<String, dynamic>>.from(topics),
    );
  }

  Future<void> _share() async {
    final link = parseLink(_url.text);
    if (link == null) {
      setState(() => _error = 'Enter a valid web address, like youtube.com/...');
      return;
    }
    final typed = _title.text.trim();
    final fallback = link.url.length > 200 ? link.url.substring(0, 200) : link.url;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final row = await _sb
          .from('resources')
          .insert({
            'group_id': widget.groupId,
            'created_by': _sb.auth.currentUser?.id,
            'resource_type': link.type,
            'title': typed.isEmpty ? fallback : typed,
            'source_url': link.url,
            'normalized_url': link.normalized,
            'provider': link.provider,
            'provider_id': link.providerId,
          })
          .select('id')
          .single();
      final Map<String, String?>? placement = _topicId != null
          ? {'topic_id': _topicId}
          : _unitId != null
              ? {'unit_id': _unitId}
              : _subjectId != null
                  ? {'subject_id': _subjectId}
                  : null;
      if (placement != null) {
        await _sb.from('resource_placements').insert({
          'group_id': widget.groupId,
          'resource_id': row['id'],
          ...placement,
        });
      }
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _error = e.code == '23505'
            ? 'This link was already shared in this group.'
            : 'Could not share: ${e.message}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not share: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Widget _dropdown({
    required Key key,
    required String label,
    required String? value,
    required List<DropdownMenuItem<String?>> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String?>(
        key: key,
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: items,
        onChanged: onChanged,
      ),
    );
  }

  List<Widget> _pickers(_Tree t) {
    final units = t.units.where((u) => u['subject_id'] == _subjectId).toList();
    final topics = t.topics.where((x) => x['unit_id'] == _unitId).toList();
    return [
      _dropdown(
        key: const ValueKey('subject'),
        label: t.labels['subject'] ?? 'Subject',
        value: _subjectId,
        items: [
          const DropdownMenuItem<String?>(
              value: null, child: Text('None (general feed)')),
          for (final s in t.subjects)
            DropdownMenuItem<String?>(
              value: s['id'] as String,
              child: Text(
                t.usesPeriods
                    ? '${t.periodTitles[s['period_id']] ?? ''} › ${s['name']}'
                    : '${s['name']}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) {
          setState(() {
            _subjectId = v;
            _unitId = null;
            _topicId = null;
          });
        },
      ),
      if (_subjectId != null && units.isNotEmpty)
        _dropdown(
          key: ValueKey('unit-$_subjectId'),
          label: t.labels['unit'] ?? 'Unit',
          value: _unitId,
          items: [
            const DropdownMenuItem<String?>(
                value: null, child: Text('Whole subject')),
            for (final u in units)
              DropdownMenuItem<String?>(
                value: u['id'] as String,
                child: Text(
                  '${t.labels['unit']} ${u['unit_number']}: ${u['title']}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            setState(() {
              _unitId = v;
              _topicId = null;
            });
          },
        ),
      if (_unitId != null && topics.isNotEmpty)
        _dropdown(
          key: ValueKey('topic-$_unitId'),
          label: t.labels['topic'] ?? 'Topic',
          value: _topicId,
          items: [
            const DropdownMenuItem<String?>(
                value: null, child: Text('Whole unit')),
            for (final x in topics)
              DropdownMenuItem<String?>(
                value: x['id'] as String,
                child: Text('${x['title']}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            setState(() {
              _topicId = v;
            });
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Share to ${widget.groupName}'),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: FutureBuilder<_Tree>(
        future: _tree,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Could not load.\n${snap.error}'));
          }
          final t = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Link (YouTube or any website)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'Title (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Where does it belong?',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.muted),
              ),
              const SizedBox(height: 8),
              ..._pickers(t),
              if (_error != null) ...[
                const SizedBox(height: 4),
                Text(_error!, style: const TextStyle(color: AppColors.error)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : _share,
                child: _busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Share with the group'),
              ),
            ],
          );
        },
      ),
    );
  }
}
