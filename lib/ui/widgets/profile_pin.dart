import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';

class ProfilePin extends ConsumerWidget {
  const ProfilePin({super.key, required this.name, this.audio = false});
  final String name;
  final bool audio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obs = ref.watch(obsProvider);
    final profile = obs.matchingProfile(ref.watch(settingsProvider));
    if (profile == null || !obs.connected) return const SizedBox.shrink();
    final pins = audio ? profile.pinnedChannels : profile.pinnedScenes;
    final pinned = pins.contains(name);
    return IconButton(
      tooltip: '${pinned ? 'Unpin' : 'Pin'} $name',
      icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
      onPressed: () async {
        final updated = pinned
            ? pins.where((s) => s != name).toList()
            : [...pins, name];
        try {
          await ref
              .read(settingsProvider.notifier)
              .saveProfile(
                audio
                    ? profile.copyWith(pinnedChannels: updated)
                    : profile.copyWith(pinnedScenes: updated),
              );
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not save pins.')),
            );
          }
        }
      },
    );
  }
}
