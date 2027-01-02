import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/ask_text.dart';
import 'subject_screen.dart';

class _AcademicsData {
  const _AcademicsData({
    required this.usesPeriods,
    required this.labels,
    required this.periods,
    required this.subjects,
  });

  final bool usesPeriods;
  final Map<String, String> labels;
  final List<Map<String, dynamic>> periods;
  final List<Map<String, dynamic>> subjects;
}

class AcademicsScreen extends StatefulWidget {
  const AcademicsScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    required this.canEdit,
    this.embedded = false,
  });

  final String groupId;
  final String groupName;
  final bool canEdit;
  final bool embedded; // true inside the group tabs: no app bar

  @override
  State<AcademicsScreen> createState() => _AcademicsScreenState();
}

class _AcademicsScreenState extends State<AcademicsScreen> {
  final _sb = Supabase.instance.client;
  late Future<_AcademicsData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_AcademicsData> _load() async {
    final profile = await _sb
        .from('group_academic_profiles')
        .select('uses_periods, label_config')
        .eq('group_id', widget.groupId)
        .single();
    final raw = Map<String, dynamic>.from(profile['label_config'] as Map);
    final labels = raw.map((k, v) => MapEntry(k, v.toString()));
    final periods = await _sb
        .from('academic_periods')
        .select('id, title')
        .eq('group_id', widget.groupId)
        .order('sequence_no')
        .order('created_at');
    final subjects = await _sb
        .from('subjects')
        .select('id, period_id, name')
        .eq('group_id', widget.groupId)
        .order('sequence_no')
        .order('name');
    return _AcademicsData(
      usesPeriods: profile['uses_periods'] as bool,
      labels: labels,
      periods: List<Map<String, dynamic>>.from(periods),
      subjects: List<Map<String, dynamic>>.from(subjects),
    );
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
          ? tr('You do not have permission to do that.')
          : tr('Could not save: {0}', {'0': e.message}));
    } catch (e) {
      _snack(tr('Could not save: {0}', {'0': e}));
    }
  }

  Future<void> _addPeriod(_AcademicsData d) async {
    final title = await askText(context,
        title: tr('Add {0}', {'0': d.labels['period']}), label: tr('Name'), action: tr('Add'));
    if (title == null || title.isEmpty) return;
    await _save(() async {
      await _sb.from('academic_periods').insert({
        'group_id': widget.groupId,
        'title': title,
        'period_type': 'custom',
        'created_by': _sb.auth.currentUser?.id,
      });
    });
  }

  Future<void> _addSubject(_AcademicsData d, String periodId) async {
    final name = await askText(context,
        title: tr('Add {0}', {'0': d.labels['subject']}), label: tr('Name'), action: tr('Add'));
    if (name == null || name.isEmpty) return;
    await _save(() async {
      await _sb.from('subjects').insert({
        'group_id': widget.groupId,
        'period_id': periodId,
        'name': name,
        'created_by': _sb.auth.currentUser?.id,
      });
    });
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Text(
          text,
          style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.muted),
        ),
      );

  Widget _addButton(String label, VoidCallback onPressed) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: onPressed, child: Text(label)),
      );

  List<Widget> _subjectTiles(_AcademicsData d, String? periodId) {
    final rows = d.subjects.where((s) => s['period_id'] == periodId).toList();
    if (rows.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text(tr('Nothing here yet.'),
              style: TextStyle(color: AppColors.muted)),
        ),
      ];
    }
    return [
      for (final s in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _RowCard(
            title: s['name'] as String,
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => SubjectScreen(
                  groupId: widget.groupId,
                  groupName: widget.groupName,
                  subjectId: s['id'] as String,
                  subjectName: s['name'] as String,
                  unitLabel: d.labels['unit'] ?? tr('Unit'),
                  topicLabel: d.labels['topic'] ?? tr('Topic'),
                  canEdit: widget.canEdit,
                ),
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _content(_AcademicsData d) {
    final out = <Widget>[];
    if (!d.usesPeriods) {
      final periodId =
          d.periods.isEmpty ? null : d.periods.first['id'] as String;
      out.add(_heading('${d.labels['subject']}s'));
      out.addAll(_subjectTiles(d, periodId));
      if (widget.canEdit && periodId != null) {
        out.add(_addButton(tr('Add {0}', {'0': d.labels['subject']}),
            () => _addSubject(d, periodId)));
      }
      return out;
    }
    if (d.periods.isEmpty) {
      out.add(Text(
        widget.canEdit
            ? tr('No {0} yet. Add the first one.', {'0': d.labels['period']})
            : tr('The owner has not added anything yet.'),
        style: TextStyle(color: AppColors.muted),
      ));
    }
    for (final p in d.periods) {
      final pid = p['id'] as String;
      out.add(_heading(p['title'] as String));
      out.addAll(_subjectTiles(d, pid));
      if (widget.canEdit) {
        out.add(_addButton(tr('Add {0}', {'0': d.labels['subject']}), () => _addSubject(d, pid)));
      }
      out.add(const SizedBox(height: 12));
    }
    if (widget.canEdit) {
      out.add(_addButton(tr('Add {0}', {'0': d.labels['period']}), () => _addPeriod(d)));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final body = FutureBuilder<_AcademicsData>(
        future: _data,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
                child: Text(tr('Could not load academics.\n{0}', {'0': snap.error})));
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: _content(snap.data!),
          );
        },
      );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Academics')),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: body,
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({required this.title, required this.onTap});

  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Text(
            title,
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.ink),
          ),
        ),
      ),
    );
  }
}
