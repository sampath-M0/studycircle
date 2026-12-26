import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

class _Member {
  const _Member({required this.name, required this.role});

  final String name;
  final String role;
}

class MembersTab extends StatefulWidget {
  const MembersTab({super.key, required this.groupId, required this.canInvite});

  final String groupId;
  final bool canInvite;

  @override
  State<MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<MembersTab> {
  final _sb = Supabase.instance.client;
  late Future<List<_Member>> _members;

  @override
  void initState() {
    super.initState();
    _members = _load();
  }

  Future<List<_Member>> _load() async {
    final me = _sb.auth.currentUser?.id;
    final rows = await _sb
        .from('group_members')
        .select('user_id, role, status')
        .eq('group_id', widget.groupId);
    final profiles = await _sb.from('profiles').select('id, display_name');
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    const order = {'owner': 0, 'admin': 1, 'member': 2};
    final list = [
      for (final r in rows)
        if (r['status'] == 'active')
          _Member(
            name: '${names[r['user_id']] ?? 'Member'}${r['user_id'] == me ? ' (you)' : ''}',
            role: r['role'] as String,
          ),
    ]..sort((a, b) => (order[a.role] ?? 3).compareTo(order[b.role] ?? 3));
    return list;
  }

  Future<void> _createInvite() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final token = await _sb.rpc('create_invite',
          params: {'p_group': widget.groupId}) as String;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Invite code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                token,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
              const SizedBox(height: 12),
              const Text(
                'Valid for 7 days. Share it only with people you trust.',
                style: TextStyle(color: AppColors.muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: token));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Copy and close'),
            ),
          ],
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Could not create the invite: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: FutureBuilder<List<_Member>>(
            future: _members,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(child: Text('Could not load.\n${snap.error}'));
              }
              final list = snap.data!;
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (_, i) {
                  final m = list[i];
                  return AppCard(
                    child: Row(
                      children: [
                        AppAvatar(initialsOf(m.name)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(m.name,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink)),
                        ),
                        Text(
                          m.role[0].toUpperCase() + m.role.substring(1),
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.muted),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        if (widget.canInvite)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: AppButton(label: 'Create invite code', onPressed: _createInvite),
          ),
      ],
    );
  }
}
