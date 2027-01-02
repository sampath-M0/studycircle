import '../../core/i18n/tr.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/user_avatar.dart';

const _avatarMimes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
};

/// Edit your own profile: photo, name and a short bio.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _sb = Supabase.instance.client;
  final _name = TextEditingController();
  final _about = TextEditingController();
  String? _avatarPath;
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  String get _me => _sb.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final row = await _sb
          .from('profiles')
          .select('display_name, about, avatar_path')
          .eq('id', _me)
          .single();
      if (!mounted) return;
      setState(() {
        _name.text = row['display_name'] as String;
        _about.text = (row['about'] as String?) ?? '';
        _avatarPath = row['avatar_path'] as String?;
        _loaded = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _error = tr('Could not load your profile: {0}', {'0': e});
        });
      }
    }
  }

  Future<void> _pickPhoto() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (files.isEmpty) return;
    final file = files.first;
    final size = (await file.length()) ?? 0;
    if (!mounted) return;
    if (size > 2 * 1024 * 1024) {
      setState(() => _error = tr('Please choose a photo under 2 MB.'));
      return;
    }
    final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : '';
    final mime = _avatarMimes[ext];
    if (mime == null) {
      setState(() => _error = tr('Use a JPG, PNG or WebP photo.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await file.readAsBytes();
      final old = _avatarPath;
      final path = '$_me/${DateTime.now().millisecondsSinceEpoch}.$ext';
      await _sb.storage.from('avatars').uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: mime),
          );
      await _sb.from('profiles').update({'avatar_path': path}).eq('id', _me);
      if (old != null) {
        try {
          await _sb.storage.from('avatars').remove([old]);
        } catch (_) {}
        forgetAvatar(old);
      }
      if (mounted) {
        setState(() {
          _avatarPath = path;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = tr('Could not upload the photo: {0}', {'0': e}));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = tr('Your name cannot be empty.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final about = _about.text.trim();
      await _sb.from('profiles').update({
        'display_name': name,
        'about': about.isEmpty ? null : about,
      }).eq('id', _me);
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

  InputDecoration _field(String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: AppColors.card,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.chipBorder),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: tr('Your profile'),
              subtitle: _sb.auth.currentUser?.email,
              leading: IconButton(
                tooltip: tr('Back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: !_loaded
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                      children: [
                        Center(
                          child: UserAvatar(
                            name: _name.text,
                            avatarPath: _avatarPath,
                            size: 96,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: AppChip(
                            label: _avatarPath == null
                                ? tr('Add a photo')
                                : tr('Change photo'),
                            onTap: _busy ? null : _pickPhoto,
                          ),
                        ),
                        const SizedBox(height: 20),
                        TextField(
                          controller: _name,
                          maxLength: 60,
                          decoration: _field(tr('Name')),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _about,
                          maxLength: 160,
                          minLines: 2,
                          maxLines: 4,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: _field(tr('About you (shown to your groups)')),
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(_error!,
                                style: TextStyle(color: AppColors.error)),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: AppButton(
                label: _busy ? tr('Please wait…') : tr('Save'),
                onPressed: (_busy || !_loaded) ? null : _save,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
