import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/scenes_provider.dart';

class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  static void open(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen()),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obs = ref.watch(obsProvider);
    final stats = obs.stats;
    final scenes = ref.watch(scenesProvider);
    final settings = ref.watch(settingsProvider);
    String measure(double? value, String unit, int digits) =>
        value == null ? '—' : '${value.toStringAsFixed(digits)}$unit';
    String size(int? w, int? h) => w == null || h == null ? '—' : '$w × $h';
    String frames(int? skipped, int? total) => skipped == null || total == null
        ? '—'
        : Formatters.formatDroppedFrames(skipped, total);

    Widget section(String name, Map<String, String?> values) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleMedium),
              for (final entry in values.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          entry.key,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            entry.value ?? '—',
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Diagnostics')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                obs.profileName(settings),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(obs.connectionLabel),
              if (obs.connected) ...[
                Text(obs.addressLabel),
                section('Session', {
                  'Scene controls':
                      stats.studioKnown && scenes.activeProgramScene.isNotEmpty
                      ? 'Ready'
                      : 'Waiting',
                  if (obs.currentSoftware != StreamingSoftware.vmix)
                    'Program frame': scenes.previewHealth,
                  'Broadcast controls': stats.streamKnown && stats.recordKnown
                      ? 'Ready'
                      : 'Waiting',
                }),
                section('Stream network', {
                  'OBS upload traffic': stats.hasUploadSample
                      ? measure(
                          stats.uploadBytesPerSecond / 1000000,
                          ' MB/s',
                          3,
                        )
                      : null,
                  'Total uploaded': measure(
                    stats.uploadedBytes == null
                        ? null
                        : stats.uploadedBytes! / 1000000,
                    ' MB',
                    2,
                  ),
                  'Dropped frames': frames(
                    stats.droppedFrames,
                    stats.totalStreamFrames,
                  ),
                }),
                const SizedBox(height: 8),
                const Text(
                  'Upload shows outgoing OBS stream traffic. Available network capacity is unknown. A dash means no reading.',
                ),
                section('Performance', {
                  'CPU usage': measure(stats.cpuUsage, '%', 1),
                  'Memory': measure(stats.memoryUsage, ' MB', 1),
                  'Render time': measure(stats.averageFrameTimeMs, ' ms', 2),
                  'Rendering lag': frames(
                    stats.renderSkippedFrames,
                    stats.renderTotalFrames,
                  ),
                  'Encoding lag': frames(
                    stats.outputSkippedFrames,
                    stats.outputTotalFrames,
                  ),
                }),
                section('Video', {
                  'Canvas': size(stats.baseWidth, stats.baseHeight),
                  'Output': size(stats.outputWidth, stats.outputHeight),
                  'Configured': measure(stats.configuredFps, ' FPS', 2),
                  'Active': measure(stats.activeFps, ' FPS', 2),
                }),
                section(obs.currentSoftware.displayName, {
                  'Version': stats.obsVersion,
                  'WebSocket': stats.obsWebSocketVersion,
                  'Platform': stats.enginePlatform,
                  'Protocol': obs.currentSoftware.protocolLabel,
                  'Controller': Theme.of(context).platform.name,
                }),
              ] else ...[
                if (obs.errorMessage != null) Text(obs.errorMessage!),
                const SizedBox(height: 16),
                if (obs.connecting)
                  const LinearProgressIndicator()
                else if (obs.currentHost.isNotEmpty ||
                    settings.activeProfile != null)
                  FilledButton(
                    onPressed: obs.currentHost.isNotEmpty
                        ? ref.read(obsProvider.notifier).retry
                        : ref.read(obsProvider.notifier).connectCurrentProfile,
                    child: const Text('Retry'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
