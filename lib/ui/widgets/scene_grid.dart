import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/haptics.dart';
import '../../models/obs_scene.dart';
import 'profile_pin.dart';
import 'scene_preview_box.dart';

class SceneGrid extends StatefulWidget {
  final List<ObsScene> scenes;
  final String activeProgramScene;
  final String activePreviewScene;
  final bool studioModeEnabled;
  final ValueChanged<String>? onSelectScene;
  final void Function(String from, String to)? onReorder;
  final List<String> pins;
  final bool showPins;
  final int gridCount;
  final double? tileHeight;

  const SceneGrid({
    super.key,
    required this.scenes,
    required this.activeProgramScene,
    required this.activePreviewScene,
    required this.studioModeEnabled,
    this.onSelectScene,
    this.onReorder,
    this.pins = const [],
    this.showPins = false,
    this.gridCount = 8,
    this.tileHeight,
  });

  @override
  State<SceneGrid> createState() => _SceneGridState();
}

class _SceneGridState extends State<SceneGrid> {
  final _controller = PageController();
  Timer? _pageTurn;
  bool _dragging = false;

  @override
  void dispose() {
    _pageTurn?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _endDrag() {
    _pageTurn?.cancel();
    if (mounted) setState(() => _dragging = false);
  }

  Widget _pageEdge(int step, int pages) {
    return PositionedDirectional(
      top: 0,
      bottom: 0,
      start: step < 0 ? 0 : null,
      end: step > 0 ? 0 : null,
      width: 28,
      child: DragTarget<String>(
        hitTestBehavior: HitTestBehavior.opaque,
        onWillAcceptWithDetails: (_) {
          _pageTurn?.cancel();
          _pageTurn = Timer(const Duration(milliseconds: 550), () {
            if (!_controller.hasClients || widget.onReorder == null) return;
            final next = _controller.page!.round() + step;
            if (next < 0 || next >= pages) return;
            _controller.animateToPage(
              next,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            );
          });
          // The edge turns the page. Only dropping on a tile changes the order.
          return false;
        },
        onLeave: (_) => _pageTurn?.cancel(),
        builder: (_, _, hovering) => ColoredBox(
          color: hovering.isEmpty
              ? AppColors.background.withValues(alpha: .75)
              : AppColors.primary,
          child: Icon(
            step < 0 ? Icons.chevron_left : Icons.chevron_right,
            color: hovering.isEmpty
                ? AppColors.textPrimary
                : AppColors.background,
          ),
        ),
      ),
    );
  }

  Widget _tile(int index, double width, double height) {
    final scene = widget.scenes[index];
    final name = scene.name;
    final pinned = widget.pins.contains(name);
    final preview = ScenePreviewBox(
      sceneName: name,
      sceneIndex: index + 1,
      isProgram: name == widget.activeProgramScene,
      isPreview: widget.studioModeEnabled && name == widget.activePreviewScene,
      thumbnailBase64: scene.currentFrame,
    );
    final select = widget.onSelectScene;
    final tile = Stack(
      fit: StackFit.expand,
      children: [
        InkWell(
          onTap: select == null || _dragging
              ? null
              : () {
                  Haptics.selection();
                  select(name);
                },
          child: preview,
        ),
        if (widget.showPins || pinned)
          PositionedDirectional(
            top: 4,
            end: 4,
            child: IgnorePointer(
              ignoring: !widget.showPins,
              child: Material(
                color: AppColors.background.withValues(alpha: .85),
                shape: const CircleBorder(),
                child: widget.showPins
                    ? ProfilePin(name: name)
                    : const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.push_pin,
                          size: 14,
                          semanticLabel: 'Pinned',
                        ),
                      ),
              ),
            ),
          ),
      ],
    );
    final reorder = widget.onReorder;
    if (reorder == null) return tile;
    return DragTarget<String>(
      key: ValueKey(name),
      onWillAcceptWithDetails: (details) =>
          details.data != name && widget.pins.contains(details.data) == pinned,
      onAcceptWithDetails: (details) {
        reorder(details.data, name);
        Haptics.selection();
      },
      builder: (context, candidates, _) => LongPressDraggable<String>(
        data: name,
        maxSimultaneousDrags: _dragging ? 0 : 1,
        hapticFeedbackOnStart: false,
        onDragStarted: () {
          Haptics.medium();
          setState(() => _dragging = true);
        },
        onDragCompleted: _endDrag,
        onDraggableCanceled: (_, _) => _endDrag(),
        feedback: Material(
          color: Colors.transparent,
          child: Transform.scale(
            scale: .85,
            child: SizedBox(width: width, height: height, child: preview),
          ),
        ),
        childWhenDragging: Opacity(opacity: .3, child: tile),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: candidates.isEmpty
                ? null
                : Border.all(color: AppColors.primary, width: 3),
          ),
          child: tile,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scenes = widget.scenes;
    final gridCount = widget.gridCount;
    if (scenes.isEmpty) return const Center(child: Text('No scenes available'));
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final columns = wide ? 4 : 2;
    final pages = (scenes.length / gridCount).ceil();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
        final rows = (scenes.length.clamp(1, gridCount) / columns).ceil();
        final height = widget.tileHeight ?? (width * 9 / 16).clamp(88.0, 180.0);
        return SizedBox(
          height: rows * height + (rows - 1) * 8,
          child: Stack(
            children: [
              PageView.builder(
                key: PageStorageKey('scenes-$gridCount'),
                controller: _controller,
                itemCount: pages,
                itemBuilder: (_, page) {
                  final start = page * gridCount;
                  return GridView.builder(
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      mainAxisExtent: height,
                    ),
                    itemCount: (scenes.length - start).clamp(0, gridCount),
                    itemBuilder: (_, index) =>
                        _tile(start + index, width, height),
                  );
                },
              ),
              if (_dragging && pages > 1 && widget.onReorder != null) ...[
                _pageEdge(-1, pages),
                _pageEdge(1, pages),
              ],
            ],
          ),
        );
      },
    );
  }
}
