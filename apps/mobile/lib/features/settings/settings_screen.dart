import '../../core/i18n/tr.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/i18n/language_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/moderation.dart';
import '../../core/widgets/user_avatar.dart';
import '../profile/profile_screen.dart';
import 'blocked_screen.dart';

const _appVersion = '1.0.0 (beta)';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _sb = Supabase.instance.client;
  String _name = '';
  String? _about;
  String? _avatarPath;
  Map<String, bool> _prefs = {};
  bool _loaded = false;

  String get _me => _sb.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _load() async {
    try {
      final row = await _sb
          .from('profiles')
          .select('display_name, about, avatar_path, notification_prefs')
          .eq('id', _me)
          .single();
      final raw = Map<String, dynamic>.from(row['notification_prefs'] as Map);
      if (!mounted) return;
      setState(() {
        _name = row['display_name'] as String;
        _about = row['about'] as String?;
        _avatarPath = row['avatar_path'] as String?;
        _prefs = raw.map((k, v) => MapEntry(k, v == true));
        _loaded = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
        });
      }
      _snack(tr('Could not load your settings: {0}', {'0': e}));
    }
  }

  Future<void> _setPref(String key, bool value) async {
    setState(() {
      _prefs[key] = value;
    });
    try {
      await _sb
          .from('profiles')
          .update({'notification_prefs': _prefs}).eq('id', _me);
    } catch (e) {
      _snack(tr('Could not save that choice: {0}', {'0': e}));
    }
  }

  Future<void> _editProfile() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const ProfileScreen()),
    );
    if (mounted) _load();
  }

  Future<void> _changePassword() async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Change password')),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('New password (8+ characters)')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(tr('Change')),
          ),
        ],
      ),
    );
    if (password == null) return;
    if (password.length < 8) {
      _snack(tr('Use at least 8 characters.'));
      return;
    }
    try {
      await _sb.auth.updateUser(UserAttributes(password: password));
      _snack(tr('Password changed.'));
    } on AuthException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack(tr('Could not change the password: {0}', {'0': e}));
    }
  }

  Future<void> _logout() async {
    final yes = await confirmDialog(context,
        title: tr('Log out?'), message: tr('You can log in again any time.'), action: tr('Log out'));
    if (!yes) return;
    await _sb.auth.signOut();
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _deleteAccount() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete your account?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('This permanently removes your login, your profile, and everything you shared or wrote. It cannot be undone.'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: InputDecoration(labelText: tr('Type DELETE to confirm')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () =>
                Navigator.pop(ctx, controller.text.trim() == 'DELETE'),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _sb.rpc('delete_my_account');
      try {
        await _sb.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } on PostgrestException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack(tr('Could not delete the account: {0}', {'0': e}));
    }
  }

  Widget _row(String label, {VoidCallback? onTap, Color? color, String? hint}) {
    return AppCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(label),
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: color ?? AppColors.ink)),
                if (hint != null)
                  Text(tr(hint),
                      style: TextStyle(fontSize: 13, color: AppColors.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _gap(Widget w) =>
      Padding(padding: const EdgeInsets.only(bottom: 12), child: w);

  Widget _switch(String label, String key) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr(label), style: const TextStyle(fontSize: 15)),
        value: _prefs[key] ?? true,
        onChanged: (v) => _setPref(key, v),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: tr('Settings'),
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
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      children: [
                        _gap(
                          AppCard(
                            onTap: _editProfile,
                            child: Row(
                              children: [
                                UserAvatar(name: _name, avatarPath: _avatarPath),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(_name,
                                          style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.ink)),
                                      Text(
                                        (_about == null || _about!.isEmpty)
                                            ? tr('Edit your profile')
                                            : _about!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 13, color: AppColors.muted),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right),
                              ],
                            ),
                          ),
                        ),
                        const SectionLabel('Appearance'),
                        _gap(
                          AppCard(
                            child: ValueListenableBuilder<AppThemeMode>(
                              valueListenable: ThemeController.mode,
                              builder: (context, current, _) => Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final m in AppThemeMode.values)
                                    AppChip(
                                      label: m == AppThemeMode.system
                                          ? tr('Match my phone')
                                          : m == AppThemeMode.light
                                              ? tr('Light')
                                              : tr('Dark'),
                                      selected: current == m,
                                      onTap: () => ThemeController.set(m),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SectionLabel('Language'),
                        _gap(
                          AppCard(
                            child: ValueListenableBuilder<String>(
                              valueListenable: LanguageController.code,
                              builder: (context, current, _) => Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final entry in LanguageController.names.entries)
                                    AppChip(
                                      label: entry.value,
                                      selected: current == entry.key,
                                      onTap: () => LanguageController.set(entry.key),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SectionLabel('Notifications'),
                        _gap(
                          AppCard(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 4),
                            child: Column(
                              children: [
                                _switch(tr('New messages'), 'messages'),
                                _switch(tr('New shared items'), 'shares'),
                                _switch(tr('New members'), 'joins'),
                                _switch(tr('Mentions'), 'mentions'),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text(
                            tr('Your choices are saved now. Alerts on your phone arrive in a later update.'),
                            style: TextStyle(fontSize: 13, color: AppColors.muted),
                          ),
                        ),
                        const SectionLabel('Privacy and safety'),
                        _gap(_row(tr('Blocked people'),
                            hint: tr('Unblock someone you blocked'),
                            onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute<void>(
                                      builder: (_) => const BlockedScreen()),
                                ))),
                        const SectionLabel('Account'),
                        _gap(_row(tr('Change password'), onTap: _changePassword)),
                        _gap(_row(tr('Log out'), onTap: _logout)),
                        _gap(_row(tr('Delete account'),
                            color: AppColors.error,
                            hint: tr('Removes your login and everything you shared'),
                            onTap: _deleteAccount)),
                        const SectionLabel('About'),
                        _gap(_row(tr('StudyCircle'),
                            hint: tr('Version {0}', {'0': _appVersion}))),
                        Text(
                          tr('The privacy policy and terms will be linked here before the public launch.'),
                          style: TextStyle(fontSize: 13, color: AppColors.muted),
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
