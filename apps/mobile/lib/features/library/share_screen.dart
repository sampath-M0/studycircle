import '../../core/i18n/tr.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/link_utils.dart';
import '../../core/widgets/app_widgets.dart';

const _maxFileBytes = 25 * 1024 * 1024; // PDFs and photos
const _maxVideoBytes = 50 * 1024 * 1024; // same cap as the storage bucket

const _mimeByExtension = {
  'pdf': 'application/pdf',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
};

String _typeForExtension(String ext) {
  if (ext == 'pdf') return 'pdf';
  if (const ['mp4', 'm4v', 'mov', 'webm'].contains(ext)) return 'video';
  return 'image';
}

class _InputError implements Exception {
  _InputError(this.message);

  final String message;
}

class _Tree {
  const _Tree({
    required this.usesPeriods,
    required this.labels,
    required this.periods,
    required this.subjects,
    required this.units,
    required this.topics,
    required this.members,
  });

  final bool usesPeriods;
  final Map<String, String> labels;
  final List<Map<String, dynamic>> periods;
  final List<Map<String, dynamic>> subjects;
  final List<Map<String, dynamic>> units;
  final List<Map<String, dynamic>> topics;
  final int members;
}

class ShareScreen extends StatefulWidget {
  const ShareScreen({
    super.key,
    required this.groupId,
    required this.groupName,
    this.initialSubjectId,
    this.initialUnitId,
    this.initialTopicId,
  });

  final String groupId;
  final String groupName;
  // Used when sharing straight from a topic page: the place is already chosen.
  final String? initialSubjectId;
  final String? initialUnitId;
  final String? initialTopicId;

