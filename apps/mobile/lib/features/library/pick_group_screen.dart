import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import 'share_screen.dart';

/// First step of "Share something" from Home: which group is it for?
/// Next come the subject, unit and topic (on the share screen).
class PickGroupScreen extends StatefulWidget {
  const PickGroupScreen({super.key});

  @override
  State<PickGroupScreen> createState() => _PickGroupScreenState();
}

class _PickGroupScreenState extends State<PickGroupScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _groups;

  @override
  void initState() {
    super.initState();
    _groups = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _sb.from('study_groups').select('id, name').order('name');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> _pick(Map<String, dynamic> g) async {
    final shared = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ShareScreen(
          groupId: g['id'] as String,
          groupName: g['name'] as String,
        ),
      ),
    );
    if (shared == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Share to which group?')),
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _groups,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text(tr('Could not load.\n{0}', {'0': snap.error})));
          }
          final groups = snap.data!;
          if (groups.isEmpty) {
            return Center(
              child: Text(tr('Join or create a group first.'),
                  style: TextStyle(color: AppColors.muted)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: groups.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (_, i) {
              final g = groups[i];
              return Material(
                color: AppColors.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: AppColors.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _pick(g),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      g['name'] as String,
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
