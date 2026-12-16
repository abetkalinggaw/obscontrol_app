import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/audio_provider.dart';
import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';
import '../dialogs/audio_channel_visibility_dialog.dart';
import '../dialogs/quick_connect_sheet.dart';
import '../widgets/audio_channel_strip.dart';
import '../widgets/audio_horizontal_channel_strip.dart';
import '../widgets/obs_disconnected_prompt.dart';

class AudioMixerScreen extends ConsumerWidget {
  const AudioMixerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obs = ref.watch(obsProvider);
    final sources = ref.watch(audioProvider).sources;
    final hidden = ref.watch(hiddenAudioChannelsProvider);
    final vertical =
        ref.watch(audioViewModeProvider) == AudioMixerViewMode.vertical;
    final pins =
        obs.matchingProfile(ref.watch(settingsProvider))?.pinnedChannels ??
        const <String>[];
    final shown = sources.where((s) => !hidden.contains(s.name));
    final visible = [
      ...shown.where((s) => pins.contains(s.name)),
      ...shown.where((s) => !pins.contains(s.name)),
    ];
    final anyUnmuted = visible.any((s) => !s.muted);
    final audio = ref.read(audioProvider.notifier);

    if (!obs.connected) {
      return ObsDisconnectedPrompt(
        topInset: 0,
        bottomInset: 0,
        icon: Icons.graphic_eq,
        title: obs.connecting ? 'Checking connection' : 'Mixer offline',
        subtitle:
            obs.errorMessage ??
            'Connect to your studio to monitor and adjust audio.',
        buttonLabel: obs.connecting ? 'Cancel' : 'Connect',
        onConnect: obs.connecting
            ? ref.read(obsProvider.notifier).disconnect
            : () => QuickConnectSheet.show(context),
      );
    }

    void failure() {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mute unconfirmed. Check the mixer in OBS.'),
        ),
      );
    }

    Future<void> mute(String name) async {
      if (!ref.read(obsProvider).connected) return;
      try {
        await audio.toggleMute(name);
      } catch (_) {
        failure();
      }
    }

    Widget strip(int index) {
      final source = visible[index];
      void volume(double value) => audio.setVolume(source.name, value);
      void toggle() => mute(source.name);
      return vertical
          ? AudioChannelStrip(
              key: ValueKey(source.name),
              source: source,
              onVolumeChanged: volume,
              onToggleMute: toggle,
            )
          : AudioHorizontalChannelStrip(
              key: ValueKey(source.name),
              source: source,
              onVolumeChanged: volume,
              onToggleMute: toggle,
            );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Audio mixer',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Mixer options',
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'channels',
                    child: Text('Channel visibility'),
                  ),
                  PopupMenuItem(
                    value: 'layout',
                    child: Text(
                      vertical ? 'Show rows' : 'Show vertical faders',
                    ),
                  ),
                  PopupMenuItem(
                    value: 'mute',
                    enabled: visible.isNotEmpty,
                    child: Text(
                      anyUnmuted
                          ? 'Mute visible channels'
                          : 'Unmute visible channels',
                    ),
                  ),
                ],
                onSelected: (action) {
                  if (!ref.read(obsProvider).connected) return;
                  switch (action) {
                    case 'channels':
                      AudioChannelVisibilitySheet.show(context);
                    case 'layout':
                      ref.read(audioViewModeProvider.notifier).toggle();
                    case 'mute':
                      for (final source in ref.read(audioProvider).sources) {
                        if (!hidden.contains(source.name) &&
                            source.muted != anyUnmuted) {
                          mute(source.name);
                        }
                      }
                  }
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          sources.isEmpty
                              ? 'No audio inputs detected'
                              : 'All channels hidden',
                        ),
                        if (sources.isNotEmpty)
                          TextButton(
                            onPressed: ref
                                .read(hiddenAudioChannelsProvider.notifier)
                                .showAll,
                            child: const Text('Show all'),
                          ),
                      ],
                    ),
                  ),
                )
              : vertical
              ? LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    child: SizedBox(
                      height: math.max(360, constraints.maxHeight),
                      child: ListView.separated(
                        key: const PageStorageKey('audio-columns'),
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, index) => strip(index),
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  key: const PageStorageKey('audio-rows'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) => strip(index),
                ),
        ),
      ],
    );
  }
}
