import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/moderation.dart';
import 'reports_screen.dart';

class _Member {
  const _Member({
    required this.userId,
    required this.name,
    required this.role,
  });

  final String userId;
  final String name;
  final String role;
}

class _Info {
  const _Info({
    required this.members,
    required this.membersCanEdit,
    required this.openReports,
  });

  final List<_Member> members;
  final bool membersCanEdit;
  final int openReports;
}

class MembersTab extends StatefulWidget {
  const MembersTab({
    super.key,
    required this.groupId,
    required this.myRole,
    required this.onChanged,
  });

  final String groupId;
  final String? myRole;
  final VoidCallback onChanged; // the group page reloads its own info

  @override
  State<MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<MembersTab> {
  final _sb = Supabase.instance.client;
  late Future<_Info> _info;

  String get _me => _sb.auth.currentUser?.id ?? '';
  bool get _isOwner => widget.myRole == 'owner';
  bool get _isAdmin => _isOwner || widget.myRole == 'admin';

  @override
  void initState() {
    super.initState();
    _info = _load();
  }

  void _reload() {
    setState(() {
      _info = _load();
    });
    widget.onChanged();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<_Info> _load() async {
    final gid = widget.groupId;
    final rows = await _sb
        .from('group_members')
        .select('user_id, role, status')
        .eq('group_id', gid);
    final profiles = await _sb.from('profiles').select('id, display_name');
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    const order = {'owner': 0, 'admin': 1, 'member': 2};
    final members = [
      for (final r in rows)
        if (r['status'] == 'active')
          _Member(
            userId: r['user_id'] as String,
            name: names[r['user_id']] ?? 'Member',
            role: r['role'] as String,
          ),
    ]..sort((a, b) => (order[a.role] ?? 3).compareTo(order[b.role] ?? 3));
    final group = await _sb
        .from('study_groups')
        .select('members_can_edit_structure')
        .eq('id', gid)
        .single();
    var open = 0;
    if (_isAdmin) {
      final reports = await _sb
          .from('content_reports')
          .select('id')
          .eq('group_id', gid)
          .eq('status', 'open');
      open = reports.length;
    }
    return _Info(
      members: members,
      membersCanEdit: group['members_can_edit_structure'] as bool,
      openReports: open,
    );
  }

  Future<void> _memberActions(_Member m) async {
    if (m.userId == _me) return;
    final canRemove = _isOwner || (_isAdmin && m.role == 'member');
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isOwner && m.role != 'owner')
              ListTile(
                  title: const Text('Make owner'),
                  onTap: () => Navigator.pop(ctx, 'owner')),
            if (_isOwner && m.role != 'admin')
              ListTile(
                  title: const Text('Make admin'),
                  onTap: () => Navigator.pop(ctx, 'admin')),
            if (_isOwner && m.role != 'member')
              ListTile(
                  title: const Text('Make member'),
                  onTap: () => Navigator.pop(ctx, 'member')),
            if (canRemove)
              ListTile(
                  title: const Text('Remove from group'),
                  onTap: () => Navigator.pop(ctx, 'remove')),
            ListTile(
                title: const Text('Report'),
                onTap: () => Navigator.pop(ctx, 'report')),
            ListTile(
                title: Text('Block ${m.name}'),
                onTap: () => Navigator.pop(ctx, 'block')),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      switch (choice) {
        case 'owner':
        case 'admin':
        case 'member':
          await _sb.rpc('set_member_role', params: {
            'p_group': widget.groupId,
            'p_user': m.userId,
            'p_role': choice,
          });
          _reload();
        case 'remove':
          final yes = await confirmDialog(context,
              title: 'Remove ${m.name}?',
              message: 'They lose access to this group straight away.',
              action: 'Remove');
          if (!yes) return;
          await _sb.rpc('remove_member',
              params: {'p_group': widget.groupId, 'p_user': m.userId});
          _reload();
        case 'report':
          await showReportSheet(context,
              groupId: widget.groupId, targetType: 'user', targetId: m.userId);
        case 'block':
          if (await blockUser(context, m.userId)) {
            _snack('Blocked. You will not see their messages.');
          }
      }
    } on PostgrestException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Could not do that: $e');
    }
  }

  Future<void> _setMembersCanEdit(bool value) async {
    try {
      await _sb
          .from('study_groups')
          .update({'members_can_edit_structure': value}).eq('id', widget.groupId);
      _reload();
    } catch (e) {
      _snack('Could not change the setting: $e');
    }
  }

  Future<void> _createInvite() async {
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
      _snack('Could not create the invite: $e');
    }
  }

  Future<void> _leave() async {
    final yes = await confirmDialog(context,
        title: 'Leave this group?',
        message: 'You can join again later with a new invite code.',
        action: 'Leave');
    if (!yes) return;
    try {
      await _sb.rpc('leave_group', params: {'p_group': widget.groupId});
      if (mounted) Navigator.of(context).pop();
    } on PostgrestException catch (e) {
      _snack(e.message.contains('at least one owner')
          ? 'Make someone else an owner before you leave.'
          : e.message);
    } catch (e) {
      _snack('Could not leave: $e');
    }
  }

  Future<void> _deleteGroup() async {
    final yes = await confirmDialog(context,
        title: 'Delete this group?',
        message: 'Everyone loses access to its chat, files and study map.',
        action: 'Delete');
    if (!yes) return;
    try {
      await _sb.rpc('delete_group', params: {'p_group': widget.groupId});
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      _snack('Could not delete the group: $e');
    }
  }

  Widget _memberCard(_Member m) {
    final me = m.userId == _me;
    return AppCard(
      onTap: me ? null : () => _memberActions(m),
      child: Row(
        children: [
          AppAvatar(initialsOf(m.name)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${m.name}${me ? ' (you)' : ''}',
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink),
            ),
          ),
          Text(
            m.role[0].toUpperCase() + m.role.substring(1),
            style: const TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Info>(
      future: _info,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: Text('Could not load.\n${snap.error}'));
        }
        final info = snap.data!;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          children: [
            for (final m in info.members)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _memberCard(m),
              ),
            if (_isAdmin) ...[
              const SectionLabel('Group settings'),
              AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Members can edit the study map',
                      style: TextStyle(fontSize: 15)),
                  subtitle: const Text('Otherwise only owners and admins can',
                      style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  value: info.membersCanEdit,
                  onChanged: _setMembersCanEdit,
                ),
              ),
              const SizedBox(height: 12),
              AppButton(
                label: info.openReports > 0
                    ? 'Reports (${info.openReports})'
                    : 'Reports',
                onPressed: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => ReportsScreen(groupId: widget.groupId),
                    ),
                  );
                  if (mounted) _reload();
                },
              ),
              const SizedBox(height: 12),
              AppButton(label: 'Create invite code', onPressed: _createInvite),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _leave,
                child: const Text('Leave group'),
              ),
            ),
            if (_isOwner)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _deleteGroup,
                  child: const Text('Delete group',
                      style: TextStyle(color: AppColors.error)),
                ),
              ),
          ],
        );
      },
    );
  }
}
