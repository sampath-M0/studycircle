import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/i18n/tr.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

class _Turn {
  _Turn(this.mine, this.text, [this.sources = const []]);
  final bool mine;
  final String text;
  final List<String> sources;
}

/// Ask questions about a group's notes. Answers come from the ask-ai function.
class AiTab extends StatefulWidget {
  const AiTab({super.key, this.embedded = false, this.trailing, this.groupId});

  final bool embedded;
  final Widget? trailing;

  /// Null on the Home screen, where the student picks a group.
  final String? groupId;

  @override
  State<AiTab> createState() => _AiTabState();
}

class _AiTabState extends State<AiTab> {
  final _sb = Supabase.instance.client;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  Map<String, String> _groups = {};
  String? _groupId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _groupId = widget.groupId;
    _start();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (widget.groupId == null) {
        final rows = await _sb.from('study_groups').select('id, name').order('name');
        if (!mounted) return;
        setState(() {
          _groups = {for (final g in rows) g['id'] as String: g['name'] as String};
          _groupId = _groups.isEmpty ? null : _groups.keys.first;
        });
      }
      await _loadHistory();
    } catch (_) {
      if (mounted) {
        setState(() => _error = tr('Could not reach the server. Check the connection.'));
      }
    }
  }

  Future<void> _loadHistory() async {
    final gid = _groupId;
    if (gid == null) return;
    // Row Level Security returns only this student's own AI chat.
    final thread = await _sb
        .from('ai_threads')
        .select('id')
        .eq('group_id', gid)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    final rows = thread == null
        ? <Map<String, dynamic>>[]
        : await _sb
            .from('ai_messages')
            .select('role, content')
            .eq('thread_id', thread['id'] as String)
            .order('created_at', ascending: false)
            .limit(40);
    if (!mounted || gid != _groupId) return;
    setState(() {
      _turns
        ..clear()
        ..addAll(rows.reversed.map(
            (r) => _Turn(r['role'] == 'user', r['content'] as String)));
    });
    _toEnd();
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _ask() async {
    final question = _input.text.trim();
    final gid = _groupId;
    if (question.isEmpty || gid == null || _busy) return;
    final turn = _Turn(true, question);
    setState(() {
      _turns.add(turn);
      _busy = true;
      _error = null;
      _input.clear();
    });
    _toEnd();
    String? failure;
    try {
      final res = await _sb.functions
          .invoke('ask-ai', body: {'group_id': gid, 'question': question});
      final data = res.data as Map;
      if (mounted && gid == _groupId) {
        setState(() => _turns.add(_Turn(false, data['answer'] as String,
            [for (final s in (data['sources'] as List? ?? [])) '$s'])));
      }
    } on FunctionException catch (e) {
      final details = e.details;
      failure = details is Map && details['error'] != null
          ? '${details['error']}'
          : tr('The AI could not answer. Try again.');
    } catch (_) {
      failure = tr('Could not reach the server. Check the connection.');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (failure != null && gid == _groupId) {
        _error = failure;
        _turns.remove(turn);
        _input.text = question;
      }
    });
    _toEnd();
  }

  Widget _bubble(_Turn t) {
    return Align(
      alignment: t.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: t.mine ? AppColors.accent : AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: t.mine ? null : Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(t.text,
                style: TextStyle(
                    fontSize: 15,
                    color: t.mine ? AppColors.onAccent : AppColors.ink)),
            if (t.sources.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('📝 ${t.sources.join(' · ')}',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (!widget.embedded)
          ScreenHeader(
            title: tr('Group AI'),
            subtitle: tr('Answers come from your group’s notes'),
            trailing: widget.trailing,
          ),
        if (widget.groupId == null && _groups.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: DropdownButton<String>(
              isExpanded: true,
              value: _groupId,
              items: [
                for (final g in _groups.entries)
                  DropdownMenuItem(value: g.key, child: Text(g.value)),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      setState(() {
                        _groupId = id;
                        _turns.clear();
                        _error = null;
                      });
                      _start();
                    },
            ),
          ),
        Expanded(
          child: _turns.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      _groupId == null
                          ? tr('Join or create a group first.')
                          : tr('Ask a question about your group’s notes.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted, fontSize: 15),
                    ),
                  ),
                )
              : ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(20),
                  children: [for (final t in _turns) _bubble(t)],
                ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(_error!, style: TextStyle(color: AppColors.error)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 2000,
                  decoration: InputDecoration(
                      hintText: tr('Ask the group AI'), counterText: ''),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _busy || _groupId == null ? null : _ask,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
