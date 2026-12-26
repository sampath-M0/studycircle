import 'package:supabase_flutter/supabase_flutter.dart';

/// Turns a resource into its place in the study map, like
/// "DAA › Divide and Conquer › Merge Sort". Row Level Security means it only
/// ever sees the groups you belong to.
class PathResolver {
  PathResolver._(this._subjects, this._units, this._topics, this._placement);

  final Map<String, String> _subjects;
  final Map<String, Map<String, dynamic>> _units;
  final Map<String, Map<String, dynamic>> _topics;
  final Map<String, Map<String, dynamic>> _placement;

  static Future<PathResolver> load(SupabaseClient sb) async {
    final subjects = await sb.from('subjects').select('id, name');
    final units = await sb.from('units').select('id, subject_id, title');
    final topics = await sb.from('topics').select('id, unit_id, title');
    final placements = await sb
        .from('resource_placements')
        .select('resource_id, subject_id, unit_id, topic_id');
    final placement = <String, Map<String, dynamic>>{};
    for (final p in placements) {
      placement.putIfAbsent(p['resource_id'] as String, () => p);
    }
    return PathResolver._(
      {for (final s in subjects) s['id'] as String: s['name'] as String},
      {for (final u in units) u['id'] as String: u},
      {for (final t in topics) t['id'] as String: t},
      placement,
    );
  }

  String? pathFor(String resourceId) {
    final p = _placement[resourceId];
    if (p == null) return null;
    final topicId = p['topic_id'] as String?;
    final unitId = p['unit_id'] as String?;
    final subjectId = p['subject_id'] as String?;
    if (topicId != null) {
      final t = _topics[topicId];
      final u = t == null ? null : _units[t['unit_id'] as String];
      final s = u == null ? null : _subjects[u['subject_id'] as String];
      return [s, u?['title'], t?['title']].whereType<Object>().join(' › ');
    }
    if (unitId != null) {
      final u = _units[unitId];
      final s = u == null ? null : _subjects[u['subject_id'] as String];
      return [s, u?['title']].whereType<Object>().join(' › ');
    }
    if (subjectId != null) return _subjects[subjectId];
    return null;
  }
}