  @override
  State<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends State<ShareScreen> {
  final _sb = Supabase.instance.client;
  final _url = TextEditingController();
  final _title = TextEditingController();
  final _body = TextEditingController();
  late Future<_Tree> _tree;
  String _mode = 'link'; // link, pdf, photo, note
  PlatformFile? _picked;
  int _pickedSize = 0;
  String? _subjectId;
  String? _unitId;
  String? _topicId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subjectId = widget.initialSubjectId;
    _unitId = widget.initialUnitId;
    _topicId = widget.initialTopicId;
    _tree = _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<_Tree> _load() async {
    final gid = widget.groupId;
    final profile = await _sb
        .from('group_academic_profiles')
        .select('uses_periods, label_config')
        .eq('group_id', gid)
        .single();
    final labels = Map<String, dynamic>.from(profile['label_config'] as Map)
        .map((k, v) => MapEntry(k, v.toString()));
    final periods = await _sb
        .from('academic_periods')
        .select('id, title')
        .eq('group_id', gid)
        .order('sequence_no')
        .order('created_at');
    final subjects = await _sb
        .from('subjects')
        .select('id, period_id, name')
        .eq('group_id', gid)
        .order('name');
    final units = await _sb
        .from('units')
        .select('id, subject_id, unit_number, title')
        .eq('group_id', gid)
        .order('unit_number');
    final topics = await _sb
        .from('topics')
        .select('id, unit_id, title')
        .eq('group_id', gid)
        .order('title');
    final members = await _sb
        .from('group_members')
        .select('user_id, status')
        .eq('group_id', gid);
    return _Tree(
      usesPeriods: profile['uses_periods'] as bool,
      labels: labels,
      periods: List<Map<String, dynamic>>.from(periods),
      subjects: List<Map<String, dynamic>>.from(subjects),
      units: List<Map<String, dynamic>>.from(units),
      topics: List<Map<String, dynamic>>.from(topics),
      members: members.where((m) => m['status'] == 'active').length,
    );
  }

  Future<void> _pickFile() async {
    final extensions = _mode == 'photo'
        ? const ['jpg', 'jpeg', 'png', 'webp']
        : _mode == 'video'
            ? const ['mp4', 'm4v', 'mov', 'webm']
            : const ['pdf'];
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (files.isEmpty) return; // cancelled
    final file = files.first;
    final size = (await file.length()) ?? 0;
    if (!mounted) return;
    final limit = _mode == 'video' ? _maxVideoBytes : _maxFileBytes;
    if (size > limit) {
      setState(() => _error =
          tr('That file is bigger than {0} MB. For a longer video, share a YouTube link.', {'0': limit ~/ (1024 * 1024)}));
      return;
    }
    setState(() {
      _picked = file;
      _pickedSize = size;
      _error = null;
    });
  }

  Future<String> _createResource(Map<String, dynamic> fields) async {
    final row = await _sb
        .from('resources')
        .insert({
          'group_id': widget.groupId,
          'created_by': _sb.auth.currentUser?.id,
          ...fields,
        })
        .select('id')
        .single();
    return row['id'] as String;
  }

  Future<String> _shareLink() async {
    final link = parseLink(_url.text);
    if (link == null) {
      throw _InputError(tr('Enter a valid web address, like youtube.com/...'));
    }
    final typed = _title.text.trim();
    final fallback = link.url.length > 200 ? link.url.substring(0, 200) : link.url;
    return _createResource({
      'resource_type': link.type,
      'title': typed.isEmpty ? fallback : typed,
      'source_url': link.url,
      'normalized_url': link.normalized,
      'provider': link.provider,
      'provider_id': link.providerId,
    });
  }

  Future<String> _shareNote() async {
    final title = _title.text.trim();
    final text = _body.text.trim();
    if (title.isEmpty || text.isEmpty) {
      throw _InputError(tr('Give the note a title and some text.'));
    }
    return _createResource({
      'resource_type': 'note',
      'title': title.length > 200 ? title.substring(0, 200) : title,
      'body': text,
    });
  }

  Future<String> _shareFile() async {
    final file = _picked;
    if (file == null) {
      throw _InputError(_mode == 'photo'
          ? tr('Choose a photo first.')
          : _mode == 'video'
              ? tr('Choose a video first.')
              : tr('Choose a PDF first.'));
    }
    final ext =
        file.name.contains('.') ? file.name.split('.').last.toLowerCase() : '';
    final mime = _mimeByExtension[ext];
    if (mime == null) {
      throw _InputError(
          tr('Only PDF, JPG, PNG, WebP, MP4, MOV and WebM files are allowed.'));
    }
    final typed = _title.text.trim();
    final name = file.name.length > 200 ? file.name.substring(0, 200) : file.name;
    String? resourceId;
    try {
      final bytes = await file.readAsBytes();
      // First the resource row: the storage rule checks that it exists.
      resourceId = await _createResource({
        'resource_type': _typeForExtension(ext),
        'title': typed.isEmpty ? name : typed,
      });
      // Then the file goes in the private locker: group / resource / filename.
      final safe = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final path = '${widget.groupId}/$resourceId/$safe';
      await _sb.storage.from('group-resources').uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: mime),
          );
      // Last, remember where the file is.
      await _sb.from('resource_assets').insert({
        'group_id': widget.groupId,
        'resource_id': resourceId,
        'storage_path': path,
        'mime_type': mime,
        'size_bytes': bytes.length,
      });
      return resourceId;
    } catch (_) {
      // Do not leave an empty resource behind when the upload fails.
      if (resourceId != null) {
        try {
          await _sb
              .from('resources')
              .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
              .eq('id', resourceId);
        } catch (_) {}
      }
      rethrow;
    }
  }

  // Puts the new resource on the chosen subject, unit or topic (if any).
  Future<void> _place(String resourceId) async {
    final Map<String, String?>? placement = _topicId != null
        ? {'topic_id': _topicId}
        : _unitId != null
            ? {'unit_id': _unitId}
            : _subjectId != null
                ? {'subject_id': _subjectId}
                : null;
    if (placement == null) return;
    await _sb.from('resource_placements').insert({
      'group_id': widget.groupId,
      'resource_id': resourceId,
      ...placement,
    });
  }

  // Everyone in the group sees the new item in the chat as a card.
  Future<void> _postToChat(String resourceId) async {
    try {
      await _sb.from('group_messages').insert({
        'group_id': widget.groupId,
        'sender_id': _sb.auth.currentUser?.id,
        'resource_id': resourceId,
      });
    } catch (_) {}
  }

  Future<void> _share() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String id;
      if (_mode == 'link') {
        id = await _shareLink();
      } else if (_mode == 'note') {
        id = await _shareNote();
      } else {
        id = await _shareFile();
      }
      await _place(id);
      await _postToChat(id);
      if (mounted) Navigator.pop(context, true);
    } on _InputError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _error = e.code == '23505'
            ? tr('This link was already shared in this group.')
            : tr('Could not share: {0}', {'0': e.message}));
      }
    } on StorageException catch (e) {
      if (mounted) setState(() => _error = tr('Upload failed: {0}', {'0': e.message}));
    } catch (e) {
      if (mounted) setState(() => _error = tr('Could not share: {0}', {'0': e}));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  InputDecoration _field(String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: AppColors.card,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.chipBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.chipBorder),
        ),
      );

  Widget _modeChip(String mode, String label) => AppChip(
        label: label,
        selected: _mode == mode,
        onTap: () {
          setState(() {
            _mode = mode;
            _picked = null;
            _error = null;
          });
        },
      );

  Widget _sourceFields() {
    if (_mode == 'link') {
      return TextField(
        controller: _url,
        keyboardType: TextInputType.url,
        decoration: _field(tr('Link (YouTube or any website)')),
      );
    }
    if (_mode == 'note') {
      return TextField(
        controller: _body,
        minLines: 5,
        maxLines: 10,
        textCapitalization: TextCapitalization.sentences,
        decoration: _field(tr('Write your note')),
      );
    }
    final file = _picked;
    final label = _mode == 'photo' ? 'photo' : _mode == 'video' ? 'video' : 'PDF';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (file != null) ...[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
                Text(
                  tr('{0} MB · private storage', {'0': (_pickedSize / (1024 * 1024)).toStringAsFixed(1)}),
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: AppChip(
            label: file == null ? tr('Choose a {0}', {'0': label}) : tr('Choose a different {0}', {'0': label}),
            onTap: _busy ? null : _pickFile,
          ),
        ),
      ],
    );
  }

  // One row of the "Where does it belong?" tree.
  Widget _row(String label, int level,
      {required bool selected, VoidCallback? onTap}) {
    const indent = [12.0, 24.0, 40.0, 56.0];
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(indent[level], 10, 12, 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.accentTint : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  color: selected ? AppColors.accentDark : AppColors.ink,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ),
            if (selected)
              Text(tr('Selected'),
                  style: TextStyle(
                      fontSize: 13,
                      color: AppColors.accentDark,
                      fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  List<Widget> _treeRows(_Tree t) {
    final rows = <Widget>[];
    void addSubjects(String? periodId, int level) {
      for (final s in t.subjects.where((s) => s['period_id'] == periodId)) {
        final sid = s['id'] as String;
        rows.add(_row(
          s['name'] as String,
          level,
          selected: _subjectId == sid && _unitId == null && _topicId == null,
          onTap: () {
            setState(() {
              _subjectId = sid;
              _unitId = null;
              _topicId = null;
            });
          },
        ));
        if (_subjectId != sid) continue;
        for (final u in t.units.where((u) => u['subject_id'] == sid)) {
          final uid = u['id'] as String;
          rows.add(_row(
            '${t.labels['unit']} ${u['unit_number']}: ${u['title']}',
            level + 1,
            selected: _unitId == uid && _topicId == null,
            onTap: () {
              setState(() {
                _unitId = uid;
                _topicId = null;
              });
            },
          ));
          if (_unitId != uid) continue;
          for (final x in t.topics.where((x) => x['unit_id'] == uid)) {
            final tid = x['id'] as String;
            rows.add(_row(
              x['title'] as String,
              level + 2,
              selected: _topicId == tid,
              onTap: () {
                setState(() {
                  _topicId = tid;
                });
              },
            ));
          }
        }
      }
    }

    if (t.usesPeriods) {
      for (final p in t.periods) {
        rows.add(_row(p['title'] as String, 0, selected: false));
        addSubjects(p['id'] as String, 1);
      }
    } else {
      for (final p in t.periods) {
        addSubjects(p['id'] as String, 1);
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<_Tree>(
          future: _tree,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(child: Text(tr('Could not load.\n{0}', {'0': snap.error})));
            }
            final t = snap.data!;
            final rows = _treeRows(t);
            return Column(
              children: [
                ScreenHeader(
                  title: tr('Share to {0}', {'0': widget.groupName}),
                  subtitle: tr('All {0} members will see it', {'0': t.members}),
                  leading: IconButton(
                    tooltip: tr('Back'),
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _modeChip('link', 'Link'),
                          _modeChip('pdf', 'PDF'),
                          _modeChip('photo', 'Photo'),
                          _modeChip('video', 'Video'),
                          _modeChip('note', 'Note'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _sourceFields(),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _title,
                        decoration: _field(
                            _mode == 'note' ? tr('Title') : tr('Title (optional)')),
                      ),
                      const SectionLabel('Where does it belong?'),
                      AppCard(
                        padding: const EdgeInsets.all(8),
                        child: rows.isEmpty
                            ? Padding(
                                padding: EdgeInsets.all(8),
                                child: Text(
                                  tr('No subjects yet. Add them under Academics.'),
                                  style: TextStyle(color: AppColors.muted),
                                ),
                              )
                            : Column(children: rows),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () {
                            setState(() {
                              _subjectId = null;
                              _unitId = null;
                              _topicId = null;
                            });
                          },
                          child: Text(tr('Skip, put it in the general feed')),
                        ),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_error!,
                              style: TextStyle(color: AppColors.error)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: AppButton(
                    label: _busy
                        ? tr('Sharing…')
                        : tr('Share with {0} members', {'0': t.members}),
                    onPressed: _busy ? null : _share,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
