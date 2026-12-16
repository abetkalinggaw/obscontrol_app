import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/haptics.dart';
import '../../providers/audio_provider.dart';
import '../widgets/console_sheet.dart';
import '../widgets/profile_pin.dart';

class AudioChannelVisibilitySheet extends ConsumerWidget {
  const AudioChannelVisibilitySheet({super.key});

  static Future<void> show(BuildContext context) {
    Haptics.selection();
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const AudioChannelVisibilitySheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(audioProvider).sources;
    final hidden = ref.watch(hiddenAudioChannelsProvider);
    final channels = ref.read(hiddenAudioChannelsProvider.notifier);
    final count = sources.where((s) => !hidden.contains(s.name)).length;
    return ConsoleSheet(
      title: 'Channels',
      closeButton: TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
      children: [
        Text('$count of ${sources.length} visible'),
        Wrap(
          children: [
            TextButton(
              onPressed: channels.showAll,
              child: const Text('Show all'),
            ),
            TextButton(
              onPressed: () =>
                  channels.hideAll(sources.map((s) => s.name).toList()),
              child: const Text('Hide all'),
            ),
          ],
        ),
        for (final source in sources)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(source.name),
            value: !hidden.contains(source.name),
            secondary: ProfilePin(name: source.name, audio: true),
            onChanged: (_) => channels.toggleChannel(source.name),
          ),
      ],
    );
  }
}
