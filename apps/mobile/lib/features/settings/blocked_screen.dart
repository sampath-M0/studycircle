import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

class _Blocked {
  const _Blocked({required this.id, required this.name});

  final String id;
  final String name;
}

/// People you have blocked. Unblock to see their messages again.
class BlockedScreen extends StatefulWidget {
  const BlockedScreen({super.key});

  @override
  State<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<BlockedScreen> {
  final _sb = Supabase.instance.client;
  late Future<List<_Blocked>> _blocked;

  String get _me => _sb.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _blocked = _load();
  }

  Future<List<_Blocked>> _load() async {
    final rows = await _sb.from('user_blocks').select('blocked_id');
    final profiles = await _sb.from('profiles').select('id, display_name');
    final names = {
      for (final p in profiles) p['id'] as String: p['display_name'] as String,
    };
    return [
      for (final r in rows)
        _Blocked(
          id: r['blocked_id'] as String,
          name: names[r['blocked_id']] ?? tr('Someone'),
        ),
    ];
  }

  Future<void> _unblock(_Blocked b) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _sb
          .from('user_blocks')
          .delete()
          .eq('blocker_id', _me)
          .eq('blocked_id', b.id);
      if (mounted) {
        setState(() {
          _blocked = _load();
        });
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Could not unblock: {0}', {'0': e}))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: tr('Blocked people'),
              subtitle: tr('You do not see their messages'),
              leading: IconButton(
                tooltip: tr('Back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<_Blocked>>(
                future: _blocked,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final list = snap.data ?? const <_Blocked>[];
                  if (list.isEmpty) {
                    return Center(
                      child: Text(tr('You have not blocked anyone.'),
                          style: TextStyle(color: AppColors.muted)),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.all(20),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final b = list[i];
                      return AppCard(
                        child: Row(
                          children: [
                            AppAvatar(initialsOf(b.name)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(b.name,
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink)),
                            ),
                            AppChip(label: tr('Unblock'), onTap: () => _unblock(b)),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
