import '../../core/i18n/tr.dart';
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
    required this.body,
  });

  final String id;
  final String title;
  final String type;
  final String? url;
  final String? assetPath;
  final String? path;
  final String createdBy;
  final String? body;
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
  static const _pageSize = 50;
  bool _hasMore = false;
  bool _loadingOlder = false;
  String? _oldest; // server time of the oldest message loaded
  String? _loadError;

  String get _me => _sb.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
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
  Future<void> _loadResources(Iterable<String?> wanted) async {
    final ids = wanted.whereType<String>().toSet().toList();
    if (ids.isEmpty) return;
    final gid = widget.groupId;
    final res = await _sb
        .from('resources')
        .select('id, title, resource_type, source_url, created_by, body, deleted_at')
        .eq('group_id', gid)
        .inFilter('id', ids);
    final assets = await _sb
        .from('resource_assets')
        .select('resource_id, storage_path')
        .eq('group_id', gid)
        .inFilter('resource_id', ids);
    final reacts = await _sb
        .from('resource_reactions')
        .select('resource_id, user_id, reaction')
        .eq('group_id', gid)
        .inFilter('resource_id', ids);
    final saves = await _sb
        .from('resource_bookmarks')
        .select('resource_id')
        .eq('group_id', gid)
        .inFilter('resource_id', ids);
    final comments = await _sb
        .from('resource_comments')
        .select('resource_id')
        .eq('group_id', gid)
        .inFilter('resource_id', ids);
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
        body: r['body'] as String?,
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
      for (final id in ids) {
        _res.remove(id);
        _reacts.remove(id);
        _saved.remove(id);
        _comments.remove(id);
      }
      _res.addAll(resMap);
      _reacts.addAll(reactMap);
      _saved.addAll([for (final s in saves) s['resource_id'] as String]);
      _comments.addAll(commentMap);
    });
  }

  /// One page of messages, newest page first. [before] loads older ones.
  Future<({List<_Msg> messages, bool more, String? oldest})> _fetchPage(
      {String? before}) async {
    var query = _sb
        .from('group_messages')
        .select('id, sender_id, body, resource_id, created_at')
        .eq('group_id', widget.groupId)
        .isFilter('deleted_at', null);
    if (before != null) query = query.lt('created_at', before);
    final rows =
        await query.order('created_at', ascending: false).limit(_pageSize);
    return (
      messages: [
        for (final r in rows.reversed)
          if (r['body'] != null || r['resource_id'] != null) _fromRow(r),
      ],
      more: rows.length == _pageSize,
      oldest: rows.isEmpty ? null : rows.last['created_at'] as String,
    );
  }

  // The list is reversed, so its far end is the top of the chat.
  void _onScroll() {
    if (_scroll.position.extentAfter < 300) _loadOlder();
  }

  Future<void> _loadOlder() async {
    if (!_hasMore || _loadingOlder || _loading) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await _fetchPage(before: _oldest);
      await _loadResources(page.messages.map((m) => m.resourceId));
      if (!mounted) return;
      final known = {for (final m in _messages) m.id};
      setState(() {
        _messages.insertAll(
            0, page.messages.where((m) => !known.contains(m.id)));
        _hasMore = page.more;
        _oldest = page.oldest ?? _oldest;
      });
    } catch (_) {
      // Scrolling again retries.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _start() async {
    try {
      await _loadNames();
      final page = await _fetchPage();
      await _loadResources(page.messages.map((m) => m.resourceId));
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page.messages);
        _hasMore = page.more;
        _oldest = page.oldest;
        _loading = false;
      });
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

  // After sharing something, fetch the newest page so the card shows at once.
  // Older messages already on screen stay.
  Future<void> _refresh() async {
    try {
      final page = await _fetchPage();
      await _loadResources(page.messages.map((m) => m.resourceId));
      if (!mounted) return;
      final known = {for (final m in _messages) m.id};
      setState(() {
        _messages.addAll(page.messages.where((m) => !known.contains(m.id)));
        _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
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
              await _loadResources([r['resource_id'] as String?]);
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
        _scroll.jumpTo(0); // offset 0 is the newest message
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
    if (mounted) await _loadResources([rid]);
  }

  Future<void> _showActions(_Msg m) async {
    final mine = m.senderId == _me;
    final res = m.resourceId == null ? null : _res[m.resourceId];
    final canDelete = mine || widget.isAdmin || (res != null && res.createdBy == _me);
    final name = _names[m.senderId] ?? tr('this member');
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canDelete)
              ListTile(
                  title: Text(tr('Delete')),
                  onTap: () => Navigator.pop(ctx, 'delete')),
            if (!mine)
              ListTile(
                  title: Text(tr('Report')),
                  onTap: () => Navigator.pop(ctx, 'report')),
            if (!mine)
              ListTile(
                  title: Text(tr('Block {0}', {'0': name})),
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
            SnackBar(content: Text(tr('Blocked {0}. You will not see their messages.', {'0': name}))),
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
      messenger.showSnackBar(SnackBar(content: Text(tr('Could not delete: {0}', {'0': e}))));
    }
  }

  Widget _bubble(_Msg m, {required bool showDelivered}) {
    final mine = m.senderId == _me;
    final status = switch (m.state) {
      _SendState.sending => tr('Sending…'),
      _SendState.failed => tr('Not sent. Tap to retry'),
      _SendState.sent => showDelivered ? tr('Delivered') : null,
    };
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 270),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? AppColors.accent : AppColors.card,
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
            fontSize: 15, color: mine ? AppColors.onAccent : AppColors.ink),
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
              child: Text(_names[m.senderId] ?? tr('Member'),
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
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

  // Signed links for picture thumbnails, made once per file.
  final Map<String, Future<String>> _thumbs = {};

  Widget _thumbnail(_Res r) {
    final icon = switch (r.type) {
      'video' => Icons.play_circle_outline,
      'link' => Icons.link,
      'pdf' => Icons.picture_as_pdf_outlined,
      'image' => Icons.image_outlined,
      'audio' => Icons.audiotrack,
      'note' => Icons.sticky_note_2_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
    Widget fallback() => Container(
          color: AppColors.accentTint,
          alignment: Alignment.center,
          child: Icon(icon, color: AppColors.accentDark, size: 26),
        );
    Widget picture(String link) => Image.network(link,
        fit: BoxFit.cover,
        cacheWidth: 200,
        errorBuilder: (_, __, ___) => fallback());

    Widget child = fallback();
    final youtube = RegExp(r'(?:youtu\.be/|youtube\.com/(?:watch\?v=|shorts/))([\w-]{11})')
        .firstMatch(r.url ?? '')
        ?.group(1);
    final path = r.assetPath;
    if (youtube != null) {
      child = picture('https://img.youtube.com/vi/$youtube/default.jpg');
    } else if (r.type == 'image' && path != null) {
      child = FutureBuilder<String>(
        future: _thumbs.putIfAbsent(path,
            () => _sb.storage.from('group-resources').createSignedUrl(path, 3600)),
        builder: (_, snap) =>
            snap.hasData ? picture(snap.data!) : fallback(),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(width: 56, height: 56, child: child),
    );
  }

  Widget _pill(String emoji, int count, bool selected, String label,
      VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? AppColors.accentTint : null,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: selected ? AppColors.accent : AppColors.border),
          ),
          child: Text(count > 0 ? '$emoji $count' : emoji,
              style: TextStyle(fontSize: 13, color: AppColors.ink)),
        ),
      ),
    );
  }

  Widget _resourceCard(_Msg m) {
    final r = _res[m.resourceId];
    if (r == null) return const SizedBox.shrink();
    final mine = m.senderId == _me;
    final reacts = _reacts[r.id] ?? const <String, Set<String>>{};
    int count(String k) => reacts[k]?.length ?? 0;
    bool did(String k) => reacts[k]?.contains(_me) ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(_names[m.senderId] ?? tr('Member'),
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          GestureDetector(
            onLongPress: () => _showActions(m),
            child: Container(
              width: 270,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.card,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => openResource(context,
                        url: r.url,
                        assetPath: r.assetPath,
                        title: r.title,
                        body: r.body),
                    child: Row(
                      children: [
                        _thumbnail(r),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink)),
                              const SizedBox(height: 2),
                              Text('${typeLabel(r.type)} · ${r.path ?? tr('General feed')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12, color: AppColors.muted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _pill('👍', count('useful'), did('useful'), tr('Useful'),
                          () => _toggleReaction(r.id, 'useful')),
                      _pill('🙏', count('thanks'), did('thanks'), tr('Thanks'),
                          () => _toggleReaction(r.id, 'thanks')),
                      _pill('💬', _comments[r.id] ?? 0, false, tr('Comment'),
                          () => _openComments(r.id)),
                      _pill('🔖', 0, _saved.contains(r.id), tr('Save'),
                          () => _toggleSave(r.id)),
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
      return Center(child: Text(tr('Could not load the chat.\n{0}', {'0': _loadError})));
    }
    if (_messages.isEmpty) {
      return Center(
        child: Text(tr('No messages yet. Say hello.'),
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
      reverse: true,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      itemCount: _messages.length + (_loadingOlder ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == _messages.length) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final index = _messages.length - 1 - i;
        final m = _messages[index];
        return KeyedSubtree(
          key: ValueKey(m.id),
          child: m.resourceId != null
              ? _resourceCard(m)
              : _bubble(m, showDelivered: index == lastMine),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: _list()),
        Container(
          decoration: BoxDecoration(
            color: AppColors.card,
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
                        child: Center(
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
                        hintText: tr('Message the group'),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.chipBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.chipBorder),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 76,
                    child: AppButton(label: tr('Send'), onPressed: _send),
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
