import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';

/// Adds an assignment or exam; it shows up under "Upcoming" on everyone's Home.
class AddDeadlineScreen extends StatefulWidget {
  const AddDeadlineScreen({
    super.key,
    required this.groupId,
    required this.groupName,
  });

  final String groupId;
  final String groupName;

  @override
  State<AddDeadlineScreen> createState() => _AddDeadlineScreenState();
}

class _AddDeadlineScreenState extends State<AddDeadlineScreen> {
  final _sb = Supabase.instance.client;
  final _title = TextEditingController();
  String _kind = 'assignment';
  DateTime? _due;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _due ?? now,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
    );
    if (!mounted) return;
    final time = t ?? const TimeOfDay(hour: 9, minute: 0);
    setState(() {
      _due = DateTime(d.year, d.month, d.day, time.hour, time.minute);
    });
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final due = _due;
    if (title.isEmpty || due == null) {
      setState(() => _error = tr('Add a title and pick a date.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _sb.from('deadlines').insert({
        'group_id': widget.groupId,
        'kind': _kind,
        'title': title,
        'due_at': due.toUtc().toIso8601String(),
        'created_by': _sb.auth.currentUser?.id,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = tr('Could not save: {0}', {'0': e});
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final due = _due;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: tr('Add to {0}', {'0': widget.groupName}),
              subtitle: tr('Everyone in the group will see it'),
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
                    children: [
                      AppChip(
                        label: tr('Assignment'),
                        selected: _kind == 'assignment',
                        onTap: () {
                          setState(() {
                            _kind = 'assignment';
                          });
                        },
                      ),
                      AppChip(
                        label: tr('Exam'),
                        selected: _kind == 'exam',
                        onTap: () {
                          setState(() {
                            _kind = 'exam';
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _title,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: tr('Title (for example DAA assignment 2)'),
                      filled: true,
                      fillColor: AppColors.card,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: AppColors.chipBorder),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppChip(
                      label: due == null
                          ? tr('Pick date and time')
                          : '${due.day}/${due.month}/${due.year}  ${_two(due.hour)}:${_two(due.minute)}',
                      selected: due != null,
                      onTap: _pickDate,
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_error!,
                          style: TextStyle(color: AppColors.error)),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: AppButton(
                label: _busy ? tr('Saving…') : tr('Save'),
                onPressed: _busy ? null : _save,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
