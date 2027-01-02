import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

class _Report {
  const _Report({
    required this.id,
    required this.targetType,
    required this.targetId,
    required this.reason,
    required this.preview,
    required this.reporter,
  });

  final String id;
  final String targetType;
  final String targetId;
  final String reason;
  final String preview;
  final String reporter;
}

/// Owners and admins review reports here: remove the content, or dismiss.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.groupId});

  final String groupId;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<_Report>> _reports;

  @override
  void initState() {
    super.initState();
    _reports = _load();
  }

  void _reload() {
    setState(() {
      _reports = _load();
    });
  }

  Future<List<_Report>> _load() async {
    final gid = widget.groupId;
    final rows = await _sb
        .from('content_reports')
        .select('id, target_type, target_id, reason, reporter_id')
        .eq('group_id', gid)
        .eq('status', 'open')
        .order('created_at', ascending: false);
    final messages =
        await _sb.from('group_messages').select('id, body').eq('group_id', gid);
    final resources =
        await _sb.from('resources').select('id, title').eq('group_id', gid);
    final profiles = await _sb.from('profiles').select('id, display_name');
    final bodies = {
      for (final m in messages) m['id'] as String: (m['body'] as String?) ?? '',
    };
    final titles = {
      for (final r in resources) r['id'] as String: r['title'] as String,
    };
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    return [
      for (final r in rows)
        _Report(
          id: r['id'] as String,
          targetType: r['target_type'] as String,
          targetId: r['target_id'] as String,
          reason: r['reason'] as String,
          reporter: names[r['reporter_id']] ?? tr('Member'),
          preview: switch (r['target_type']) {
            'message' => bodies[r['target_id']] ?? tr('(message not found)'),
            'resource' => titles[r['target_id']] ?? tr('(item not found)'),
            _ => names[r['target_id']] ?? tr('A member'),
          },
        ),
    ];
  }

  Future<void> _close(_Report r, String status) async {
    await _sb.from('content_reports').update({
      'status': status,
      'resolved_by': _sb.auth.currentUser?.id,
      'resolved_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', r.id);
  }

  Future<void> _removeContent(_Report r) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      if (r.targetType == 'message') {
        await _sb
            .from('group_messages')
            .update({'deleted_at': now}).eq('id', r.targetId);
      } else if (r.targetType == 'resource') {
        await _sb.from('resources').update({'deleted_at': now}).eq('id', r.targetId);
      } else {
        await _sb.rpc('remove_member',
            params: {'p_group': widget.groupId, 'p_user': r.targetId});
      }
      await _close(r, 'actioned');
      if (mounted) _reload();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Could not do that: {0}', {'0': e}))));
    }
  }

  Future<void> _dismiss(_Report r) async {
    try {
      await _close(r, 'dismissed');
      if (mounted) _reload();
    } catch (_) {}
  }

  String _reasonLabel(String reason) {
    switch (reason) {
      case 'spam':
        return tr('Spam');
      case 'harassment':
        return tr('Harassment');
      case 'inappropriate':
        return tr('Inappropriate');
      case 'copyright':
        return tr('Copyright');
      default:
        return tr('Other');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Reports')),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: FutureBuilder<List<_Report>>(
        future: _reports,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text(tr('Could not load.\n{0}', {'0': snap.error})));
          }
          final list = snap.data!;
          if (list.isEmpty) {
            return Center(
              child: Text(tr('No open reports.'),
                  style: TextStyle(color: AppColors.muted)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (_, i) {
              final r = list[i];
              final target = r.targetType == 'user'
                  ? 'person'
                  : r.targetType == 'resource'
                      ? tr('shared item')
                      : 'message';
              return AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.preview,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 4),
                    Text(
                      tr('{0} · reported {1} by {2}', {'0': _reasonLabel(r.reason), '1': target, '2': r.reporter}),
                      style: TextStyle(
                          fontSize: 13, color: AppColors.muted),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AppChip(
                          label: r.targetType == 'user'
                              ? tr('Remove member')
                              : tr('Delete it'),
                          onTap: () => _removeContent(r),
                        ),
                        AppChip(label: tr('Dismiss'), onTap: () => _dismiss(r)),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
