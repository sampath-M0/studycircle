import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../academics/academics_screen.dart';
import '../../core/widgets/app_widgets.dart';
import '../chat/chat_screen.dart';
import '../home/ai_tab.dart';
import '../library/library_screen.dart';
import 'members_tab.dart';

/// A group: title, member count, and the tab row (Chat, Academics, Library,
/// AI, Members) exactly as in the design.
class GroupShell extends StatefulWidget {
  const GroupShell({
    super.key,
    required this.groupId,
    required this.groupName,
    this.initialTab = 0,
  });

  final String groupId;
  final String groupName;
  final int initialTab; // 0 Chat, 1 Academics, 2 Library, 3 AI, 4 Members

  @override
  State<GroupShell> createState() => _GroupShellState();
}

class _GroupShellState extends State<GroupShell> {
  final _sb = Supabase.instance.client;
  int _tab = 0;
  int _members = 0;
  String? _myRole;
  bool _membersCanEdit = false;
  bool _loaded = false;

  bool get _isAdmin => _myRole == 'owner' || _myRole == 'admin';

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    try {
      final rows = await _sb
          .from('group_members')
          .select('user_id, role, status')
          .eq('group_id', widget.groupId);
      final me = _sb.auth.currentUser?.id;
      var active = 0;
      String? role;
      for (final r in rows) {
        if (r['status'] == 'active') {
          active++;
          if (r['user_id'] == me) role = r['role'] as String?;
        }
      }
      final group = await _sb
          .from('study_groups')
          .select('members_can_edit_structure')
          .eq('id', widget.groupId)
          .single();
      if (!mounted) return;
      setState(() {
        _members = active;
        _myRole = role;
        _membersCanEdit = group['members_can_edit_structure'] as bool;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ScreenHeader(
              title: widget.groupName,
              subtitle: tr('{0} members · Private', {'0': _members}),
              leading: IconButton(
                tooltip: tr('Back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            TopTabs(
              labels: const ['Chat', 'Academics', 'Library', 'AI', 'Members'],
              selected: _tab,
              onTap: (i) {
                setState(() {
                  _tab = i;
                });
              },
            ),
            Expanded(
              child: !_loaded
                  ? const Center(child: CircularProgressIndicator())
                  : IndexedStack(
                      index: _tab,
                      sizing: StackFit.expand,
                      children: [
                        ChatScreen(
                          groupId: widget.groupId,
                          groupName: widget.groupName,
                          isAdmin: _isAdmin,
                        ),
                        AcademicsScreen(
                          groupId: widget.groupId,
                          groupName: widget.groupName,
                          canEdit: _isAdmin || _membersCanEdit,
                          embedded: true,
                        ),
                        LibraryScreen(
                          groupId: widget.groupId,
                          groupName: widget.groupName,
                          embedded: true,
                        ),
                        AiTab(embedded: true, groupId: widget.groupId),
                        MembersTab(
                          groupId: widget.groupId,
                          myRole: _myRole,
                          onChanged: _loadInfo,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
