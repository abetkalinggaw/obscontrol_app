import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';

class ScenePreviewBox extends StatelessWidget {
  final String sceneName;
  final bool isProgram;
  final bool isPreview;
  final String? thumbnailBase64;
  final double aspectRatio;
  final Widget? overlay;
  final bool showTallyBanner;
  final int? sceneIndex;

  const ScenePreviewBox({
    super.key,
    required this.sceneName,
    this.isProgram = false,
    this.isPreview = false,
    this.thumbnailBase64,
    this.aspectRatio = 16 / 9,
    this.overlay,
    this.showTallyBanner = true,
    this.sceneIndex,
  });

  static Widget frame(String? data) {
    const fallback = Center(
      child: Icon(
        Icons.videocam_off_outlined,
        color: AppColors.textMuted,
        semanticLabel: 'Preview unavailable',
      ),
    );
    if (data == null || data.isEmpty) return fallback;
    try {
      return Image.memory(
        base64Decode(data),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      );
    } on FormatException {
      return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tally = isProgram
        ? 'Program'
        : isPreview
        ? 'Preview'
        : null;
    final color = isProgram ? AppColors.liveRed : AppColors.previewAmber;
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.backgroundDeep,
          borderRadius: BorderRadius.circular(8),
          border: tally == null ? null : Border.all(color: color, width: 2),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(
              key: ValueKey(sceneName),
              child: frame(thumbnailBase64),
            ),
            ?overlay,
            if (tally != null)
              Positioned(
                top: 4,
                left: 4,
                right: 4,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      tally,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.background,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
            if (showTallyBanner)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ColoredBox(
                  color: const Color(0xDE101316),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        if (sceneIndex != null) ...[
                          Text(
                            sceneIndex.toString().padLeft(2, '0'),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            sceneName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: sceneIndex == null ? 15 : 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
