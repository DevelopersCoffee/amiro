import 'dart:async';
import 'dart:convert';

import 'package:avatar_core/avatar_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:identity_core/identity_core.dart';

import '../analytics/analytics_consent_dialog.dart';
import '../analytics/analytics_providers.dart';
import '../avatar/avatar_defaults.dart';
import '../crash/crash_providers.dart';
import '../theme/amiro_card.dart';
import '../theme/amiro_theme.dart';
import '../theme/section_label.dart';
import '../analytics/analytics_funnel.dart';
import 'cloud_backup_consent_dialog.dart';
import 'cloud_backup_enable.dart';
import 'identity_providers.dart';
import 'profile_cloud.dart';

class IdentityEditScreen extends ConsumerStatefulWidget {
  const IdentityEditScreen({super.key});

  @override
  ConsumerState<IdentityEditScreen> createState() => _IdentityEditScreenState();
}

class _IdentityEditScreenState extends ConsumerState<IdentityEditScreen> {
  final _displayNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _bioController = TextEditingController();
  final _emailController = TextEditingController();
  final _restoreController = TextEditingController();
  final Map<String, bool> _isPublic = {
    'bio': false,
    'email': false,
    'mobile': false,
    'xHandle': false,
    'instagramHandle': false,
    'website': false,
  };
  AvatarGender _avatarGender = AvatarGender.male;
  bool _hydrated = false;
  bool _userEdited = false;
  bool _applying = false;
  bool _cloudBackupEnabled = false;
  bool _cloudPrefsLoaded = false;
  bool _crashUploadEnabled = false;
  bool _crashPrefsLoaded = false;
  bool _analyticsEnabled = false;
  bool _analyticsPrefsLoaded = false;
  Timer? _saveTimer;
  Future<void> _saveQueue = Future<void>.value();
  String? _status;
  String? _recoveryCode;

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _displayNameController,
      _usernameController,
      _bioController,
      _emailController,
    ]) {
      controller.addListener(_onEdited);
    }
    if (ref.read(profileCloudProvider).supportsRestore) {
      ref
          .read(profileCloudProvider)
          .recoveryCode()
          .catchError((Object _) => null)
          .then((code) {
            if (!mounted || code == null || code.isEmpty) return;
            setState(() => _recoveryCode = code);
          });
      ref.read(cloudBackupPreferencesProvider).isEnabled().then((enabled) {
        if (!mounted) return;
        setState(() {
          _cloudBackupEnabled = enabled;
          _cloudPrefsLoaded = true;
        });
      });
    }
    if (ref.read(crashIngestConfiguredProvider)) {
      ref.read(crashUploadPreferencesProvider).isEnabled().then((enabled) {
        if (!mounted) return;
        setState(() {
          _crashUploadEnabled = enabled;
          _crashPrefsLoaded = true;
        });
      });
    }
    if (ref.read(analyticsIngestConfiguredProvider)) {
      ref.read(analyticsPreferencesProvider).isEnabled().then((enabled) {
        if (!mounted) return;
        setState(() {
          _analyticsEnabled = enabled;
          _analyticsPrefsLoaded = true;
        });
      });
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _displayNameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    _emailController.dispose();
    _restoreController.dispose();
    super.dispose();
  }

  bool get _hasProfileText =>
      _displayNameController.text.trim().isNotEmpty ||
      _usernameController.text.trim().isNotEmpty ||
      _bioController.text.trim().isNotEmpty ||
      _emailController.text.trim().isNotEmpty;

  void _setEmailPublic(bool value) {
    setState(() => _isPublic['email'] = value);
    _onEdited();
  }

  void _onEdited() {
    if (_applying) return;
    _userEdited = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void _hydrateFromIdentity(Identity? identity) {
    if (_hydrated || _userEdited || identity == null) return;
    _hydrated = true;
    _applying = true;
    _displayNameController.text = identity.displayName;
    _usernameController.text = identity.username;
    _bioController.text = identity.bio ?? '';
    _emailController.text = identity.email ?? '';
    _applying = false;
    _avatarGender = resolveAvatarGender(identity);
    identity.privacy.forEach((key, flag) {
      if (_isPublic.containsKey(key)) {
        _isPublic[key] = flag.isPublic;
      }
    });
  }

  String? _avatarJsonWithGenderBody(Identity? existing) {
    final raw = existing?.avatarDefinitionJson;
    if (raw == null) return null;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final def = AvatarDefinition.fromJson(map);
    final aligned = alignAvatarToGender(def, _avatarGender);
    if (aligned == def) return raw;
    return jsonEncode(aligned.toJson());
  }

  Future<void> _save({bool announce = false}) {
    _saveTimer?.cancel();
    final run = _saveQueue.then((_) => _write(announce: announce));
    _saveQueue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _write({required bool announce}) async {
    final existing = ref.read(currentIdentityProvider).value;
    if (!announce && !_hasProfileText && existing == null) return;

    final identity = Identity(
      id: existing?.id ?? newIdentityId(),
      displayName: _displayNameController.text,
      username: _usernameController.text,
      bio: _bioController.text.isEmpty ? null : _bioController.text,
      email: _emailController.text.isEmpty ? null : _emailController.text,
      avatarGender: _avatarGender.wireName,
      avatarDefinitionJson:
          _avatarJsonWithGenderBody(existing) ?? existing?.avatarDefinitionJson,
      privacy: _isPublic.map((key, value) => MapEntry(key, PrivacyFlag(value))),
    );
    await ref.read(currentIdentityProvider.notifier).save(identity);
    final avatarLoaded = (identity.avatarDefinitionJson ?? '')
        .trim()
        .isNotEmpty;
    if (avatarLoaded) {
      unawaited(
        ref
            .read(analyticsFunnelProvider)
            .trySetupComplete(identity, avatarLoaded: true),
      );
    }
    var remote = false;
    final backupOn =
        _cloudBackupEnabled ||
        await ref.read(cloudBackupPreferencesProvider).isEnabled();
    if (backupOn) {
      remote = await ref.read(profileCloudProvider).push(identity);
    }
    if (!mounted) return;
    if (remote) {
      final code = await ref.read(profileCloudProvider).recoveryCode();
      if (!mounted) return;
      setState(() {
        _recoveryCode = code ?? _recoveryCode;
        _status = 'Saved on this phone and backed up';
      });
    } else {
      setState(() => _status = 'Saved on this phone');
    }
    if (announce && mounted) {
      final message = _status!;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            backgroundColor: AmiroColors.surface,
            title: const Text('Saved'),
            content: Text(message),
            actions: [
              FilledButton(
                key: const Key('savedDialogDone'),
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Done'),
              ),
            ],
          );
        },
      );
    }
  }

  Future<void> _setCrashUpload(bool enabled) async {
    await ref.read(crashUploadPreferencesProvider).setEnabled(enabled);
    if (!mounted) return;
    setState(() => _crashUploadEnabled = enabled);
  }

  Future<void> _setAnalytics(bool enabled) async {
    if (enabled && !_analyticsEnabled) {
      final accepted = await showAnalyticsConsentDialog(context);
      if (accepted != true || !mounted) return;
    }
    final prefs = ref.read(analyticsPreferencesProvider);
    final service = ref.read(analyticsServiceProvider);
    await prefs.setEnabled(enabled);
    if (!enabled) {
      await service.onConsentDisabled();
    }
    if (!mounted) return;
    setState(() => _analyticsEnabled = enabled);
  }

  Future<void> _setCloudBackup(bool enabled) async {
    if (!enabled && _cloudBackupEnabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            backgroundColor: AmiroColors.surface,
            title: const Text('Remove cloud backup?'),
            content: const Text(
              'Turning this off deletes your profile copy from our backup '
              'service, including public contact fields and the recovery code '
              'stored there. Your profile stays on this phone.',
            ),
            actions: [
              TextButton(
                key: const Key('cloudBackupRevokeCancel'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Keep backup'),
              ),
              FilledButton(
                key: const Key('cloudBackupRevokeConfirm'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Delete cloud copy'),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
      final revokeResult = await ref
          .read(profileCloudProvider)
          .revokeBackup(
            identityId: ref.read(currentIdentityProvider).value?.id,
          );
      if (!mounted) return;
      if (!revokeResult.success) {
        setState(
          () => _status =
              revokeResult.userMessage ??
              'Could not remove the cloud copy. Check your connection and try again.',
        );
        return;
      }
      setState(() => _recoveryCode = null);
    }
    if (enabled && !_cloudBackupEnabled) {
      final accepted = await confirmCloudBackupEnable(
        currentlyEnabled: _cloudBackupEnabled,
        showConsentDialog: () => showCloudBackupConsentDialog(context),
      );
      if (!accepted || !mounted) return;
    }
    await ref.read(cloudBackupPreferencesProvider).setEnabled(enabled);
    ref.invalidate(cloudBackupEnabledProvider);
    if (!mounted) return;
    setState(() => _cloudBackupEnabled = enabled);
    if (enabled && _hasProfileText) {
      await _save();
    }
  }

  Future<void> _claim() async {
    Identity? identity;
    try {
      identity = await ref
          .read(profileCloudProvider)
          .claim(_restoreController.text);
    } on SessionRefreshFailure {
      if (!mounted) return;
      setState(
        () => _status =
            'Could not reach the backup service. Check your connection and try again.',
      );
      return;
    }
    if (!mounted) return;
    if (identity == null) {
      setState(() => _status = 'That code did not match an Amiro');
      return;
    }
    await ref.read(currentIdentityProvider.notifier).save(identity);
    if (!mounted) return;
    _userEdited = false;
    _hydrated = false;
    setState(() {
      _hydrateFromIdentity(identity);
      _recoveryCode = _restoreController.text.trim();
      _status = 'Restored on this phone';
    });
  }

  @override
  Widget build(BuildContext context) {
    final identityAsync = ref.watch(currentIdentityProvider);
    _hydrateFromIdentity(identityAsync.value);
    final cloud = ref.watch(profileCloudProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Your Amiro')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AmiroSpacing.md,
          AmiroSpacing.md,
          AmiroSpacing.md,
          AmiroSpacing.md + MediaQuery.paddingOf(context).bottom + 72,
        ),
        children: [
          AmiroCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel('AVATAR'),
                const SizedBox(height: AmiroSpacing.sm),
                Text(
                  'Which avatar do you want to develop?',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: AmiroSpacing.md),
                SegmentedButton<AvatarGender>(
                  key: const Key('avatarGenderSelector'),
                  segments: const [
                    ButtonSegment(
                      value: AvatarGender.male,
                      label: Text('Male'),
                      icon: Icon(Icons.man_outlined),
                    ),
                    ButtonSegment(
                      value: AvatarGender.female,
                      label: Text('Female'),
                      icon: Icon(Icons.woman_outlined),
                    ),
                  ],
                  selected: {_avatarGender},
                  onSelectionChanged: (selected) {
                    setState(() => _avatarGender = selected.first);
                    _onEdited();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AmiroSpacing.md),
          AmiroCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel('PROFILE'),
                const SizedBox(height: AmiroSpacing.md),
                TextField(
                  key: const Key('displayNameField'),
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display name'),
                ),
                TextField(
                  key: const Key('usernameField'),
                  controller: _usernameController,
                  decoration: const InputDecoration(labelText: 'Username'),
                ),
                TextField(
                  key: const Key('bioField'),
                  controller: _bioController,
                  decoration: const InputDecoration(labelText: 'Bio'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AmiroSpacing.md),
          AmiroCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel('CONTACT'),
                const SizedBox(height: AmiroSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('emailField'),
                        controller: _emailController,
                        decoration: const InputDecoration(labelText: 'Email'),
                      ),
                    ),
                    const SizedBox(width: AmiroSpacing.sm),
                    Semantics(
                      label: 'Email public',
                      toggled: _isPublic['email'] ?? false,
                      onTap: () =>
                          _setEmailPublic(!(_isPublic['email'] ?? false)),
                      child: ExcludeSemantics(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Public',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(color: AmiroColors.textMuted),
                            ),
                            Switch(
                              key: const Key('emailPrivacyToggle'),
                              value: _isPublic['email'] ?? false,
                              onChanged: _setEmailPublic,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AmiroSpacing.lg),
          FilledButton(
            key: const Key('saveButton'),
            onPressed: () async => _save(announce: true),
            child: const Text('Save'),
          ),
          if (_status != null) ...[
            const SizedBox(height: AmiroSpacing.sm),
            Text(
              _status!,
              key: const Key('identitySaveStatus'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AmiroColors.textMuted),
            ),
          ],
          if (cloud.supportsRestore && _cloudPrefsLoaded) ...[
            const SizedBox(height: AmiroSpacing.md),
            AmiroCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionLabel('CLOUD BACKUP'),
                  const SizedBox(height: AmiroSpacing.sm),
                  Text(
                    'Off by default. Turn on to copy your profile to our '
                    'backup service for restore on another phone. Turning it '
                    'off deletes the server copy.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  Material(
                    color: Colors.transparent,
                    child: SwitchListTile(
                      key: const Key('cloudBackupToggle'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Back up my profile'),
                      value: _cloudBackupEnabled,
                      onChanged: (value) => unawaited(_setCloudBackup(value)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AmiroSpacing.md),
          ],
          if ((ref.watch(crashIngestConfiguredProvider) ||
                  ref.watch(analyticsIngestConfiguredProvider)) &&
              (_crashPrefsLoaded || _analyticsPrefsLoaded)) ...[
            AmiroCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionLabel('PRIVACY & DIAGNOSTICS'),
                  const SizedBox(height: AmiroSpacing.sm),
                  Text(
                    'Off by default. These never include encounter details or '
                    'contact fields from your passport.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (ref.watch(analyticsIngestConfiguredProvider) &&
                      _analyticsPrefsLoaded) ...[
                    const SizedBox(height: AmiroSpacing.sm),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        key: const Key('analyticsToggle'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Product analytics'),
                        subtitle: const Text(
                          'Anonymous counts like setup and first share',
                        ),
                        value: _analyticsEnabled,
                        onChanged: (value) => unawaited(_setAnalytics(value)),
                      ),
                    ),
                  ],
                  if (ref.watch(crashIngestConfiguredProvider) &&
                      _crashPrefsLoaded)
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        key: const Key('crashUploadToggle'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Share crash reports'),
                        value: _crashUploadEnabled,
                        onChanged: (value) => unawaited(_setCrashUpload(value)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AmiroSpacing.md),
          ],
          if (cloud.supportsRestore && _cloudPrefsLoaded) ...[
            AmiroCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionLabel('ANOTHER DEVICE'),
                  const SizedBox(height: AmiroSpacing.sm),
                  Text(
                    'Items you bought stay with the Google account that paid. '
                    'On the other phone, open Store and tap Restore purchases.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: AmiroSpacing.sm),
                  Text(
                    'Your name and avatar move with this code.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (_recoveryCode != null) ...[
                    const SizedBox(height: AmiroSpacing.sm),
                    SelectableText(
                      _recoveryCode!,
                      key: const Key('recoveryCode'),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                  const SizedBox(height: AmiroSpacing.md),
                  TextField(
                    key: const Key('restoreCodeField'),
                    controller: _restoreController,
                    decoration: const InputDecoration(
                      labelText: 'Code from your other phone',
                    ),
                  ),
                  const SizedBox(height: AmiroSpacing.sm),
                  OutlinedButton(
                    key: const Key('restoreCodeButton'),
                    onPressed: _claim,
                    child: const Text('Restore with code'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
