import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/uuid.dart';

enum _SendState { sending, sent, failed }

class _Msg {
  _Msg({
    required this.id,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.state = _SendState.sent,
  });

  final String id;
  final String senderId;
  final String body;
  final DateTime createdAt;
  _SendState state;
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.groupId,
    required this.groupName,
  });

  final String groupId;
  final String groupName;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _sb = Supabase.instance.client;
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _messages = []; // oldest first
  final Map<String, String> _names = {};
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
        body: r['body'] as String,
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
      );

  Future<void> _loadNames() async {
    final rows = await _sb.from('profiles').select('id, display_name');
    for (final p in rows) {
      _names[p['id'] as String] = p['display_name'] as String;
    }
  }

  Future<void> _start() async {
    try {
      await _loadNames();
      final rows = await _sb
          .from('group_messages')
          .select('id, sender_id, body, created_at, deleted_at')
          .eq('group_id', widget.groupId)
          .order('created_at', ascending: false)
          .limit(50);
      final list = [
        for (final r in rows)
          if (r['deleted_at'] == null && r['body'] != null) _fromRow(r),
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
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

  // New messages from other people arrive live. Row Level Security means a
  // non-member never receives anything from this channel.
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
            if (r['body'] == null) return;
            final id = r['id'] as String;
            if (_messages.any((m) => m.id == id)) return; // my own, already shown
            if (!_names.containsKey(r['sender_id'])) {
              try {
                await _loadNames();
              } catch (_) {}
            }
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

  String _time(DateTime t) => TimeOfDay.fromDateTime(t).format(context);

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
        m.body,
        style: TextStyle(
            fontSize: 15, color: mine ? Colors.white : AppColors.ink),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                _names[m.senderId] ?? 'Member',
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
              ),
            ),
          GestureDetector(
            onTap: m.state == _SendState.failed ? () => _deliver(m) : null,
            child: bubble,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              status == null ? _time(m.createdAt) : '${_time(m.createdAt)} · $status',
              style: TextStyle(
                fontSize: 12,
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
      if (_messages[i].senderId == _me) lastMine = i;
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(20),
      itemCount: _messages.length,
      itemBuilder: (_, i) => _bubble(_messages[i], showDelivered: i == lastMine),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.groupName),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: Column(
        children: [
          Expanded(child: _list()),
          Container(
            color: Colors.white,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        inputFormatters: [LengthLimitingTextInputFormatter(4000)],
                        decoration: InputDecoration(
                          hintText: 'Message the group',
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 48,
                      child: FilledButton(
                        onPressed: _send,
                        child: const Text('Send'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
