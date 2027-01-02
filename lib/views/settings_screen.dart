import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/nudgy_persona.dart';
import '../presenters/ai_coach_presenter.dart';
import '../presenters/capture_inbox_presenter.dart';
import '../presenters/app_lock_presenter.dart';
import '../presenters/auth_presenter.dart';
import 'treasury/capture/capture_settings_sheet.dart';
import '../presenters/fasting_presenter.dart';
import '../presenters/nutrition_presenter.dart';
import '../presenters/onboarding_presenter.dart';
import '../presenters/settings_presenter.dart';
import '../presenters/stats_presenter.dart';
import '../presenters/sync_presenter.dart';
import '../presenters/update_presenter.dart';
import '../presenters/voice_assistant_presenter.dart';
import '../services/local_storage_service.dart';
import '../services/notification_service.dart';
import '../services/storage_service.dart';
import '../utils/app_spacing.dart';
import '../utils/hub_hero_slots.dart';
import 'app_lock/app_lock_settings.dart';
import 'auth/login_view.dart';
import 'onboarding/onboarding_flow.dart';
import 'settings/notification_settings_sheet.dart';
import 'settings/restore_backup_sheet.dart';
import 'stats_view.dart';
import 'widgets/chat_markdown.dart';
import 'widgets/on_device_model_picker.dart';
import 'widgets/system/system.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.fastingPresenter,
    required this.authPresenter,
    required this.settingsPresenter,
    this.syncPresenter,
    this.nutritionPresenter,
    this.statsPresenter,
    this.aiCoachPresenter,
    this.updatePresenter,
    this.storageService,
    this.notificationService,
    this.localStorage,
    this.onboardingPresenter,
    this.appLockPresenter,
    this.captureInboxPresenter,
    this.voiceAssistantPresenter,
  });

  final FastingPresenter fastingPresenter;
  final AuthPresenter authPresenter;
  final SettingsPresenter settingsPresenter;
  final SyncPresenter? syncPresenter;
  final NutritionPresenter? nutritionPresenter;
  final StatsPresenter? statsPresenter;
  final AiCoachPresenter? aiCoachPresenter;
  final UpdatePresenter? updatePresenter;
  final StorageService? storageService;
  final NotificationService? notificationService;

  /// Concrete storage for the cloud-backup restore flow (needs
  /// export/import helpers not on the abstract [StorageService]).
  final LocalStorageService? localStorage;

  /// Drives the "Replay the Awakening" entry — reused instance owned by AppShell.
  final OnboardingPresenter? onboardingPresenter;

  /// The app lock (owned by FastingApp). Null hides the Security section.
  final AppLockPresenter? appLockPresenter;

  /// Capture Inbox settings entry (Plan 070); hidden off Android.
  final CaptureInboxPresenter? captureInboxPresenter;

  /// Voice assistant settings (Android only).
  final VoiceAssistantPresenter? voiceAssistantPresenter;

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold.large(
      title: 'Settings',
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(
              top: AppSpacing.sm,
              bottom: AppSpacing.xl,
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                authPresenter,
                settingsPresenter,
                if (nutritionPresenter != null) nutritionPresenter!,
                if (statsPresenter != null) statsPresenter!,
                if (updatePresenter != null) updatePresenter!,
                if (voiceAssistantPresenter != null) voiceAssistantPresenter!,
              ]),
              builder: (context, _) => AppGroupedList(
                sections: [
                  _accountGroupSection(context),
                  if (appLockPresenter != null) _securitySection(),
                  _hubRingsSection(context),
                  if (voiceAssistantPresenter != null &&
                      voiceAssistantPresenter!.isSupported)
                    _voiceAssistantSection(context),
                  if (authPresenter.isSignedIn) _cloudAiSection(context),
                  _nudgyPersonaSection(context),
                  if (nutritionPresenter != null) _foodLearningSection(context),
                  _dataSection(context),
                  _aboutSection(context),
                  _developerSection(context),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  AppGroupedListSection _accountGroupSection(BuildContext context) {
    final theme = Theme.of(context);
    final children = <Widget>[];

    // Account
    if (authPresenter.isSignedIn) {
      final email = authPresenter.userEmail ?? 'Signed in';
      final avatarUrl = authPresenter.userAvatarUrl;
      children.addAll([
        AppListTile(
          insetGrouped: true,
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.15),
            backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
            child: avatarUrl == null
                ? Icon(Icons.person, color: theme.colorScheme.primary, size: 18)
                : null,
          ),
          title: Text(email),
          trailing: Icon(
            Icons.check_circle,
            color: theme.colorScheme.tertiary,
            size: 16,
          ),
        ),
        if (syncPresenter != null)
          ListenableBuilder(
            listenable: syncPresenter!,
            builder: (context, _) => AppListTile(
              insetGrouped: true,
              leading: syncPresenter!.isSyncing
                  ? const SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  : const AppIconBadge(icon: Icons.sync),
              title: Text(syncPresenter!.statusLabel),
              trailing: TextButton(
                onPressed: syncPresenter!.isSyncing
                    ? null
                    : () async {
                        try {
                          await syncPresenter!.forceSync();
                        } catch (e) {
                          if (context.mounted) {
                            AppToast.error(context, 'Sync failed: $e');
                          }
                        }
                      },
                child: const Text('Sync Now'),
              ),
            ),
          ),
        AppListTile(
          insetGrouped: true,
          leading: AppIconBadge(
            icon: Icons.logout,
            color: theme.colorScheme.error,
          ),
          title: Text(
            'Sign Out',
            style: TextStyle(color: theme.colorScheme.error),
          ),
          onTap: () async {
            final confirm = await AppConfirmDialog.confirm(
              context: context,
              title: 'Sign Out',
              body: 'Your local data stays safe on this device.',
              confirmLabel: 'Sign Out',
              isDestructive: true,
            );
            if (confirm) await authPresenter.signOut();
          },
        ),
      ]);
    } else {
      children.add(AppListTile(
        insetGrouped: true,
        leading: const AppIconBadge(icon: Icons.cloud_outlined),
        title: const Text('Cloud Sync'),
        subtitle: const Text('Sign in to back up and sync'),
        trailing: const Icon(Icons.chevron_right, size: 18),
        onTap: () => LoginView.show(context, authPresenter),
      ));
    }

    // Profile
    if (statsPresenter != null) {
      final stats = statsPresenter!.stats;
      children.add(AppListTile(
        insetGrouped: true,
        leading: AppIconBadge(
          icon: Icons.shield_outlined,
          color: theme.colorScheme.primary,
        ),
        title: const Text('Character'),
        subtitle: Text('Level ${stats.level} · ${stats.currentXp} XP'),
        trailing: const Icon(Icons.chevron_right, size: 18),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => Scaffold(
              body: StatsView(
                presenter: statsPresenter!,
                fastingPresenter: fastingPresenter,
                authPresenter: authPresenter,
                syncPresenter: syncPresenter,
                settingsPresenter: settingsPresenter,
                aiCoachPresenter: aiCoachPresenter,
              ),
            ),
          ),
        ),
      ));
    }

    // Notification preferences
    if (storageService != null) {
      children.add(AppListTile(
        insetGrouped: true,
        leading: const AppIconBadge(icon: Icons.notifications_outlined),
        title: const Text('Notification preferences'),
        subtitle: const Text('Level-up, weight reminder, finance alerts'),
        trailing: const Icon(Icons.chevron_right, size: 18),
        onTap: () => showNotificationSettingsSheet(
          context,
          storage: storageService!,
          notifications: notificationService ?? NotificationService(),
          onMasterReenabled: fastingPresenter.rearmAlarms,
        ),
      ));
    }

    // Capture transactions from bank / e-wallet notifications (Plan 070).
    final capture = captureInboxPresenter;
    if (capture != null && capture.isSupported) {
      children.add(ListenableBuilder(
        listenable: capture,
        builder: (context, _) => AppListTile(
          insetGrouped: true,
          leading: const AppIconBadge(icon: Icons.move_to_inbox_outlined),
          title: const Text('Capture transactions'),
          subtitle: Text(capture.settingsSummary),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () => showCaptureSettingsSheet(context, presenter: capture),
        ),
      ));
    }

    // Appearance
    children.add(Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 4,
      ),
      child: Row(
        children: [
          const AppIconBadge(icon: Icons.palette_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Theme', style: theme.textTheme.bodyLarge),
          ),
          AppSegmentedControl<ThemeMode>(
            selected: settingsPresenter.themeMode,
            onChanged: (mode) {
              settingsPresenter.setThemeMode(mode);
            },
            segments: const [
              (value: ThemeMode.system, label: 'Auto', icon: null),
              (value: ThemeMode.light, label: 'Light', icon: null),
              (value: ThemeMode.dark, label: 'Dark', icon: null),
            ],
          ),
        ],
      ),
    ));

    return AppGroupedListSection(
      title: 'Account',
      footer: 'Theme follows your device by default.',
      children: children,
    );
  }

  AppGroupedListSection _securitySection() => AppGroupedListSection(
        title: 'Security',
        footer: AppLockSettingsTiles.footer,
        children: [AppLockSettingsTiles(presenter: appLockPresenter!)],
      );

  AppGroupedListSection _hubRingsSection(BuildContext context) {
    final theme = Theme.of(context);
    // Show the resolved slots so the controls reflect what the Hub renders,
    // including the non-faster macro-split default when unconfigured.
    final slots = resolveHeroSlots(
      configured: settingsPresenter.heroSlots,
      hasEverFasted: fastingPresenter.history.isNotEmpty,
    );

    final children = <Widget>[
      for (var i = 0; i < slots.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              AppIconBadge(icon: _heroSlotIcon(slots[i])),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Ring ${i + 1}', style: theme.textTheme.bodyLarge),
              ),
              DropdownButton<HubHeroSlot>(
                value: slots[i],
                underline: const SizedBox.shrink(),
                onChanged: (value) {
                  if (value == null) return;
                  final next = List<HubHeroSlot>.from(slots);
                  next[i] = value;
                  settingsPresenter.setHeroSlots(next);
                },
                items: [
                  for (final s in HubHeroSlot.values)
                    DropdownMenuItem(value: s, child: Text(_heroSlotLabel(s))),
                ],
              ),
            ],
          ),
        ),
      if (settingsPresenter.heroSlots != null)
        AppListTile(
          leading: const AppIconBadge(icon: Icons.restart_alt),
          title: const Text('Reset to default'),
          onTap: () => settingsPresenter.setHeroSlots(null),
        ),
    ];

    return AppGroupedListSection(
      title: 'Hub rings',
      footer: 'Choose the metric each hero ring shows. Non-fasters default the '
          'first ring to the macro split.',
      children: children,
    );
  }

  static IconData _heroSlotIcon(HubHeroSlot slot) => switch (slot) {
        HubHeroSlot.fast => Icons.timer_outlined,
        HubHeroSlot.food => Icons.restaurant,
        HubHeroSlot.move => Icons.directions_run,
        HubHeroSlot.macros => Icons.egg_alt_outlined,
        HubHeroSlot.finance => Icons.account_balance_wallet_outlined,
      };

  static String _heroSlotLabel(HubHeroSlot slot) => switch (slot) {
        HubHeroSlot.fast => 'Fast',
        HubHeroSlot.food => 'Food',
        HubHeroSlot.move => 'Move',
        HubHeroSlot.macros => 'Macros',
        HubHeroSlot.finance => 'Budget',
      };

  AppGroupedListSection _voiceAssistantSection(BuildContext context) {
    final theme = Theme.of(context);
    final assistant = voiceAssistantPresenter!;
    final isDefault = assistant.isDefaultAssistant;
    return AppGroupedListSection(
      title: 'Voice & Assistant',
      footer: 'Set Nudgr as your default digital assistant to open Nudgy by '
          'long-pressing the Power or Home button (you can switch back to '
          'Gemini anytime). To keep Gemini on the Power button, add the '
          '"Ask Nudgy" Quick Settings tile, long-press the Nudgr app icon, '
          'or long-press ✨ in the Hub.',
      children: [
        AppListTile(
          insetGrouped: true,
          leading: AppIconBadge(
            icon: Icons.assistant_outlined,
            color: isDefault ? theme.colorScheme.primary : null,
          ),
          title: const Text('Default digital assistant'),
          subtitle: Text(
            isDefault
                ? 'Active — long-press Power/Home opens Nudgy'
                : 'Tap to choose between Nudgr and Gemini',
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isDefault)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.check_circle,
                    color: theme.colorScheme.tertiary,
                    size: 16,
                  ),
                ),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
          onTap: () async {
            final opened = await assistant.openAssistantSettings();
            if (!opened && context.mounted) {
              AppToast.show(
                context,
                'Open Android Settings → Apps → Default apps → Digital assistant.',
              );
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          child: Row(
            children: [
              AppIconBadge(
                icon: Icons.mic_none_rounded,
                color: settingsPresenter.voiceAutoSend
                    ? theme.colorScheme.primary
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Auto-send after speaking',
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Send hands-free when you pause. Turn off to edit '
                      'the transcript in the text box first.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: settingsPresenter.voiceAutoSend,
                onChanged: settingsPresenter.setVoiceAutoSend,
              ),
            ],
          ),
        ),
      ],
    );
  }

  AppGroupedListSection _cloudAiSection(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final useCloud = settingsPresenter.useCloudAi;
    final coach = aiCoachPresenter;

    return AppGroupedListSection(
      title: 'AI Engine',
      footer: useCloud
          ? 'Cloud AI uses Claude via AWS Bedrock when signed in, falling '
              'back to your downloaded on-device model when offline.'
          : 'Offline mode keeps chat, quick logging, meal parsing, expense '
              'classification, and photo/receipt scanning on your device with '
              'Gemma 4. Deep audits and destructive edits stay on Cloud AI.',
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AppIconBadge(
                    icon: useCloud
                        ? Icons.cloud_outlined
                        : Icons.phone_android_outlined,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          useCloud ? 'Cloud AI' : 'On-device AI (Offline)',
                          style: theme.textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          useCloud
                              ? 'AWS Bedrock · fastest & most accurate'
                              : 'Runs locally on your phone · private & offline',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(
                    value: true,
                    icon: Icon(Icons.cloud_outlined, size: 16),
                    label: Text('Cloud'),
                  ),
                  ButtonSegment<bool>(
                    value: false,
                    icon: Icon(Icons.phone_android_outlined, size: 16),
                    label: Text('Offline'),
                  ),
                ],
                selected: {useCloud},
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) return;
                  settingsPresenter.setUseCloudAi(selection.first);
                },
              ),
              if (coach != null) ...[
                const SizedBox(height: 14),
                Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 12),
                ListenableBuilder(
                  listenable: coach,
                  builder: (context, _) =>
                      OnDeviceModelPicker(presenter: coach),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  AppGroupedListSection _nudgyPersonaSection(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final persona = settingsPresenter.nudgyPersona;

    return AppGroupedListSection(
      title: 'Nudgy Persona',
      footer: 'Applies to both Cloud AI and On-device AI. '
          'Custom style adjusts voice and tone only.',
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AppIconBadge(
                    icon: Icons.record_voice_over_outlined,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          persona.preset.label,
                          style: theme.textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          persona.preset.subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in NudgyPersonaPreset.values)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: persona.preset == preset,
                      onSelected: (_) =>
                          settingsPresenter.setNudgyPersonaPreset(preset),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 12),
              _NudgyCustomStyleField(
                savedValue: persona.customStyle,
                onSave: settingsPresenter.setNudgyCustomPersona,
              ),
            ],
          ),
        ),
      ],
    );
  }

  AppGroupedListSection _foodLearningSection(BuildContext context) {
    final theme = Theme.of(context);
    final p = nutritionPresenter!;
    return AppGroupedListSection(
      title: 'Food learning',
      footer: 'Foods you log confidently are saved here for instant lookup '
          'next time. If a wrong food got stuck (e.g. typing "rice" returns '
          'a rice dessert), reset to clear and start fresh.',
      children: [
        ListenableBuilder(
          listenable: p,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              children: [
                const AppIconBadge(icon: Icons.menu_book_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Learned foods', style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 2),
                      Text(
                        '${p.learnedFoodCount} saved',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: p.learnedFoodCount == 0
                      ? null
                      : () => _confirmReset(context, p),
                  child: const Text('Reset'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmReset(
      BuildContext context, NutritionPresenter presenter) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset learned foods?'),
        content: Text(
          'This clears all ${presenter.learnedFoodCount} saved foods. '
          'Next time you log them, the AI will resolve from scratch.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await presenter.clearLearnedFoods();
      if (context.mounted) {
        AppToast.success(context, 'Learned foods reset.');
      }
    }
  }

  AppGroupedListSection _dataSection(BuildContext context) {
    final theme = Theme.of(context);
    return AppGroupedListSection(
      title: 'Data',
      children: [
        AppListTile(
          insetGrouped: true,
          leading: const AppIconBadge(icon: Icons.upload_file),
          title: const Text('Export Data'),
          subtitle: const Text('Copy data to clipboard'),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () async {
            final data = await fastingPresenter.exportData();
            if (!context.mounted) return;
            await showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Export Data'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Copy this code and save it somewhere safe:'),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(8),
                      color: Colors.black12,
                      constraints: const BoxConstraints(maxHeight: 150),
                      child: SingleChildScrollView(
                        child: Text(
                          data,
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 10),
                        ),
                      ),
                    ),
                  ],
                ),
                actions: [
                  TextButton.icon(
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy to Clipboard'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: data));
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                        AppToast.success(context, 'Data copied to clipboard');
                      }
                    },
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          },
        ),
        AppListTile(
          insetGrouped: true,
          leading: AppIconBadge(
            icon: Icons.download,
            color: theme.colorScheme.tertiary,
          ),
          title: const Text('Import Data'),
          subtitle: const Text('Restore from clipboard / code'),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () async {
            final controller = TextEditingController();
            await showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Import Data'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                        'Paste your data code here. WARNING: This will overwrite current data!'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: controller,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: 'Paste data here...',
                      ),
                    ),
                  ],
                ),
                actions: [
                  TextButton.icon(
                    icon: const Icon(Icons.content_paste),
                    label: const Text('Paste'),
                    onPressed: () async {
                      final data =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null) {
                        controller.text = data!.text!;
                      }
                    },
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                  TextButton(
                    onPressed: () async {
                      if (controller.text.isEmpty) return;
                      try {
                        await fastingPresenter.importData(controller.text);
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          AppToast.success(
                              context, 'Data imported successfully');
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          AppToast.error(ctx, 'Import failed: $e');
                        }
                      }
                    },
                    child: const Text('Import'),
                  ),
                ],
              ),
            );
          },
        ),
        if (authPresenter.isSignedIn &&
            authPresenter.userId != null &&
            localStorage != null)
          AppListTile(
            insetGrouped: true,
            leading: AppIconBadge(
              icon: Icons.history,
              color: theme.colorScheme.tertiary,
            ),
            title: const Text('Restore from cloud backup'),
            subtitle: const Text('Roll back to an earlier daily snapshot'),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => showRestoreBackupSheet(
              context,
              storage: localStorage!,
              userId: authPresenter.userId!,
            ),
          ),
        AppListTile(
          insetGrouped: true,
          leading: AppIconBadge(
            icon: Icons.delete_forever,
            color: theme.colorScheme.error,
          ),
          title: Text(
            'Clear All Data',
            style: TextStyle(color: theme.colorScheme.error),
          ),
          subtitle: const Text('Delete all fasting history and quests'),
          onTap: () async {
            final confirm = await AppConfirmDialog.confirm(
              context: context,
              title: 'Clear All Data',
              body:
                  'This will delete ALL your data including fasting history and quests. This cannot be undone.',
              confirmLabel: 'Delete All',
              isDestructive: true,
            );
            if (confirm) {
              await fastingPresenter.clearAllData();
              if (context.mounted) {
                AppToast.success(context, 'All data cleared');
              }
            }
          },
        ),
      ],
    );
  }

  AppGroupedListSection _aboutSection(BuildContext context) {
    final theme = Theme.of(context);
    final up = updatePresenter;
    final version = up?.currentVersion ?? '—';
    final remoteVersion = up?.latestManifest?.version;
    final hasUpdate = up?.updateAvailable ?? false;
    final apkUrl = up?.latestManifest?.apkUrl;

    return AppGroupedListSection(
      title: 'About',
      children: [
        if (onboardingPresenter != null)
          AppListTile(
            insetGrouped: true,
            leading: const AppIconBadge(icon: Icons.auto_awesome),
            title: const Text('Replay the Awakening'),
            subtitle: const Text('Re-run first-run setup, prefilled'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final op = onboardingPresenter!;
              op.prefillFromSavedProfile();
              op.goToStep(0);
              OnboardingFlow.show(context, op);
            },
          ),
        AppListTile(
          insetGrouped: true,
          leading: const AppIconBadge(icon: Icons.info_outline),
          title: const Text('Version'),
          subtitle: Text(
            hasUpdate && remoteVersion != null
                ? '$version · update to $remoteVersion available'
                : version,
          ),
          trailing: _versionTrailing(context, up, apkUrl),
        ),
        if (hasUpdate)
          AppListTile(
            insetGrouped: true,
            leading: AppIconBadge(
              icon: Icons.system_update,
              color: theme.colorScheme.primary,
            ),
            title: Text(
              up?.readyToInstall == true
                  ? 'Update ready to install'
                  : 'Update available',
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: up?.latestManifest?.releaseNotes.isNotEmpty == true
                ? Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: ChatMarkdown(
                      up!.latestManifest!.releaseNotes,
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  )
                : const Text('Tap to download the latest APK.'),
            trailing: up?.isDownloading == true
                ? null
                : Icon(
                    Icons.chevron_right,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
            onTap: up == null || up.isDownloading
                ? null
                : () => _triggerUpdateAction(context, up, apkUrl),
          ),
      ],
    );
  }

  Future<void> _triggerUpdateAction(
      BuildContext context, UpdatePresenter up, String? apkUrl) async {
    if (up.state == UpdateFlowState.readyToInstall) {
      AppToast.show(context, 'Opening installer…');
      final error = await up.installUpdate();
      if (!context.mounted) return;
      if (error != null) {
        AppToast.error(context, 'Could not open installer: $error');
      }
      return;
    }
    if (up.canSelfUpdate) {
      up.downloadUpdate();
      return;
    }
    // Non-Android fallback: open the release URL externally.
    if (apkUrl == null) return;
    final ok = await launchUrl(
      Uri.parse(apkUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!context.mounted) return;
    if (ok) {
      AppToast.success(context, 'Opening download in browser…');
    } else {
      AppToast.error(context, 'Could not open the update link.');
    }
  }

  /// Trailing action for the Version tile, mirroring the update-flow states:
  /// Check → Update (in-app download) → progress → Install / Retry.
  Widget? _versionTrailing(
      BuildContext context, UpdatePresenter? up, String? apkUrl) {
    if (up == null) return null;

    if (up.updateAvailable) {
      switch (up.state) {
        case UpdateFlowState.downloading:
          return SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: up.downloadProgress,
            ),
          );
        case UpdateFlowState.readyToInstall:
          return FilledButton.tonal(
            onPressed: () => _triggerUpdateAction(context, up, apkUrl),
            child: const Text('Install'),
          );
        case UpdateFlowState.error:
          return FilledButton.tonal(
            onPressed: up.downloadUpdate,
            child: const Text('Retry'),
          );
        default:
          return FilledButton.tonal(
            onPressed: () => _triggerUpdateAction(context, up, apkUrl),
            child: const Text('Update'),
          );
      }
    }

    if (up.isChecking) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return TextButton(
      onPressed: () async {
        await up.checkForUpdates();
        if (!context.mounted) return;
        if (!up.updateAvailable) {
          AppToast.show(context, 'You’re on the latest version.');
        }
      },
      child: const Text('Check'),
    );
  }

  AppGroupedListSection _developerSection(BuildContext context) {
    return AppGroupedListSection(
      title: 'Developer',
      children: [
        AppListTile(
          insetGrouped: true,
          leading: const AppIconBadge(icon: Icons.science),
          title: const Text('Add Test Data'),
          subtitle: const Text('Add sample fasting records'),
          onTap: () {
            fastingPresenter.addTestData();
            AppToast.success(context, 'Test data added');
          },
        ),
        AppListTile(
          insetGrouped: true,
          leading: const AppIconBadge(icon: Icons.notifications_active),
          title: const Text('Test Notification'),
          subtitle: const Text('Check if notifications work'),
          onTap: () async {
            final result = await fastingPresenter.testNotification();
            if (!context.mounted) return;
            switch (result) {
              case NotificationTestResult.sent:
                AppToast.show(context, 'Notification sent! Check status bar.');
              case NotificationTestResult.disabledInApp:
                AppToast.show(
                    context,
                    'Notifications are turned off — enable them in '
                    'Notification preferences.');
              case NotificationTestResult.blockedBySystem:
                showDialog<void>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('Notifications blocked'),
                    content: const Text(
                        'Android is blocking notifications for this app, so '
                        'nothing was sent. Allow notifications for Nudgr in '
                        'system settings, then test again.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(dialogCtx);
                          (notificationService ?? NotificationService())
                              .openSystemNotificationSettings();
                        },
                        child: const Text('Open settings'),
                      ),
                    ],
                  ),
                );
            }
          },
        ),
        // TEMP — remove once cloud AI is verified working in prod
        if (nutritionPresenter != null)
          AppListTile(
            insetGrouped: true,
            leading: const AppIconBadge(icon: Icons.cloud),
            title: const Text('Test Cloud AI (Bedrock)'),
            subtitle: const Text('Parses "1 cup of rice" via cloud tier'),
            onTap: () async {
              final result = await nutritionPresenter!.debugTestCloudAi();
              if (!context.mounted) return;
              showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Cloud AI result'),
                  content: SelectableText(result),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class _NudgyCustomStyleField extends StatefulWidget {
  const _NudgyCustomStyleField({
    required this.savedValue,
    required this.onSave,
  });

  final String savedValue;
  final Future<void> Function(String?) onSave;

  @override
  State<_NudgyCustomStyleField> createState() => _NudgyCustomStyleFieldState();
}

class _NudgyCustomStyleFieldState extends State<_NudgyCustomStyleField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.savedValue);
  }

  @override
  void didUpdateWidget(covariant _NudgyCustomStyleField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.savedValue != widget.savedValue &&
        _controller.text.trim() != widget.savedValue) {
      _controller.text = widget.savedValue;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final current = NudgyPersona.sanitizeCustomStyle(_controller.text);
    final isDirty = current != widget.savedValue;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Custom style (optional)',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _controller,
          maxLength: NudgyPersona.maxCustomStyleLength,
          maxLines: 2,
          minLines: 1,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (isDirty) widget.onSave(_controller.text);
          },
          decoration: InputDecoration(
            hintText: 'e.g. Talk in Taglish, keep replies under 3 bullets',
            hintStyle: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (widget.savedValue.isNotEmpty || _controller.text.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(64, 44),
                ),
                onPressed: () {
                  _controller.clear();
                  setState(() {});
                  widget.onSave('');
                },
                child: const Text('Clear'),
              ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                minimumSize: const Size(76, 44),
              ),
              onPressed: isDirty ? () => widget.onSave(_controller.text) : null,
              child: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}
