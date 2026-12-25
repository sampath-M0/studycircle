import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../academics/academics_screen.dart';
import '../chat/chat_screen.dart';
import '../library/library_screen.dart';

class _GroupInfo {
  const _GroupInfo({required this.memberCount, required this.myRole});

  final int memberCount;
  final String? myRole;

  bool get canInvite => myRole == 'owner' || myRole == 'admin';
}

class GroupScreen extends StatefulWidget {
  const GroupScreen({
    super.key,
    required this.groupId,
    required this.groupName,
  });

  final String groupId;
  final String groupName;

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  final _sb = Supabase.instance.client;
  late Future<_GroupInfo> _info;

  @override
  void initState() {
    super.initState();
    _info = _load();
  }

  // Row Level Security lets members read the member list of their own group.
  Future<_GroupInfo> _load() async {
    final rows = await _sb
        .from('group_members')
        .select('user_id, role, status')
        .eq('group_id', widget.groupId);
    final me = _sb.auth.currentUser?.id;
    var active = 0;
    String? myRole;
    for (final r in rows) {
      if (r['status'] == 'active') {
        active++;
        if (r['user_id'] == me) myRole = r['role'] as String?;
      }
    }
    return _GroupInfo(memberCount: active, myRole: myRole);
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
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
    } on PostgrestException catch (e) {
      _snack('Could not create the invite: ${e.message}');
    } catch (e) {
      _snack('Could not create the invite: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.groupName),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: FutureBuilder<_GroupInfo>(
        future: _info,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Could not load the group.\n${snap.error}'));
          }
          final info = snap.data!;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${info.memberCount} ${info.memberCount == 1 ? 'member' : 'members'}',
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Your role: ${info.myRole ?? 'member'}',
                        style: const TextStyle(color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => ChatScreen(
                        groupId: widget.groupId,
                        groupName: widget.groupName,
                      ),
                    ),
                  ),
                  child: const Text('Chat'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => AcademicsScreen(
                        groupId: widget.groupId,
                        groupName: widget.groupName,
                        canEdit: info.canInvite,
                      ),
                    ),
                  ),
                  child: const Text('Academics'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => LibraryScreen(
                        groupId: widget.groupId,
                        groupName: widget.groupName,
                      ),
                    ),
                  ),
                  child: const Text('Library'),
                ),
                const SizedBox(height: 12),
                if (info.canInvite)
                  FilledButton(
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    onPressed: _createInvite,
                    child: const Text('Create invite code'),
                  )
                else
                  const Text(
                    'Ask an owner or admin for an invite code to add friends.',
                    style: TextStyle(color: AppColors.muted),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
