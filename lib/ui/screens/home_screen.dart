import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/scenes_provider.dart';
import '../../providers/settings_provider.dart';
import '../dialogs/quick_connect_sheet.dart';
import 'diagnostics_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({
    super.key,
    required this.openLive,
    required this.openAudio,
  });
  final VoidCallback openLive;
  final VoidCallback openAudio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obs = ref.watch(obsProvider);
    final settings = ref.watch(settingsProvider);
    final profile = settings.activeProfile;
    final program = ref.watch(
      scenesProvider.select((s) => s.activeProgramScene),
    );
    final stats = obs.stats;
    final current = program.isEmpty ? stats.currentProgramScene : program;
    final failed = obs.status == ObsConnectionStatus.error;
    final firstRun =
        profile == null && obs.status == ObsConnectionStatus.disconnected;
    final theme = Theme.of(context).textTheme;
    final notifier = ref.read(obsProvider.notifier);
    void choose() => QuickConnectSheet.show(context);
    final label = obs.connected
        ? 'Open Live'
        : obs.connecting
        ? 'Cancel'
        : failed
        ? 'Retry'
        : profile == null
        ? 'Connect to OBS'
        : 'Connect to ${profile.displayName}';

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Home',
                style: theme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text('At a glance', style: theme.titleSmall),
                            if (obs.connected)
                              TextButton(
                                onPressed: notifier.disconnect,
                                child: const Text('Disconnect'),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(height: obs.connected ? 8 : 16),
                      Row(
                        children: [
                          Icon(
                            obs.connected ? Icons.link : Icons.link_off,
                            color: obs.connected
                                ? AppColors.connectedGreen
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  obs.profileName(settings),
                                  style: theme.titleLarge,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (!firstRun)
                                  Text(
                                    obs.connected && obs.currentHost.isNotEmpty
                                        ? 'Connected · ${obs.addressLabel}'
                                        : obs.connectionLabel,
                                    style: theme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (obs.connecting) ...[
                        const SizedBox(height: 16),
                        const LinearProgressIndicator(),
                      ] else if (obs.connected) ...[
                        const Divider(height: 32),
                        _Output(
                          name: 'Stream',
                          known: stats.streamKnown,
                          active: stats.isStreaming,
                          seconds: stats.streamTimecodeSeconds,
                        ),
                        const SizedBox(height: 12),
                        _Output(
                          name: 'Recording',
                          known: stats.recordKnown,
                          active: stats.isRecording,
                          paused: stats.isRecordingPaused,
                          seconds: stats.recordTimecodeSeconds,
                        ),
                        const Divider(height: 32),
                        Text('Program', style: theme.titleSmall),
                        const SizedBox(height: 4),
                        Text(
                          current.isEmpty ? 'Unavailable' : current,
                          style: theme.titleMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        Text(
                          failed
                              ? obs.errorMessage ??
                                    'Check your connection and try again.'
                              : firstRun
                              ? 'Connect to your studio over the local network or a Cloudflare tunnel.'
                              : 'Last saved connection',
                          style: theme.bodyMedium?.copyWith(
                            color: failed
                                ? AppColors.previewAmber
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: obs.connected
                    ? openLive
                    : obs.connecting
                    ? notifier.disconnect
                    : failed
                    ? notifier.retry
                    : profile == null
                    ? choose
                    : notifier.connectCurrentProfile,
                icon: Icon(
                  obs.connected
                      ? Icons.arrow_forward
                      : obs.connecting
                      ? Icons.close
                      : failed
                      ? Icons.refresh
                      : Icons.link,
                ),
                label: Text(label, textAlign: TextAlign.center),
              ),
              if (obs.connected) ...[
                const SizedBox(height: 16),
                if (stats.streamKnown &&
                    stats.isStreaming &&
                    stats.networkDropping)
                  ListTile(
                    leading: const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.previewAmber,
                    ),
                    title: const Text('Stream dropping frames'),
                    subtitle: const Text('Check network diagnostics'),
                    onTap: () => DiagnosticsScreen.open(context),
                  ),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.graphic_eq),
                        title: const Text('Open audio mixer'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: openAudio,
                      ),
                      const Divider(indent: 56),
                      ListTile(
                        leading: const Icon(Icons.monitor_heart_outlined),
                        title: const Text('View diagnostics'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => DiagnosticsScreen.open(context),
                      ),
                    ],
                  ),
                ),
              ] else if (!firstRun && !obs.connecting)
                TextButton(
                  onPressed: choose,
                  child: const Text('Choose connection'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Output extends StatelessWidget {
  const _Output({
    required this.name,
    required this.known,
    required this.active,
    required this.seconds,
    this.paused = false,
  });
  final String name;
  final bool known, active, paused;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    final color = !known || !active
        ? AppColors.textSecondary
        : paused
        ? AppColors.previewAmber
        : AppColors.liveRed;
    return Row(
      children: [
        Icon(
          known && active && paused ? Icons.pause : Icons.circle,
          size: 12,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            !known
                ? '$name unavailable'
                : !active
                ? '$name idle'
                : paused
                ? '$name paused'
                : name == 'Stream'
                ? 'Stream live'
                : name,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
        if (known && active)
          Text(
            Formatters.formatDuration(seconds),
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }
}
