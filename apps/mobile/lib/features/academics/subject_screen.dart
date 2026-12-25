import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/ask_text.dart';
import 'topic_screen.dart';

class _SubjectData {
  const _SubjectData({required this.units, required this.topicsByUnit});

  final List<Map<String, dynamic>> units;
  final Map<String, List<Map<String, dynamic>>> topicsByUnit;
}

class SubjectScreen extends StatefulWidget {
  const SubjectScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.subjectId,
    required this.subjectName,
    required this.unitLabel,
    required this.topicLabel,
    required this.canEdit,
  });

  final String groupId;
  final String groupName;
  final String subjectId;
  final String subjectName;
  final String unitLabel;
  final String topicLabel;
  final bool canEdit;

  @override
  State<SubjectScreen> createState() => _SubjectScreenState();
}

class _SubjectScreenState extends State<SubjectScreen> {
  final _sb = Supabase.instance.client;
  late Future<_SubjectData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_SubjectData> _load() async {
    final unitRows = await _sb
        .from('units')
        .select('id, unit_number, title')
        .eq('subject_id', widget.subjectId)
        .order('unit_number');
    final units = List<Map<String, dynamic>>.from(unitRows);
    final topicRows = await _sb
        .from('topics')
        .select('id, unit_id, title')
        .eq('group_id', widget.groupId)
        .order('sequence_no')
        .order('created_at');
    final byUnit = <String, List<Map<String, dynamic>>>{};
    for (final t in topicRows) {
      byUnit.putIfAbsent(t['unit_id'] as String, () => []).add(t);
    }
    return _SubjectData(units: units, topicsByUnit: byUnit);
  }

  void _reload() {
    setState(() {
      _data = _load();
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) _reload();
    } on PostgrestException catch (e) {
      _snack(e.code == '42501'
          ? 'You do not have permission to do that.'
          : 'Could not save: ${e.message}');
    } catch (e) {
      _snack('Could not save: $e');
    }
  }

  Future<void> _addUnit(_SubjectData d) async {
    final title = await askText(context,
        title: 'Add ${widget.unitLabel}', label: 'Title', action: 'Add');
    if (title == null || title.isEmpty) return;
    var next = 1;
    for (final u in d.units) {
      final n = u['unit_number'] as int;
      if (n >= next) next = n + 1;
    }
    await _save(() async {
      await _sb.from('units').insert({
        'group_id': widget.groupId,
        'subject_id': widget.subjectId,
        'unit_number': next,
        'title': title,
        'created_by': _sb.auth.currentUser?.id,
      });
    });
  }

  Future<void> _addTopic(String unitId) async {
    final title = await askText(context,
        title: 'Add ${widget.topicLabel}', label: 'Title', action: 'Add');
    if (title == null || title.isEmpty) return;
    await _save(() async {
      await _sb.from('topics').insert({
        'group_id': widget.groupId,
        'unit_id': unitId,
        'title': title,
        'created_by': _sb.auth.currentUser?.id,
      });
    });
  }

  Widget _unitCard(_SubjectData d, Map<String, dynamic> u) {
    final id = u['id'] as String;
    final topics = d.topicsByUnit[id] ?? const <Map<String, dynamic>>[];
    final count = topics.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          title: Text(
            '${widget.unitLabel} ${u['unit_number']}: ${u['title']}',
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.ink),
          ),
          subtitle: Text(
            '$count ${widget.topicLabel.toLowerCase()}${count == 1 ? '' : 's'}',
            style: const TextStyle(color: AppColors.muted),
          ),
          children: [
            for (final t in topics)
              ListTile(
                title: Text(t['title'] as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => TopicScreen(
                      groupId: widget.groupId,
                      groupName: widget.groupName,
                      subjectId: widget.subjectId,
                      unitId: id,
                      topicId: t['id'] as String,
                      topicTitle: t['title'] as String,
                    ),
                  ),
                ),
              ),
            if (widget.canEdit)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 8),
                  child: TextButton(
                    onPressed: () => _addTopic(id),
                    child: Text('Add ${widget.topicLabel}'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.subjectName),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: FutureBuilder<_SubjectData>(
        future: _data,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Could not load.\n${snap.error}'));
          }
          final d = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (d.units.isEmpty)
                Text(
                  widget.canEdit
                      ? 'No ${widget.unitLabel.toLowerCase()}s yet. Add the first one.'
                      : 'Nothing has been added yet.',
                  style: const TextStyle(color: AppColors.muted),
                ),
              for (final u in d.units) _unitCard(d, u),
              if (widget.canEdit)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _addUnit(d),
                    child: Text('Add ${widget.unitLabel}'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
