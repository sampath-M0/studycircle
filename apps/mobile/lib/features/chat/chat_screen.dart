import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/data/path_resolver.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/open_resource.dart';
import '../../core/utils/uuid.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/moderation.dart';
import '../library/share_screen.dart';
import 'comments_sheet.dart';

enum _SendState { sending, sent, failed }

class _Msg {
  _Msg({
    required this.id,
    required this.senderId,
    required this.createdAt,
    this.body,
    this.resourceId,
    this.state = _SendState.sent,
  });

  final String id;
  final String senderId;
  final String? body;
  final String? resourceId;
  final DateTime createdAt;
  _SendState state;
}

class _Res {
  const _Res({
    required this.id,
    required this.title,
    required this.type,
    required this.url,
    required this.assetPath,
    required this.path,
    required this.createdBy,
  });

  final String id;
  final String title;
  final String type;
  final String? url;
  final String? assetPath;
  final String? path;
  final String createdBy;
}

/// The chat tab of a group (no Scaffold: the group page provides it).
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    this.isAdmin = false,
  });

  final String groupId;
  final String groupName;
  final bool isAdmin;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _sb = Supabase.instance.client;
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _messages = []; // oldest first
  final Map<String, String> _names = {};
  Map<String, _Res> _res = {};
  Map<String, Map<String, Set<String>>> _reacts = {};
  Set<String> _saved = {};
  Map<String, int> _comments = {};
  RealtimeChannel? _channel;
  bool _loading = true;
  String? _loadError;

  String get _me => _sb.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) _sb.removeChannel(channel);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  _Msg _fromRow(Map<String, dynamic> r) => _Msg(
        id: r['id'] as String,
        senderId: r['sender_id'] as String,
        body: r['body'] as String?,
        resourceId: r['resource_id'] as String?,
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
      );

  Future<void> _loadNames() async {
    final rows = await _sb.from('profiles').select('id, display_name');
    for (final p in rows) {
      _names[p['id'] as String] = p['display_name'] as String;
    }
  }

  // Everything the resource cards need: the files, reactions, saves, comments.
  Future<void> _loadResources() async {
    final gid = widget.groupId;
    final res = await _sb
        .from('resources')
        .select('id, title, resource_type, source_url, created_by, deleted_at')
        .eq('group_id', gid);
    final assets = await _sb
        .from('resource_assets')
        .select('resource_id, storage_path')
        .eq('group_id', gid);
    final reacts = await _sb
        .from('resource_reactions')
        .select('resource_id, user_id, reaction')
        .eq('group_id', gid);
    final saves = await _sb
        .from('resource_bookmarks')
        .select('resource_id')
        .eq('group_id', gid);
    final comments = await _sb
        .from('resource_comments')
        .select('resource_id')
        .eq('group_id', gid);
    final paths = await PathResolver.load(_sb);

    final assetBy = <String, String>{};
    for (final a in assets) {
      assetBy.putIfAbsent(
          a['resource_id'] as String, () => a['storage_path'] as String);
    }
    final resMap = <String, _Res>{};
    for (final r in res) {
      if (r['deleted_at'] != null) continue;
      final id = r['id'] as String;
      resMap[id] = _Res(
        id: id,
        title: r['title'] as String,
        type: r['resource_type'] as String,
        url: r['source_url'] as String?,
        assetPath: assetBy[id],
        path: paths.pathFor(id),
        createdBy: r['created_by'] as String,
      );
    }
    final reactMap = <String, Map<String, Set<String>>>{};
    for (final x in reacts) {
      reactMap
          .putIfAbsent(x['resource_id'] as String, () => <String, Set<String>>{})
          .putIfAbsent(x['reaction'] as String, () => <String>{})
          .add(x['user_id'] as String);
    }
    final commentMap = <String, int>{};
    for (final c in comments) {
      final id = c['resource_id'] as String;
      commentMap[id] = (commentMap[id] ?? 0) + 1;
    }
    if (!mounted) return;
    setState(() {
      _res = resMap;
      _reacts = reactMap;
      _saved = {for (final s in saves) s['resource_id'] as String};
      _comments = commentMap;
    });
  }

  Future<List<_Msg>> _fetchMessages() async {
    final rows = await _sb
        .from('group_messages')
        .select('id, sender_id, body, resource_id, created_at, deleted_at')
        .eq('group_id', widget.groupId)
        .order('created_at', ascending: false)
        .limit(50);
    return [
      for (final r in rows)
        if (r['deleted_at'] == null &&
            (r['body'] != null || r['resource_id'] != null))
          _fromRow(r),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<void> _start() async {
    try {
      await _loadNames();
      await _loadResources();
      final list = await _fetchMessages();
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(list);
        _loading = false;
      });
      _scrollToEnd();
      _markRead();
      _subscribe();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = '$e';
        });
      }
    }
  }

  // After sharing something, fetch again so the new card shows up at once.
  Future<void> _refresh() async {
    try {
      await _loadResources();
      final fetched = await _fetchMessages();
      final ids = {for (final m in fetched) m.id};
      final pending = _messages
          .where((m) => m.state != _SendState.sent && !ids.contains(m.id))
          .toList();
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(fetched)
          ..addAll(pending);
      });
      _scrollToEnd();
    } catch (_) {}
  }

  // New messages arrive live. Row Level Security means a non-member never
  // receives anything from this channel.
  void _subscribe() {
    _channel = _sb
        .channel('chat:${widget.groupId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'group_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'group_id',
            value: widget.groupId,
          ),
          callback: (payload) async {
            final r = payload.newRecord;
            if (r['body'] == null && r['resource_id'] == null) return;
            final id = r['id'] as String;
            if (_messages.any((m) => m.id == id)) return; // my own, already shown
            try {
              if (!_names.containsKey(r['sender_id'])) await _loadNames();
              if (r['resource_id'] != null) await _loadResources();
            } catch (_) {}
            if (!mounted) return;
            setState(() {
              _messages.add(_fromRow(r));
            });
            _scrollToEnd();
            _markRead();
          },
        )
        .subscribe();
  }

  Future<void> _markRead() async {
    try {
      await _sb.rpc('mark_chat_read', params: {'p_group': widget.groupId});
    } catch (_) {}
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    final msg = _Msg(
      id: newUuid(),
      senderId: _me,
      body: text,
      createdAt: DateTime.now(),
      state: _SendState.sending,
    );
    // Show it right away, confirm with the server afterwards.
    setState(() {
      _messages.add(msg);
    });
    _scrollToEnd();
    await _deliver(msg);
  }

  Future<void> _deliver(_Msg msg) async {
    if (msg.state != _SendState.sending) {
      setState(() {
        msg.state = _SendState.sending;
      });
    }
    try {
      await _sb.from('group_messages').insert({
        'id': msg.id,
        'group_id': widget.groupId,
        'sender_id': _me,
        'body': msg.body,
      });
      if (mounted) {
        setState(() {
          msg.state = _SendState.sent;
        });
      }
    } on PostgrestException catch (e) {
      // 23505 = this id already reached the server, so an earlier try worked.
      if (mounted) {
        setState(() {
          msg.state = e.code == '23505' ? _SendState.sent : _SendState.failed;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          msg.state = _SendState.failed;
        });
      }
    }
  }

  Future<void> _addResource() async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            ShareScreen(groupId: widget.groupId, groupName: widget.groupName),
      ),
    );
    if (shared == true) await _refresh();
  }

  Future<void> _toggleReaction(String rid, String reaction) async {
    final users = _reacts
        .putIfAbsent(rid, () => <String, Set<String>>{})
        .putIfAbsent(reaction, () => <String>{});
    final had = users.contains(_me);
    setState(() {
      if (had) {
        users.remove(_me);
      } else {
        users.add(_me);
      }
    });
    try {
      if (had) {
        await _sb
            .from('resource_reactions')
            .delete()
            .eq('resource_id', rid)
            .eq('user_id', _me)
            .eq('reaction', reaction);
      } else {
        await _sb.from('resource_reactions').insert({
          'resource_id': rid,
          'group_id': widget.groupId,
          'user_id': _me,
          'reaction': reaction,
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (had) {
            users.add(_me);
          } else {
            users.remove(_me);
          }
        });
      }
    }
  }

  Future<void> _toggleSave(String rid) async {
    final had = _saved.contains(rid);
    setState(() {
      if (had) {
        _saved.remove(rid);
      } else {
        _saved.add(rid);
      }
    });
    try {
      if (had) {
        await _sb
            .from('resource_bookmarks')
            .delete()
            .eq('user_id', _me)
            .eq('resource_id', rid);
      } else {
        await _sb.from('resource_bookmarks').insert({
          'user_id': _me,
          'resource_id': rid,
          'group_id': widget.groupId,
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (had) {
            _saved.add(rid);
          } else {
            _saved.remove(rid);
          }
        });
      }
    }
  }

  Future<void> _openComments(String rid) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(
        groupId: widget.groupId,
        resourceId: rid,
        names: _names,
      ),
    );
    if (mounted) await _loadResources();
  }

  Future<void> _showActions(_Msg m) async {
    final mine = m.senderId == _me;
    final res = m.resourceId == null ? null : _res[m.resourceId];
    final canDelete = mine || widget.isAdmin || (res != null && res.createdBy == _me);
    final name = _names[m.senderId] ?? 'this member';
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canDelete)
              ListTile(
                  title: const Text('Delete'),
                  onTap: () => Navigator.pop(ctx, 'delete')),
            if (!mine)
              ListTile(
                  title: const Text('Report'),
                  onTap: () => Navigator.pop(ctx, 'report')),
            if (!mine)
              ListTile(
                  title: Text('Block $name'),
                  onTap: () => Navigator.pop(ctx, 'block')),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'delete':
        await _delete(m, res);
      case 'report':
        await showReportSheet(
          context,
          groupId: widget.groupId,
          targetType: m.resourceId != null ? 'resource' : 'message',
          targetId: m.resourceId ?? m.id,
        );
      case 'block':
        if (await blockUser(context, m.senderId) && mounted) {
          setState(() {
            _messages.removeWhere((x) => x.senderId == m.senderId);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Blocked $name. You will not see their messages.')),
          );
        }
    }
  }

  Future<void> _delete(_Msg m, _Res? res) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      if (res != null) {
        await _sb.from('resources').update({'deleted_at': now}).eq('id', res.id);
      }
      await _sb.from('group_messages').update({'deleted_at': now}).eq('id', m.id);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((x) => x.id == m.id);
        if (res != null) _res.remove(res.id);
      });
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not delete: $e')));
    }
  }

  Widget _bubble(_Msg m, {required bool showDelivered}) {
    final mine = m.senderId == _me;
    final status = switch (m.state) {
      _SendState.sending => 'Sending…',
      _SendState.failed => 'Not sent. Tap to retry',
      _SendState.sent => showDelivered ? 'Delivered' : null,
    };
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 270),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? AppColors.accent : Colors.white,
        border: mine ? null : Border.all(color: AppColors.border),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(mine ? 16 : 4),
          bottomRight: Radius.circular(mine ? 4 : 16),
        ),
      ),
      child: Text(
        m.body ?? '',
        style: TextStyle(
            fontSize: 15, color: mine ? Colors.white : AppColors.ink),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(_names[m.senderId] ?? 'Member',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          GestureDetector(
            onTap: m.state == _SendState.failed ? () => _deliver(m) : null,
            onLongPress: () => _showActions(m),
            child: bubble,
          ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                status,
                style: TextStyle(
                  fontSize: 13,
                  color: m.state == _SendState.failed
                      ? AppColors.error
                      : AppColors.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _resourceCard(_Msg m) {
    final r = _res[m.resourceId];
    if (r == null) return const SizedBox.shrink();
    final mine = m.senderId == _me;
    final reacts = _reacts[r.id] ?? const <String, Set<String>>{};
    String withCount(String label, int n) => n > 0 ? '$label $n' : label;
    int count(String k) => reacts[k]?.length ?? 0;
    bool did(String k) => reacts[k]?.contains(_me) ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(_names[m.senderId] ?? 'Member',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          GestureDetector(
            onLongPress: () => _showActions(m),
            child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  onTap: () => openResource(context,
                      url: r.url, assetPath: r.assetPath, title: r.title),
                  child: Container(
                    height: 120,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.ink,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(typeLabel(r.type),
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13)),
                  ),
                ),
                const SizedBox(height: 10),
                Text(r.title,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
                Text(r.path ?? 'General feed',
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.muted)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    AppChip(
                      label: withCount('Useful', count('useful')),
                      selected: did('useful'),
                      onTap: () => _toggleReaction(r.id, 'useful'),
                    ),
                    AppChip(
                      label: withCount('Thanks', count('thanks')),
                      selected: did('thanks'),
                      onTap: () => _toggleReaction(r.id, 'thanks'),
                    ),
                    AppChip(
                      label: withCount('Comment', _comments[r.id] ?? 0),
                      onTap: () => _openComments(r.id),
                    ),
                    AppChip(
                      label: _saved.contains(r.id) ? 'Saved' : 'Save',
                      selected: _saved.contains(r.id),
                      onTap: () => _toggleSave(r.id),
                    ),
                  ],
                ),
              ],
            ),
          ),
          ),
        ],
      ),
    );
  }

  Widget _list() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(child: Text('Could not load the chat.\n$_loadError'));
    }
    if (_messages.isEmpty) {
      return const Center(
        child: Text('No messages yet. Say hello.',
            style: TextStyle(color: AppColors.muted)),
      );
    }
    var lastMine = -1;
    for (var i = 0; i < _messages.length; i++) {
      if (_messages[i].senderId == _me && _messages[i].resourceId == null) {
        lastMine = i;
      }
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      itemCount: _messages.length,
      itemBuilder: (_, i) {
        final m = _messages[i];
        return m.resourceId != null
            ? _resourceCard(m)
            : _bubble(m, showDelivered: i == lastMine);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: _list()),
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Material(
                      color: AppColors.accentTint,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _addResource,
                        child: const Center(
                          child: Text('+',
                              style: TextStyle(
                                  fontSize: 26, color: AppColors.accentDark)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [LengthLimitingTextInputFormatter(4000)],
                      decoration: InputDecoration(
                        hintText: 'Message the group',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: const BorderSide(color: chipBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: const BorderSide(color: chipBorder),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 76,
                    child: AppButton(label: 'Send', onPressed: _send),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
