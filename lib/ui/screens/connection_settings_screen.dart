import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/utils/formatters.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';
import '../dialogs/quick_connect_sheet.dart';
import '../dialogs/connection_guide_dialog.dart';
import '../widgets/safe_action_dialog.dart';
import 'diagnostics_screen.dart';

final _packageInfoProvider = FutureProvider(
  (ref) => PackageInfo.fromPlatform(),
);

class ConnectionSettingsScreen extends ConsumerWidget {
  const ConnectionSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final prefs = ref.read(settingsProvider.notifier);
    final obs = ref.watch(obsProvider);
    final device = ref.read(obsProvider.notifier);
    final style = Theme.of(context).textTheme;
    final busy = obs.connected || obs.connecting;
    final info = ref.watch(_packageInfoProvider).asData?.value;
    final appName = info?.appName ?? 'MULMEDMUMED';

    Widget profileRow(ObsConnectionProfile profile, {bool recent = false}) {
      final selected = !recent && profile.id == settings.activeProfile?.id;
      final subtitle = [
        profile.software.shortName,
        profile.addressLabel,
        if (recent) Formatters.formatRelativeTime(profile.lastUsed),
        if (selected) 'Default',
      ].join(' · ');
      return ListTile(
        title: Text(profile.displayName),
        subtitle: Text(subtitle),
        onTap: busy ? null : () => device.connectProfile(profile),
        trailing: PopupMenuButton<String>(
          tooltip: 'Manage ${profile.displayName}',
          itemBuilder: (_) => [
            if (!busy)
              const PopupMenuItem(value: 'connect', child: Text('Connect')),
            PopupMenuItem(
              value: 'edit',
              child: Text(recent ? 'Save as profile' : 'Edit profile'),
            ),
            if (!recent && !selected)
              const PopupMenuItem(
                value: 'default',
                child: Text('Use as default'),
              ),
            PopupMenuItem(
              value: 'remove',
              child: Text(recent ? 'Remove from history' : 'Delete profile'),
            ),
          ],
          onSelected: (action) async {
            switch (action) {
              case 'connect':
                if (!ref.read(obsProvider).connected &&
                    !ref.read(obsProvider).connecting) {
                  device.connectProfile(profile);
                }
              case 'default':
                await prefs.setActiveProfile(profile.id);
              case 'edit':
                QuickConnectSheet.show(
                  context,
                  saveProfile: true,
                  profile: recent
                      ? profile.copyWith(
                          id: DateTime.now().microsecondsSinceEpoch.toString(),
                        )
                      : profile,
                );
              case 'remove':
                if (recent) {
                  await prefs.removeRecentDevice(profile.id);
                } else if (await SafeActionDialog.show(
                      context,
                      title: 'Delete profile?',
                      message:
                          'Remove ${profile.displayName} from saved profiles?',
                      confirmLabel: 'Delete',
                    ) ==
                    true) {
                  await prefs.deleteProfile(profile.id);
                }
            }
          },
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Settings',
          style: style.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: Text(obs.profileName(settings)),
                subtitle: Text(
                  obs.errorMessage ??
                      (busy
                          ? '${obs.connectionLabel} · ${obs.addressLabel}'
                          : obs.connectionLabel),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: busy
                    ? OutlinedButton(
                        onPressed: device.disconnect,
                        child: Text(obs.connecting ? 'Cancel' : 'Disconnect'),
                      )
                    : FilledButton(
                        onPressed: () => QuickConnectSheet.show(context),
                        child: const Text('Connect'),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('Saved profiles', style: style.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (final profile in settings.profiles) profileRow(profile),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Add profile'),
                onTap: () => QuickConnectSheet.show(context, saveProfile: true),
              ),
            ],
          ),
        ),
        if (settings.recentDevices.isNotEmpty)
          ExpansionTile(
            title: const Text('Recent devices'),
            children: [
              for (final device in settings.recentDevices)
                profileRow(device, recent: true),
              TextButton(
                onPressed: () async {
                  if (await SafeActionDialog.show(
                        context,
                        title: 'Clear recent devices?',
                        message:
                            'Your saved profiles will stay on this device.',
                        confirmLabel: 'Clear history',
                      ) ==
                      true) {
                    await prefs.clearRecentDevices();
                  }
                },
                child: const Text('Clear history'),
              ),
            ],
          ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.monitor_heart_outlined),
                title: const Text('Diagnostics'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => DiagnosticsScreen.open(context),
              ),
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('Connection guide'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => ConnectionGuideDialog.show(
                  context,
                  initialSoftware:
                      settings.activeProfile?.software ??
                      StreamingSoftware.obsStudio,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('Preferences', style: style.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Reconnect automatically'),
                value: settings.autoReconnect,
                onChanged: prefs.setAutoReconnect,
              ),
              SwitchListTile(
                title: const Text('Keep screen on'),
                value: settings.keepScreenOn,
                onChanged: prefs.setKeepScreenOn,
              ),
              SwitchListTile(
                title: const Text('Haptic feedback'),
                value: settings.hapticsEnabled,
                onChanged: prefs.setHapticsEnabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('About $appName', style: style.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Switch scenes, mix audio, and monitor your broadcast from your phone.',
                    ),
                    if (info != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Version ${info.version} · Build ${info.buildNumber}',
                        style: style.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                title: const Text('Open-source licenses'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: appName,
                  applicationVersion: info?.version,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
