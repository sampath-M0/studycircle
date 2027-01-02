import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

/// Comments on one shared resource (opened from the Comment chip).
class CommentsSheet extends StatefulWidget {
  const CommentsSheet({
    super.key,
    required this.groupId,
    required this.resourceId,
    required this.names,
  });

  final String groupId;
  final String resourceId;
  final Map<String, String> names;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _sb = Supabase.instance.client;
  final _controller = TextEditingController();
  late Future<List<Map<String, dynamic>>> _comments;

  @override
  void initState() {
    super.initState();
    _comments = _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _sb
        .from('resource_comments')
        .select('id, user_id, body, created_at')
        .eq('resource_id', widget.resourceId)
        .order('created_at');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> _post() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    try {
      await _sb.from('resource_comments').insert({
        'group_id': widget.groupId,
        'resource_id': widget.resourceId,
        'user_id': _sb.auth.currentUser?.id,
        'body': text,
      });
      if (mounted) {
        setState(() {
          _comments = _load();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('Could not post: {0}', {'0': e}))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(tr('Comments'),
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _comments,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final items = snap.data ?? const <Map<String, dynamic>>[];
                  if (items.isEmpty) {
                    return Center(
                      child: Text(tr('No comments yet.'),
                          style: TextStyle(color: AppColors.muted)),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final c = items[i];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.names[c['user_id']] ?? tr('Member'),
                              style: TextStyle(
                                  color: AppColors.muted, fontSize: 13)),
                          Text(c['body'] as String,
                              style: const TextStyle(fontSize: 15)),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      decoration: InputDecoration(
                        hintText: tr('Add a comment'),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.chipBorder),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 80,
                    child: AppButton(label: tr('Post'), onPressed: _post),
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
