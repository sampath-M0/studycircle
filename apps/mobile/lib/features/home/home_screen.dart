import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../groups/group_screen.dart';
import '../library/pick_group_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _groups;

  @override
  void initState() {
    super.initState();
    _groups = _load();
  }

  // Row Level Security returns only the groups you belong to.
  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _sb
        .from('study_groups')
        .select('id, name')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  void _reload() {
    setState(() {
      _groups = _load();
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<String?> _askText({
    required String title,
    required String label,
    required String action,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Future<void> _createGroup() async {
    final name = await _askText(
        title: 'Create a group', label: 'Group name', action: 'Create');
    if (name == null || name.length < 2) return;
    try {
      // The education level is fixed for now; a full form comes later.
      await _sb.rpc('create_group',
          params: {'p_name': name, 'p_education_level': 'engineering'});
      if (mounted) _reload();
    } catch (e) {
      _snack('Could not create the group: $e');
    }
  }

  Future<void> _joinGroup() async {
    final code = await _askText(
        title: 'Join with a code', label: 'Invite code', action: 'Join');
    if (code == null || code.isEmpty) return;
    try {
      await _sb.rpc('join_group', params: {'p_token': code});
      if (mounted) _reload();
      _snack('You joined the group.');
    } on PostgrestException catch (e) {
      _snack(e.message.contains('invalid or expired')
          ? 'That invite is not valid or has expired.'
          : 'Could not join: ${e.message}');
    } catch (e) {
      _snack('Could not join: $e');
    }
  }

  Future<void> _shareSomething() async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const PickGroupScreen()),
    );
    if (shared == true) _snack('Shared with the group.');
  }

  void _showCreateOrJoin() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Create a group'),
              onTap: () {
                Navigator.pop(ctx);
                _createGroup();
              },
            ),
            ListTile(
              title: const Text('Join with a code'),
              onTap: () {
                Navigator.pop(ctx);
                _joinGroup();
              },
            ),
            ListTile(
              title: const Text('Share something'),
              onTap: () {
                Navigator.pop(ctx);
                _shareSomething();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Your groups',
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _sb.auth.signOut(),
                    child: const Text('Log out'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: _groups,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.hasError) {
                      return Center(
                          child: Text('Could not load groups.\n${snap.error}'));
                    }
                    final groups = snap.data!;
                    if (groups.isEmpty) {
                      return const Center(
                        child: Text(
                          'No groups yet. Create one or join with a code.',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: groups.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (_, i) {
                        final g = groups[i];
                        return _GroupCard(
                          name: g['name'] as String,
                          onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => GroupScreen(
                                groupId: g['id'] as String,
                                groupName: g['name'] as String,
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
                  onPressed: _showCreateOrJoin,
                  child: const Text('Create or join a group'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _initials(String name) {
  final parts =
      name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    final w = parts.first;
    return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
  }
  return (parts[0][0] + parts[1][0]).toUpperCase();
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accentTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _initials(name),
                  style: const TextStyle(
                      color: AppColors.accentDark,
                      fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
