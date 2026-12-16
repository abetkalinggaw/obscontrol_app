import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/main.dart';
import 'package:obscontrol_app/models/obs_audio_source.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/screens/barcode_scanner_screen.dart';
import 'package:obscontrol_app/ui/screens/connection_settings_screen.dart';
import 'package:obscontrol_app/ui/screens/main_navigation_screen.dart';
import 'package:obscontrol_app/ui/widgets/audio_horizontal_channel_strip.dart';
import 'package:obscontrol_app/ui/widgets/liquid_glass_bottom_bar.dart';
import 'package:obscontrol_app/ui/widgets/safe_action_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StorageService storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'obs_auto_reconnect': false});
    storage = await StorageService.init();
  });

  Widget app(Widget child, {TargetPlatform platform = TargetPlatform.iOS}) {
    return ProviderScope(
      overrides: [storageServiceProvider.overrideWithValue(storage)],
      child: MaterialApp(
        theme: AppTheme.darkTheme.copyWith(platform: platform),
        home: child,
      ),
    );
  }

  testWidgets('iOS tabs retain all destinations and honor the home indicator', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      app(
        MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.only(bottom: 34),
            viewPadding: EdgeInsets.only(bottom: 34),
          ),
          child: Scaffold(
            bottomNavigationBar: LiquidGlassBottomBar(
              currentIndex: 0,
              onTap: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(CupertinoTabBar), findsOneWidget);
    expect(tester.getSize(find.byType(CupertinoTabBar)).height, 88);
    for (final label in ['Switcher', 'Multiview', 'Audio', 'Settings']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Settings'));
    expect(selected, 3);
  });

  for (final confirm in [false, true]) {
    testWidgets(
      'iOS safety alert returns $confirm without accidental dismissal',
      (tester) async {
        bool? result;
        await tester.pumpWidget(
          app(
            Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await SafeActionDialog.show(
                      context,
                      title: 'Stop Stream',
                      message: 'Stop the live broadcast?',
                      confirmLabel: 'Stop',
                    );
                  },
                  child: const Text('Open alert'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open alert'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        expect(
          tester
              .widget<CupertinoDialogAction>(
                find.widgetWithText(CupertinoDialogAction, 'Stop'),
              )
              .isDestructiveAction,
          isTrue,
        );
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(result, isNull);
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        await tester.tap(find.text(confirm ? 'Stop' : 'Cancel'));
        await tester.pumpAndSettle();
        expect(result, confirm);
      },
    );
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('tab back behavior follows $platform conventions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(const MainNavigationScreen(), platform: platform),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      final scope = tester.widget<PopScope>(
        find.byWidgetPredicate((widget) => widget is PopScope).first,
      );
      expect(scope.canPop, platform == TargetPlatform.iOS);
      scope.onPopInvokedWithResult!(false, null);
      await tester.pumpAndSettle();
      if (platform == TargetPlatform.iOS) {
        expect(
          tester
              .widget<CupertinoTabBar>(find.byType(CupertinoTabBar))
              .currentIndex,
          3,
        );
      } else {
        expect(
          tester
              .widget<LiquidGlassBottomBar>(find.byType(LiquidGlassBottomBar))
              .currentIndex,
          0,
        );
      }
    });
  }

  testWidgets('iOS volume slider still sends volume changes', (tester) async {
    double? volume;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: AudioHorizontalChannelStrip(
            source: const ObsAudioSource(name: 'Microphone', volumeMul: 0.25),
            onVolumeChanged: (value) => volume = value,
            onToggleMute: () {},
          ),
        ),
      ),
    );
    expect(find.byType(CupertinoSlider), findsOneWidget);
    final bounds = tester.getRect(find.byType(CupertinoSlider));
    await tester.dragFrom(
      Offset(bounds.left + 22 + (bounds.width - 44) * 0.25, bounds.center.dy),
      const Offset(50, 0),
    );
    expect(volume, isNotNull);
    expect(volume, greaterThan(0.25));
  });

  testWidgets('iOS adaptive preference switches persist changes', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(const Scaffold(body: ConnectionSettingsScreen())),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Haptic Vibration Feedback'),
      250,
    );
    final toggle = find.widgetWithText(
      SwitchListTile,
      'Haptic Vibration Feedback',
    );
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(storage.getHapticsEnabled(), isFalse);
  });

  testWidgets(
    'iOS camera denial explains Settings recovery and keeps gallery available',
    (tester) async {
      await tester.pumpWidget(
        app(const BarcodeScannerScreen(autoConnect: false)),
      );
      await tester.pump();
      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      final message = scanner.errorBuilder!(
        tester.element(find.byType(MobileScanner)),
        const MobileScannerException(
          errorCode: MobileScannerErrorCode.permissionDenied,
        ),
      );
      await tester.pumpWidget(app(Scaffold(body: message)));
      expect(
        find.textContaining(
          'Allow camera access for MULMEDMUMED in iOS Settings',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('photo library below'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('iOS scroll gestures dismiss the keyboard', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const ObsControlApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final behavior = tester
        .widget<MaterialApp>(find.byType(MaterialApp))
        .scrollBehavior;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme.copyWith(platform: TargetPlatform.iOS),
        scrollBehavior: behavior,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                TextField(focusNode: focus),
                const SizedBox(height: 1600),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant({TargetPlatform.iOS}));
}
