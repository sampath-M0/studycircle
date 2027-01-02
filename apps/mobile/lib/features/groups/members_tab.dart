import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/moderation.dart';
import '../../core/widgets/user_avatar.dart';
import '../profile/profile_screen.dart';
import '../profile/profile_sheet.dart';
import 'reports_screen.dart';

class _Member {
  const _Member({
    required this.userId,
    required this.name,
    required this.role,
    this.avatarPath,
  });

  final String userId;
  final String name;
  final String role;
  final String? avatarPath;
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
    final profiles =
        await _sb.from('profiles').select('id, display_name, avatar_path');
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    final avatars = {
      for (final p in profiles) p['id'] as String: p['avatar_path'] as String?,
    };
    const order = {'owner': 0, 'admin': 1, 'member': 2};
    final members = [
      for (final r in rows)
        if (r['status'] == 'active')
          _Member(
            userId: r['user_id'] as String,
            name: names[r['user_id']] ?? tr('Member'),
            role: r['role'] as String,
            avatarPath: avatars[r['user_id']],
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
            ListTile(
                title: Text(tr('View profile')),
                onTap: () => Navigator.pop(ctx, 'profile')),
            if (_isOwner && m.role != 'owner')
              ListTile(
                  title: Text(tr('Make owner')),
                  onTap: () => Navigator.pop(ctx, 'owner')),
            if (_isOwner && m.role != 'admin')
              ListTile(
                  title: Text(tr('Make admin')),
                  onTap: () => Navigator.pop(ctx, 'admin')),
            if (_isOwner && m.role != 'member')
              ListTile(
                  title: Text(tr('Make member')),
                  onTap: () => Navigator.pop(ctx, 'member')),
            if (canRemove)
              ListTile(
                  title: Text(tr('Remove from group')),
                  onTap: () => Navigator.pop(ctx, 'remove')),
            ListTile(
                title: Text(tr('Report')),
                onTap: () => Navigator.pop(ctx, 'report')),
            ListTile(
                title: Text(tr('Block {0}', {'0': m.name})),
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
              title: tr('Remove {0}?', {'0': m.name}),
              message: tr('They lose access to this group straight away.'),
              action: tr('Remove'));
          if (!yes) return;
          await _sb.rpc('remove_member',
              params: {'p_group': widget.groupId, 'p_user': m.userId});
          _reload();
        case 'profile':
          await showProfileSheet(context, userId: m.userId, role: m.role);
        case 'report':
          await showReportSheet(context,
              groupId: widget.groupId, targetType: 'user', targetId: m.userId);
        case 'block':
          if (await blockUser(context, m.userId)) {
            _snack(tr('Blocked. You will not see their messages.'));
          }
      }
    } on PostgrestException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack(tr('Could not do that: {0}', {'0': e}));
    }
  }

  Future<void> _setMembersCanEdit(bool value) async {
    try {
      await _sb
          .from('study_groups')
          .update({'members_can_edit_structure': value}).eq('id', widget.groupId);
      _reload();
    } catch (e) {
      _snack(tr('Could not change the setting: {0}', {'0': e}));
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
          title: Text(tr('Invite code')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                token,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
              const SizedBox(height: 12),
              Text(
                tr('Valid for 7 days. Share it only with people you trust.'),
                style: TextStyle(color: AppColors.muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Close')),
            ),
            FilledButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: token));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(tr('Copy and close')),
            ),
          ],
        ),
      );
    } catch (e) {
      _snack(tr('Could not create the invite: {0}', {'0': e}));
    }
  }

  Future<void> _leave() async {
    final yes = await confirmDialog(context,
        title: tr('Leave this group?'),
        message: tr('You can join again later with a new invite code.'),
        action: tr('Leave'));
    if (!yes) return;
    try {
      await _sb.rpc('leave_group', params: {'p_group': widget.groupId});
      if (mounted) Navigator.of(context).pop();
    } on PostgrestException catch (e) {
      _snack(e.message.contains('at least one owner')
          ? tr('Make someone else an owner before you leave.')
          : e.message);
    } catch (e) {
      _snack(tr('Could not leave: {0}', {'0': e}));
    }
  }

  Future<void> _deleteGroup() async {
    final yes = await confirmDialog(context,
        title: tr('Delete this group?'),
        message: tr('Everyone loses access to its chat, files and study map.'),
        action: tr('Delete'));
    if (!yes) return;
    try {
      await _sb.rpc('delete_group', params: {'p_group': widget.groupId});
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      _snack(tr('Could not delete the group: {0}', {'0': e}));
    }
  }

  Future<void> _openMyProfile() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const ProfileScreen()),
    );
    if (mounted) _reload();
  }

  Widget _memberCard(_Member m) {
    final me = m.userId == _me;
    return AppCard(
      onTap: me ? _openMyProfile : () => _memberActions(m),
      child: Row(
        children: [
          UserAvatar(name: m.name, avatarPath: m.avatarPath),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${m.name}${me ? ' (${tr('you')})' : ''}',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink),
            ),
          ),
          Text(
            tr(m.role[0].toUpperCase() + m.role.substring(1)),
            style: TextStyle(fontSize: 13, color: AppColors.muted),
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
          return Center(child: Text(tr('Could not load.\n{0}', {'0': snap.error})));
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
                  title: Text(tr('Members can edit the study map'),
                      style: TextStyle(fontSize: 15)),
                  subtitle: Text(tr('Otherwise only owners and admins can'),
                      style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  value: info.membersCanEdit,
                  onChanged: _setMembersCanEdit,
                ),
              ),
              const SizedBox(height: 12),
              AppButton(
                label: info.openReports > 0
                    ? tr('Reports ({0})', {'0': info.openReports})
                    : tr('Reports'),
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
              AppButton(label: tr('Create invite code'), onPressed: _createInvite),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _leave,
                child: Text(tr('Leave group')),
              ),
            ),
            if (_isOwner)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _deleteGroup,
                  child: Text(tr('Delete group'),
                      style: TextStyle(color: AppColors.error)),
                ),
              ),
          ],
        );
      },
    );
  }
}
