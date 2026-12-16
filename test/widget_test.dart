import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/models/obs_audio_source.dart';
import 'package:obscontrol_app/models/obs_scene.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/dialogs/quick_connect_sheet.dart';
import 'package:obscontrol_app/ui/dialogs/connection_guide_dialog.dart';
import 'package:obscontrol_app/ui/widgets/audio_channel_strip.dart';
import 'package:obscontrol_app/ui/widgets/scene_grid.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('SceneGrid displays scenes and triggers selection callback', (
    WidgetTester tester,
  ) async {
    String? selectedScene;
    final scenes = [
      const ObsScene(name: 'Gameplay 4K', sceneIndex: 0, isProgram: true),
      const ObsScene(name: 'Camera Main', sceneIndex: 1, isPreview: false),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SceneGrid(
            scenes: scenes,
            activeProgramScene: 'Gameplay 4K',
            activePreviewScene: '',
            studioModeEnabled: false,
            onSelectScene: (s) => selectedScene = s,
          ),
        ),
      ),
    );

    expect(find.text('Gameplay 4K'), findsOneWidget);
    expect(find.text('Camera Main'), findsOneWidget);
    expect(find.text('01'), findsOneWidget);
    expect(find.text('02'), findsOneWidget);

    await tester.tap(find.text('Camera Main'));
    expect(selectedScene, 'Camera Main');
  });

  testWidgets(
    'AudioChannelStrip shows fader, mute button, and responds to mute tap',
    (WidgetTester tester) async {
      var muteToggled = false;
      const source = ObsAudioSource(
        name: 'Mic/Aux',
        volumeMul: 0.8,
        volumeDb: -3.5,
        muted: false,
        leftLevel: 0.6,
        rightLevel: 0.5,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: AudioChannelStrip(
              source: source,
              onVolumeChanged: (_) {},
              onToggleMute: () => muteToggled = true,
            ),
          ),
        ),
      );

      expect(find.text('Mic/Aux'), findsOneWidget);
      expect(find.text('-3.5 dB'), findsOneWidget);

      // Mute button — volume_up when unmuted
      await tester.tap(find.byIcon(Icons.volume_up_rounded));
      expect(muteToggled, isTrue);
    },
  );

  testWidgets(
    'QuickConnectSheet text fields start empty and display placeholder hints',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => QuickConnectSheet.show(context),
                    child: const Text('OPEN QUICK CONNECT'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN QUICK CONNECT'));
      await tester.pumpAndSettle();

      // Verify all 3 TextFields (Host, Port, Password) start with empty text
      final textFields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(textFields.length, 3);
      for (final tf in textFields) {
        expect(tf.controller?.text, isEmpty);
      }

      // Verify placeholder hint texts
      expect(textFields[0].decoration?.hintText, '192.168.1.100');
      expect(textFields[1].decoration?.hintText, '4455');
      expect(textFields[2].decoration?.hintText, 'WebSocket Password');

      // Switch to vMix tab
      await tester.tap(find.text('vMix'));
      await tester.pumpAndSettle();

      final vmixFields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      // Port field should still be empty and display vMix default port placeholder 8088
      expect(vmixFields[1].controller?.text, isEmpty);
      expect(vmixFields[1].decoration?.hintText, '8088');
      expect(
        vmixFields[2].decoration?.hintText,
        'Leave blank if unauthenticated',
      );
    },
  );

  testWidgets(
    'ConnectionGuideDialog displays guide tabs, instructions, and handles tab switching',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => ConnectionGuideDialog.show(context),
                  child: const Text('OPEN GUIDE'),
                ),
              ),
            ),
          ),
        ),
      );

      // Open guide dialog
      await tester.tap(find.text('OPEN GUIDE'));
      await tester.pumpAndSettle();

      // Verify dialog header & initial OBS tab
      expect(find.text('Connection guide'), findsOneWidget);
      expect(find.text('Built-in WebSocket v5'), findsOneWidget);
      expect(
        find.textContaining('Tools  >  WebSocket Server Settings'),
        findsOneWidget,
      );

      // Switch to Streamlabs tab
      await tester.tap(find.text('Streamlabs'));
      await tester.pumpAndSettle();
      expect(find.text('Streamlabs Remote Access'), findsOneWidget);

      // Switch to vMix tab
      await tester.tap(find.text('vMix'));
      await tester.pumpAndSettle();
      expect(find.text('vMix Web Controller (REST/XML API)'), findsOneWidget);
      expect(
        find.textContaining('Settings  >  Web Controller'),
        findsOneWidget,
      );

      // Switch to Network tab
      await tester.tap(find.text('Network'));
      await tester.pumpAndSettle();
      expect(find.text('Local Network Requirements'), findsOneWidget);
      expect(
        find.textContaining('Find your PC\'s Local IP Address'),
        findsOneWidget,
      );

      // Tap Close to dismiss
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Connection guide'), findsNothing);
    },
  );
}
