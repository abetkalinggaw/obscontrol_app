import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/audio_provider.dart';
import 'vu_meter_bar.dart';

class SceneAudioMonitorBar extends ConsumerWidget {
  const SceneAudioMonitorBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(audioProvider).sources;
    final selected = ref.watch(monitoredAudioChannelProvider);
    if (sources.isEmpty) return const SizedBox.shrink();
    final source =
        sources.where((s) => s.name == selected).firstOrNull ?? sources.first;
    return Row(
      children: [
        Expanded(
          child: PopupMenuButton<String>(
            tooltip: 'Monitor audio source',
            onSelected: ref
                .read(monitoredAudioChannelProvider.notifier)
                .selectChannel,
            itemBuilder: (_) => [
              for (final item in sources)
                PopupMenuItem(value: item.name, child: Text(item.name)),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Icon(source.muted ? Icons.volume_off : Icons.graphic_eq),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: Column(
            children: [
              for (final level in [source.leftLevel, source.rightLevel])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: VuMeterBar(
                    level: source.muted ? 0 : level,
                    peakHold: source.muted ? 0 : source.peakHold,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
