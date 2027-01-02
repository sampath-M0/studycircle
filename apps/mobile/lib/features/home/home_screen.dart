import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/data/path_resolver.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/open_resource.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/ask_text.dart';
import '../groups/group_shell.dart';
import '../deadlines/add_deadline_screen.dart';
import '../library/pick_group_screen.dart';
import '../search/search_screen.dart';
import '../settings/settings_screen.dart';
import 'ai_tab.dart';

class _GroupRow {
  const _GroupRow({
    required this.id,
    required this.name,
    required this.members,
    required this.resources,
    required this.unread,
  });

  final String id;
  final String name;
  final int members;
  final int resources;
  final int unread;
}

class _Line {
  const _Line({
    required this.title,
    required this.subtitle,
    this.url,
    this.assetPath,
    this.body,
  });

  final String title;
  final String subtitle;
  final String? url;
  final String? assetPath;
  final String? body;
}

class _HomeData {
  const _HomeData({
    required this.groups,
    required this.upcoming,
    required this.recent,
    required this.unreadTotal,
  });

  final List<_GroupRow> groups;
  final List<_Line> upcoming;
  final List<_Line> recent; // newest first, up to 50
  final int unreadTotal;
}

String _day(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${tr(days[d.weekday - 1])} ${d.day} ${tr(months[d.month - 1])}';
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _sb = Supabase.instance.client;
  late Future<_HomeData> _data;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _data = _load();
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

  Future<_HomeData> _load() async {
    final me = _sb.auth.currentUser?.id;
    final groups = await _sb
        .from('study_groups')
        .select('id, name')
        .order('created_at', ascending: false);
    final members = await _sb
        .from('group_members')
        .select('group_id, user_id, status, chat_last_read_at');
    final resources = await _sb
        .from('resources')
        .select('id, group_id, title, resource_type, source_url, created_by, body, deleted_at')
        .order('created_at', ascending: false)
        .limit(1000);
    final messages = await _sb
        .from('group_messages')
        .select('group_id, sender_id, created_at, deleted_at')
        .order('created_at', ascending: false)
        .limit(500);
    final deadlines = await _sb
        .from('deadlines')
        .select('group_id, kind, title, due_at')
        .gte('due_at', DateTime.now().toUtc().toIso8601String())
        .order('due_at')
        .limit(3);
    final profiles = await _sb.from('profiles').select('id, display_name');
    final assets = await _sb
        .from('resource_assets')
        .select('resource_id, storage_path');
    final paths = await PathResolver.load(_sb);

    final groupName = {
      for (final g in groups) g['id'] as String: g['name'] as String,
    };
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    final memberCount = <String, int>{};
    final lastRead = <String, DateTime>{};
    for (final m in members) {
      final gid = m['group_id'] as String;
      if (m['status'] == 'active') {
        memberCount[gid] = (memberCount[gid] ?? 0) + 1;
        if (m['user_id'] == me) {
          lastRead[gid] = DateTime.parse(m['chat_last_read_at'] as String);
        }
      }
    }
    final resourceCount = <String, int>{};
    for (final r in resources) {
      if (r['deleted_at'] == null) {
        final gid = r['group_id'] as String;
        resourceCount[gid] = (resourceCount[gid] ?? 0) + 1;
      }
    }
    final unread = <String, int>{};
    for (final m in messages) {
      if (m['deleted_at'] != null || m['sender_id'] == me) continue;
      final gid = m['group_id'] as String;
      final seen = lastRead[gid];
      if (seen != null && DateTime.parse(m['created_at'] as String).isAfter(seen)) {
        unread[gid] = (unread[gid] ?? 0) + 1;
      }
    }
    final assetBy = <String, String>{};
    for (final a in assets) {
      assetBy.putIfAbsent(
          a['resource_id'] as String, () => a['storage_path'] as String);
    }

    final recent = <_Line>[];
    for (final r in resources) {
      if (r['deleted_at'] != null || recent.length >= 50) continue;
      final id = r['id'] as String;
      final who = names[r['created_by']] ?? tr('Member');
      final where = paths.pathFor(id) ?? groupName[r['group_id']] ?? '';
      recent.add(_Line(
        title: r['title'] as String,
        subtitle: '${typeLabel(r['resource_type'] as String)} · $who · $where',
        url: r['source_url'] as String?,
        assetPath: assetBy[id],
        body: r['body'] as String?,
      ));
    }

    final upcoming = <_Line>[
      for (final d in deadlines)
        _Line(
          title: d['title'] as String,
          subtitle: (d['kind'] == 'assignment'
                  ? tr('Due {0}', {'0': _day(DateTime.parse(d['due_at'] as String).toLocal())})
                  : _day(DateTime.parse(d['due_at'] as String).toLocal())) +
              ' · ${groupName[d['group_id']] ?? ''}',
        ),
    ];

    return _HomeData(
      groups: [
        for (final g in groups)
          _GroupRow(
            id: g['id'] as String,
            name: g['name'] as String,
            members: memberCount[g['id']] ?? 0,
            resources: resourceCount[g['id']] ?? 0,
            unread: unread[g['id']] ?? 0,
          ),
      ],
      upcoming: upcoming,
      recent: recent,
      unreadTotal: unread.values.fold(0, (a, b) => a + b),
    );
  }

  Future<void> _openGroup(_GroupRow g) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GroupShell(groupId: g.id, groupName: g.name),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _createGroup() async {
    final name = await askText(context,
        title: tr('Create a group'), label: tr('Group name'), action: tr('Create'));
    if (name == null || name.length < 2) return;
    try {
      // The education level is fixed for now; a full form comes later.
      await _sb.rpc('create_group',
          params: {'p_name': name, 'p_education_level': 'engineering'});
      if (mounted) _reload();
    } catch (e) {
      _snack(tr('Could not create the group: {0}', {'0': e}));
    }
  }

  Future<void> _joinGroup() async {
    final code = await askText(context,
        title: tr('Join with a code'), label: tr('Invite code'), action: tr('Join'));
    if (code == null || code.isEmpty) return;
    try {
      await _sb.rpc('join_group', params: {'p_token': code});
      if (mounted) _reload();
      _snack(tr('You joined the group.'));
    } on PostgrestException catch (e) {
      _snack(e.message.contains('invalid or expired')
          ? tr('That invite is not valid or has expired.')
          : tr('Could not join: {0}', {'0': e.message}));
    } catch (e) {
      _snack(tr('Could not join: {0}', {'0': e}));
    }
  }

  Widget get _headerActions => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tr('Search'),
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
            ),
          ),
          IconButton(
            tooltip: tr('Settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
          TextButton(
            onPressed: () => _sb.auth.signOut(),
            child: Text(tr('Log out')),
          ),
        ],
      );

  Future<void> _addDeadline(List<_GroupRow> groups) async {
    if (groups.isEmpty) {
      _snack(tr('Join or create a group first.'));
      return;
    }
    final _GroupRow? pick = groups.length == 1
        ? groups.first
        : await showDialog<_GroupRow>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(tr('Which group?')),
              children: [
                for (final g in groups)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, g),
                    child: Text(g.name),
                  ),
              ],
            ),
          );
    if (pick == null || !mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AddDeadlineScreen(groupId: pick.id, groupName: pick.name),
      ),
    );
    if (saved == true && mounted) _reload();
  }

  Future<void> _shareSomething() async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const PickGroupScreen()),
    );
    if (shared == true) {
      _snack(tr('Shared with the group.'));
      if (mounted) _reload();
    }
  }

  void _showMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(tr('Create a group')),
              onTap: () {
                Navigator.pop(ctx);
                _createGroup();
              },
            ),
            ListTile(
              title: Text(tr('Join with a code')),
              onTap: () {
                Navigator.pop(ctx);
                _joinGroup();
              },
            ),
            ListTile(
              title: Text(tr('Share something')),
              onTap: () {
                Navigator.pop(ctx);
                _shareSomething();
              },
            ),
            ListTile(
              title: Text(tr('Log out')),
              onTap: () {
                Navigator.pop(ctx);
                _sb.auth.signOut();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _gap(Widget child) =>
      Padding(padding: const EdgeInsets.only(bottom: 12), child: child);

  List<Widget> _groupCards(_HomeData d) {
    if (d.groups.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text(tr('No groups yet. Create one or join with a code.'),
              style: TextStyle(color: AppColors.muted)),
        ),
      ];
    }
    return [
      for (final g in d.groups)
        _gap(
          AppCard(
            onTap: () => _openGroup(g),
            child: Row(
              children: [
                AppAvatar(initialsOf(g.name)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.name,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      Text(tr('{0} members · {1} resources', {'0': g.members, '1': g.resources}),
                          style: TextStyle(
                              fontSize: 13, color: AppColors.muted)),
                    ],
                  ),
                ),
                if (g.unread > 0) UnreadPill(g.unread),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _lineCard(_Line l) => _gap(
        AppCard(
          onTap: (l.url != null || l.assetPath != null || l.body != null)
              ? () => openResource(context,
                  url: l.url, assetPath: l.assetPath, title: l.title, body: l.body)
              : null,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.title,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    Text(l.subtitle,
                        style: TextStyle(
                            fontSize: 13, color: AppColors.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _emptyNote(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(tr(text), style: TextStyle(color: AppColors.muted)),
      );

  Widget _page(_HomeData d) {
    switch (_tab) {
      case 0:
        final n = d.groups.length;
        return Column(
          children: [
            ScreenHeader(
              title: tr('Your groups'),
              subtitle:
                  tr('{0} groups · {1} unread messages', {'0': n, '1': d.unreadTotal}),
              trailing: _headerActions,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                children: [
                  ..._groupCards(d),
                  Row(
                    children: [
                      const Expanded(child: SectionLabel('Upcoming')),
                      TextButton(
                        onPressed: () => _addDeadline(d.groups),
                        child: Text(tr('Add')),
                      ),
                    ],
                  ),
                  if (d.upcoming.isEmpty) _emptyNote(tr('Nothing coming up.')),
                  for (final u in d.upcoming) _lineCard(u),
                  const SectionLabel('Recently shared'),
                  if (d.recent.isEmpty) _emptyNote(tr('Nothing shared yet.')),
                  for (final r in d.recent.take(3)) _lineCard(r),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: AppButton(
                  label: tr('Create or join a group'), onPressed: _showMenu),
            ),
          ],
        );
      case 1:
        return Column(
          children: [
            ScreenHeader(
                title: tr('Groups'),
                subtitle: tr('{0} in total', {'0': d.groups.length}),
                trailing: _headerActions),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                children: _groupCards(d),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: AppButton(
                  label: tr('Create or join a group'), onPressed: _showMenu),
            ),
          ],
        );
      case 2:
        return Column(
          children: [
            ScreenHeader(
                title: tr('Library'),
                subtitle: tr('Everything shared in your groups'),
                trailing: _headerActions),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                children: [
                  if (d.recent.isEmpty) _emptyNote(tr('Nothing shared yet.')),
                  for (final r in d.recent) _lineCard(r),
                ],
              ),
            ),
          ],
        );
      default:
        return AiTab(trailing: _headerActions);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: FutureBuilder<_HomeData>(
                future: _data,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return Center(
                        child: Text(tr('Could not load.\n{0}', {'0': snap.error}),
                            textAlign: TextAlign.center));
                  }
                  return _page(snap.data!);
                },
              ),
            ),
            BottomTabs(
              labels: const ['Home', 'Groups', 'Library', 'AI'],
              selected: _tab,
              onTap: (i) {
                setState(() {
                  _tab = i;
                });
              },
            ),
          ],
        ),
      ),
    );
  }
}
