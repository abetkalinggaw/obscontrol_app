import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../providers/obs_provider.dart';
import '../widgets/console_sheet.dart';
import '../widgets/safe_action_dialog.dart';

class BroadcastSheet extends ConsumerStatefulWidget {
  const BroadcastSheet({super.key});

  @override
  ConsumerState<BroadcastSheet> createState() => _BroadcastSheetState();
}

class _BroadcastSheetState extends ConsumerState<BroadcastSheet> {
  bool _pending = false;
  String? _error;

  Future<void> _toggle(bool stream, bool active) async {
    final notifier = ref.read(obsProvider.notifier);
    final session = notifier.session;
    if (active) {
      final confirmed = await SafeActionDialog.show(
        context,
        title: stream ? 'End live stream?' : 'Stop recording?',
        message: stream
            ? 'This ends the broadcast for your audience.'
            : 'Stop and save this recording?',
        confirmLabel: stream ? 'End stream' : 'Stop recording',
      );
      if (confirmed != true || !mounted) return;
    }
    final obs = ref.read(obsProvider);
    final stats = obs.stats;
    final unchanged = stream
        ? stats.streamKnown && stats.isStreaming == active
        : stats.recordKnown && stats.isRecording == active;
    if (!obs.connected || session != notifier.session || !unchanged) {
      setState(
        () => _error = 'Broadcast status changed. Check before trying again.',
      );
      return;
    }
    setState(() {
      _pending = true;
      _error = null;
    });
    try {
      if (stream) {
        await notifier.toggleStream();
      } else {
        await notifier.toggleRecord();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Command unconfirmed. Check OBS before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final obs = ref.watch(obsProvider);
    final stats = obs.stats;
    Widget control(bool stream, bool known, bool active) {
      final name = stream ? 'stream' : 'recording';
      return OutlinedButton.icon(
        onPressed: !known || _pending ? null : () => _toggle(stream, active),
        icon: Icon(
          active
              ? Icons.stop_rounded
              : stream
              ? Icons.sensors
              : Icons.fiber_manual_record,
          color: known && active ? AppColors.liveRed : null,
        ),
        label: Text(
          !known
              ? '${stream ? 'Stream' : 'Recording'} unavailable'
              : active
              ? stream
                    ? 'End stream'
                    : 'Stop recording'
              : 'Start $name',
        ),
      );
    }

    return ConsoleSheet(
      title: 'Broadcast controls',
      closeButton: TextButton(
        onPressed: _pending ? null : () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      children: [
        if (obs.connected) ...[
          control(true, stats.streamKnown, stats.isStreaming),
          const SizedBox(height: 8),
          control(false, stats.recordKnown, stats.isRecording),
          if (_pending) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: const TextStyle(color: AppColors.previewAmber),
            ),
        ] else
          Text(obs.connectionLabel),
      ],
    );
  }
}
