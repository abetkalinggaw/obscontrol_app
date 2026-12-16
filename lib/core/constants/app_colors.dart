import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  static const background = Color(0xFF121518);
  static const backgroundDeep = Color(0xFF0B0E10);
  static const obsidianBase = background;
  static const surface = Color(0xFF1C2126);
  static const surfaceElevated = Color(0xFF272E36);
  static const surfaceBorder = Color(0xFF343D47);
  static const surfaceBorderBold = Color(0xFF475460);
  static const surfaceBorderActive = surfaceBorderBold;
  static const liveRed = Color(0xFFFF7479);
  static const previewAmber = Color(0xFFFFC263);
  static const primary = Color(0xFFFF5C00);
  static const connectedGreen = Color(0xFF68D6A3);
  static const accentPurple = Color(0xFFB9A3ED);
  static const accentOrange = previewAmber;

  // Audio VU Meter Levels (Muted Solid Signal Steps)
  static const Color vuGreen = Color(0xFF4FA878);
  static const Color vuYellow = Color(0xFFD49B44);
  static const Color vuRed = Color(0xFFD95D5D);

  // High-Contrast Typography & Metadata
  static const Color textPrimary = Color(0xFFF3F5F6); // Soft Chalk White
  static const Color textSecondary = Color(0xFFB0BBC6); // Muted Cool Slate
  static const Color textMuted = Color(0xFF95A3B1); // Quiet Metadata Slate

  // Flat structural transitions (solid muted tones)
  static const LinearGradient liveGradient = LinearGradient(
    colors: [Color(0xFFD95D5D), Color(0xFFC04B4B)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient previewGradient = LinearGradient(
    colors: [Color(0xFFD49B44), Color(0xFFBC8430)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient vuGradient = LinearGradient(
    colors: [vuGreen, vuYellow, vuRed],
    stops: [0.65, 0.85, 1.0],
  );
}
