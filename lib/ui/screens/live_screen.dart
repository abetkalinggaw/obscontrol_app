import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/services/broadcast_service.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/scenes_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/transition_mix_provider.dart';
import '../dialogs/broadcast_sheet.dart';
import '../dialogs/quick_connect_sheet.dart';
import '../widgets/obs_disconnected_prompt.dart';
import '../widgets/program_monitor.dart';
import '../widgets/safe_action_dialog.dart';
import '../widgets/scene_audio_monitor_bar.dart';
import '../widgets/scene_grid.dart';
import '../widgets/scene_preview_box.dart';
import '../widgets/studio_transition_control.dart';
import 'diagnostics_screen.dart';

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({
    super.key,
    this.monitor = false,
    this.onToggleFullscreen,
    this.visible = true,
  });
  final VoidCallback? onToggleFullscreen;
  final bool monitor, visible;

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen> {
  bool _pending = false;
  bool _gridOptions = false;

  Future<void> _send(Future<void> Function() action) async {
    if (_pending || !ref.read(obsProvider).connected) return;
    setState(() => _pending = true);
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      ref.read(transitionMixProvider.notifier).reset();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is BlackSceneOccupied
                ? 'Black contains sources. Use an empty Black scene in OBS.'
                : 'Command unconfirmed. Check OBS before trying again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _fadeToBlack() async {
    final notifier = ref.read(obsProvider.notifier);
    final session = notifier.session;
    final create =
        ref.read(obsProvider).currentSoftware != StreamingSoftware.vmix &&
        ref.read(scenesProvider).scene('Black') == null;
    if (create) {
      final approved = await SafeActionDialog.show(
        context,
        title: 'Create Black scene?',
        message: 'Create an empty scene named Black in OBS and fade Program to it? The app will reuse this scene.',
        confirmLabel: 'Create and fade',
        confirmColor: AppColors.primary,
      );
      if (!mounted || approved != true || session != notifier.session) return;
    }
    await _send(
      () => ref
          .read(broadcastServiceProvider)
          .fadeToBlack(
            create: create,
            durationMs: ref.read(transitionDurationProvider),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(obsProvider.select((s) => s.connected), (_, connected) {
      if (!connected) {
        ref.read(transitionMixProvider.notifier).reset();
        setState(() => _gridOptions = false);
      }
    });
    // Keep a held manual transition mounted when switching to the mixer.
    if (!widget.visible &&
        !ref.watch(transitionMixProvider.select((mix) => mix.active))) {
      return const SizedBox.shrink();
    }
    final obs = ref.watch(obsProvider);
    final monitor = widget.monitor;
    final stats = obs.stats;
    final studio = stats.studioModeEnabled;
    final state = ref.watch(scenesProvider);
    final scenes = ref.read(scenesProvider.notifier);
    final count = ref.watch(gridCountProvider);
    final profile = obs.matchingProfile(ref.watch(settingsProvider));
    final pins = profile?.pinnedScenes ?? const <String>[];
    final options = _gridOptions && !monitor;
    final mixing = ref.watch(transitionMixProvider.select((mix) => mix.active));
    final reorderable = !monitor && !state.isLocked && state.scenes.length > 1;
    final hints = [
      if (reorderable) 'Hold and drag to reorder',
      if (state.scenes.length > count) 'Swipe for more',
      if (options && profile != null) 'Pinned scenes stay first',
    ];
    final program = state.activeProgramScene;
    final preview = state.activePreviewScene;
    final ready =
        obs.connected && stats.studioKnown && program.isNotEmpty && !_pending;
    final vmix = obs.currentSoftware == StreamingSoftware.vmix;
    final canBlack = ready && !mixing && (vmix || program != 'Black');
    final blackButton = OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: canBlack ? _fadeToBlack : null,
      child: Text(
        vmix ? 'Toggle black' : 'Fade to black',
        textAlign: TextAlign.center,
      ),
    );
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final wall = monitor && wide;
    final style = Theme.of(context).textTheme;
    final programThumb = state.scene(program)?.currentFrame;
    final previewThumb = state.scene(preview)?.currentFrame;
    final missing = !stats.studioKnown || program.isEmpty;
    final stale =
        state.scene(program)?.stale == true ||
        (studio && state.scene(preview)?.stale == true);
    final noFrame = programThumb == null || (studio && previewThumb == null);

    final compact =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(345);
    void broadcast() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const BroadcastSheet(),
    );
    final status = Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(obs.connectionLabel, style: style.labelLarge),
        if (obs.connected) ...[
          if (!stats.streamKnown)
            const Text('Stream —')
          else if (stats.isStreaming)
            const Text(
              'LIVE',
              style: TextStyle(
                color: AppColors.liveRed,
                fontWeight: FontWeight.bold,
              ),
            ),
          if (!stats.recordKnown)
            const Text('Rec —')
          else if (stats.isRecording)
            Text(
              stats.isRecordingPaused ? 'Paused' : 'REC',
              style: const TextStyle(
                color: AppColors.liveRed,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ],
    );

    final programMonitor = ProgramMonitor(
      programScene: program,
      programThumbnail: programThumb,
      previewScene: preview,
      previewThumbnail: previewThumb,
    );
    final monitors = studio
        ? Row(
            children: [
              Expanded(
                child: ScenePreviewBox(
                  sceneName: preview.isEmpty ? 'Unavailable' : preview,
                  isPreview: true,
                  thumbnailBase64: previewThumb,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: programMonitor),
            ],
          )
        : programMonitor;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: monitor
                    ? status
                    : Tooltip(
                        message: 'Diagnostics',
                        child: InkWell(
                          onTap: () => DiagnosticsScreen.open(context),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: status,
                            ),
                          ),
                        ),
                      ),
              ),
              if (wall && obs.connected)
                const Expanded(child: SceneAudioMonitorBar()),
              if (monitor)
                TextButton.icon(
                  onPressed: widget.onToggleFullscreen,
                  icon: const Icon(Icons.fullscreen_exit),
                  label: const Text('Exit'),
                )
              else if (obs.connected) ...[
                IconButton(
                  tooltip: 'Monitor mode',
                  icon: const Icon(Icons.fullscreen),
                  onPressed: _gridOptions ? null : widget.onToggleFullscreen,
                ),
                if (compact)
                  IconButton(
                    tooltip: 'Broadcast',
                    icon: const Icon(Icons.sensors),
                    onPressed: broadcast,
                  )
                else
                  TextButton.icon(
                    icon: const Icon(Icons.sensors),
                    label: const Text('Broadcast'),
                    onPressed: broadcast,
                  ),
              ],
            ],
          ),
        ),
        if (obs.connecting) const LinearProgressIndicator(),
        if (!obs.connected)
          Expanded(
            child: monitor
                ? const Center(child: Text('Monitor offline'))
                : ObsDisconnectedPrompt(
                    topInset: 0,
                    bottomInset: 0,
                    icon: Icons.link_off,
                    title: obs.connecting
                        ? 'Checking connection'
                        : 'Live controls unavailable',
                    subtitle:
                        obs.errorMessage ??
                        'Connect to your studio to view and switch scenes.',
                    buttonLabel: obs.connecting ? 'Cancel' : 'Connect',
                    onConnect: obs.connecting
                        ? ref.read(obsProvider.notifier).disconnect
                        : () => QuickConnectSheet.show(context),
                  ),
          )
        else
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final rows = state.scenes.length > 4 && count == 8 ? 2 : 1;
                // Share the landscape monitor between the main feeds and one page of tiles.
                final available = bounds.maxHeight - 24 - 56 - (rows - 1) * 8;
                final rowHeight = (available / (rows + 2)).clamp(48.0, 180.0);
                return SingleChildScrollView(
                  key: const PageStorageKey('live'),
                  padding: EdgeInsets.fromLTRB(16, 8, 16, wall ? 8 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wide)
                        Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: wall
                                  ? (rowHeight * 2 * 16 / 9) * (studio ? 2 : 1)
                                  : MediaQuery.sizeOf(context).height *
                                        (studio ? 1.65 : .85),
                            ),
                            child: monitors,
                          ),
                        )
                      else
                        monitors,
                      const SizedBox(height: 8),
                      if (studio)
                        StudioTransitionControl(
                          enabled: ready && preview.isNotEmpty,
                          blackButton: compact ? null : blackButton,
                          onCut: () =>
                              _send(() => scenes.triggerTransition('Cut')),
                          onFade: () =>
                              _send(() => scenes.triggerTransition('Fade')),
                        ),
                      if (!studio || compact) ...[
                        if (studio) const SizedBox(height: 8),
                        blackButton,
                      ],
                      if (monitor && !wide) const SceneAudioMonitorBar(),
                      if ((!wall || stale) &&
                          obs.currentSoftware != StreamingSoftware.vmix &&
                          (missing || noFrame))
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                missing
                                    ? 'Waiting for studio status'
                                    : stale
                                    ? 'Preview frames are stale'
                                    : 'Waiting for preview frames',
                                style: TextStyle(
                                  color: stale
                                      ? AppColors.previewAmber
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ),
                            if (!monitor)
                              TextButton(
                                onPressed: _pending
                                    ? null
                                    : () => _send(
                                        ref
                                            .read(obsWebSocketServiceProvider)
                                            .refreshScenes,
                                      ),
                                child: const Text('Retry'),
                              ),
                          ],
                        ),
                      if (wall)
                        const SizedBox(height: 8)
                      else
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              studio ? 'Stage in Preview' : 'Switch Program',
                              style: style.titleMedium,
                            ),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (!monitor && !vmix)
                                  Tooltip(
                                    message: 'Studio Mode',
                                    child: TextButton.icon(
                                      icon: Icon(
                                        studio
                                            ? Icons.toggle_on
                                            : Icons.toggle_off_outlined,
                                      ),
                                      label: Text(
                                        !stats.studioKnown
                                            ? 'Studio —'
                                            : studio
                                            ? 'Studio on'
                                            : 'Studio off',
                                      ),
                                      onPressed:
                                          !stats.studioKnown ||
                                              _pending ||
                                              mixing
                                          ? null
                                          : () => _send(
                                              ref
                                                  .read(obsProvider.notifier)
                                                  .toggleStudioMode,
                                            ),
                                    ),
                                  ),
                                if (!monitor)
                                  IconButton(
                                    tooltip: options
                                        ? 'Close grid options'
                                        : 'Grid options',
                                    icon: Icon(
                                      options
                                          ? Icons.close
                                          : state.isLocked
                                          ? Icons.lock_outline
                                          : Icons.grid_view_rounded,
                                    ),
                                    onPressed: mixing || _pending
                                        ? null
                                        : () => setState(
                                            () => _gridOptions = !options,
                                          ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      if (options) ...[
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 4, label: Text('4 per page')),
                            ButtonSegment(value: 8, label: Text('8 per page')),
                          ],
                          selected: {count},
                          onSelectionChanged: (value) => ref
                              .read(gridCountProvider.notifier)
                              .setCount(value.single),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Lock scene order'),
                          value: state.isLocked,
                          onChanged: (_) => scenes.toggleMultiviewLock(),
                        ),
                      ],
                      if (!wall && hints.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            hints.join(' · '),
                            style: style.bodySmall,
                          ),
                        ),
                      SceneGrid(
                        scenes: pins.isEmpty
                            ? state.scenes
                            : [
                                ...state.scenes.where(
                                  (s) => pins.contains(s.name),
                                ),
                                ...state.scenes.where(
                                  (s) => !pins.contains(s.name),
                                ),
                              ],
                        activeProgramScene: program,
                        activePreviewScene: preview,
                        studioModeEnabled: studio,
                        gridCount: count,
                        tileHeight: wall ? rowHeight : null,
                        pins: pins,
                        showPins: options && profile != null,
                        onReorder: reorderable && !_pending && !mixing
                            ? (from, to) {
                                final current = ref.read(scenesProvider).scenes;
                                scenes.reorderScenes(
                                  current.indexWhere((s) => s.name == from),
                                  current.indexWhere((s) => s.name == to),
                                );
                              }
                            : null,
                        onSelectScene: !ready || mixing || options
                            ? null
                            : (name) => _send(
                                () => studio
                                    ? scenes.selectPreviewScene(name)
                                    : scenes.selectProgramScene(name),
                              ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
