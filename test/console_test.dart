import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/core/services/obs_websocket_service.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/models/connection_state.dart';
import 'package:obscontrol_app/models/obs_audio_source.dart';
import 'package:obscontrol_app/models/obs_scene.dart';
import 'package:obscontrol_app/models/obs_stats.dart';
import 'package:obscontrol_app/providers/obs_provider.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/providers/transition_mix_provider.dart';
import 'package:obscontrol_app/ui/screens/main_navigation_screen.dart';
import 'package:obscontrol_app/ui/widgets/scene_grid.dart';
import 'package:obscontrol_app/ui/widgets/scene_preview_box.dart';
import 'package:obscontrol_app/ui/widgets/safe_action_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Studio extends ObsWebSocketService {
  final calls = <String>[];
  Completer<void>? pending;

  @override
  Future<void> setCurrentPreviewScene(String sceneName) async {
    calls.add('preview $sceneName');
    await pending?.future;
  }

  @override
  Future<void> setCurrentProgramScene(String sceneName) async =>
      calls.add('program $sceneName');
  @override
  Future<void> triggerStudioTransition([String transitionName = 'Cut']) async =>
      calls.add(transitionName);
  @override
  Future<void> toggleStudioMode() async => calls.add('studio');
  @override
  Future<void> fadeToBlack({
    required bool create,
    required int durationMs,
  }) async => calls.add('black $create $durationMs');
  @override
  Future<void> toggleRecord() async => calls.add('record');
  @override
  Future<void> toggleStream() async => calls.add('stream');
  @override
  Future<void> toggleInputMute(String inputName) async =>
      calls.add('mute $inputName');
}

void main() {
  late _Studio studio;
  late StorageService storage;
  late ProviderContainer container;
  late ObsNotifier obs;
  final profile = ObsConnectionProfile(
    id: 'desk',
    name: 'Studio desk',
    host: 'studio.local',
    port: 4455,
    password: '',
    lastUsed: DateTime(2026),
  );

  Future<void> mount(
    WidgetTester tester, {
    double scale = 1,
    bool saved = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    storage = await StorageService.init();
    if (saved) await storage.saveProfiles([profile]);
    studio = _Studio();
    container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        obsWebSocketServiceProvider.overrideWithValue(studio),
      ],
    );
    addTearDown(container.dispose);
    obs = container.read(obsProvider.notifier);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainNavigationScreen(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void connected({bool mode = true, int count = 3}) {
    obs.setMockState(
      status: ObsConnectionStatus.connected,
      currentHost: profile.host,
      stats: ObsStats(
        studioModeEnabled: mode,
        isStreaming: true,
        streamTimecodeSeconds: 3661,
        isRecording: true,
        recordTimecodeSeconds: 34,
      ),
    );
    studio.onScenesUpdated!(
      List.generate(count, (i) => ObsScene(name: 'Camera $i', sceneIndex: i)),
      'Camera 0',
      'Camera 1',
    );
    studio.onAudioSourcesUpdated!([const ObsAudioSource(name: 'Mic')]);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  test('Legacy generated names reflect the endpoint without rewriting custom names', () {
    final old = profile.copyWith(name: 'OBS Studio (192.168.1.12)');
    expect(old.displayName, 'OBS Studio (studio.local)');
    expect(old.name, 'OBS Studio (192.168.1.12)');
    expect(profile.displayName, 'Studio desk');
  });

  testWidgets('First run and saved profiles use one Connect flow', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('At a glance'), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    await tap(tester, find.text('Connect to OBS'));
    expect(find.text('Scan OBS QR code'), findsOneWidget);
    expect(find.text('Cloudflare'), findsOneWidget);
    await tap(tester, find.byTooltip('Close'));
    await container.read(settingsProvider.notifier).saveProfile(profile);
    await tester.pumpAndSettle();
    expect(find.text('Connect to Studio desk'), findsOneWidget);
    await tap(tester, find.text('Choose connection'));
    await tap(tester, find.text('Saved profiles'));
    expect(find.text('studio.local:4455'), findsOneWidget);
  });

  testWidgets('At a glance disconnects without stopping the broadcast', (
    tester,
  ) async {
    await mount(tester, saved: true);
    expect(find.text('Disconnect'), findsNothing);
    connected();
    await tester.pumpAndSettle();
    final card = find.ancestor(
      of: find.text('At a glance'),
      matching: find.byType(Card),
    );
    await tap(
      tester,
      find.descendant(of: card, matching: find.text('Disconnect')),
    );
    expect(obs.userExplicitlyDisconnected, isTrue);
    expect(studio.calls, isEmpty);
    expect(find.text('Disconnect'), findsNothing);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Connect to Studio desk'), findsOneWidget);
  });

  testWidgets('Idle, unknown, on air and reconnect are distinct', (
    tester,
  ) async {
    await mount(tester, saved: true);
    obs.setMockState(status: ObsConnectionStatus.connected);
    await tester.pump();
    expect(find.text('Stream unavailable'), findsOneWidget);
    studio.onStatsUpdated!(const ObsStats(isStreaming: false));
    await tester.pump();
    expect(find.text('Stream idle'), findsOneWidget);
    expect(find.text('Recording unavailable'), findsOneWidget);
    connected();
    await tester.pumpAndSettle();
    expect(find.text('01:01:01'), findsOneWidget);
    expect(find.text('Connected · studio.local:4455'), findsOneWidget);
    expect(find.text('00:34'), findsOneWidget);
    expect(find.text('Camera 0'), findsOneWidget);
    await tap(tester, find.text('View diagnostics'));
    expect(find.text('OBS upload traffic'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    obs.setMockState(status: ObsConnectionStatus.connecting);
    await tester.pump();
    expect(find.text('Checking OBS'), findsOneWidget);
    expect(find.text('01:01:01'), findsNothing);
    expect(find.text('Open Live'), findsNothing);
    await tap(tester, find.text('Cancel'));
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets('Studio stages, cuts, mutes and confirms stop on one session', (
    tester,
  ) async {
    await mount(tester);
    connected();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    await tap(tester, find.text('Camera 2'));
    await tap(tester, find.text('Cut'));
    await tap(tester, find.text('Audio'));
    await tap(tester, find.byTooltip('Mute Mic'));
    await tap(tester, find.text('Live'));
    await tap(tester, find.text('Broadcast'));
    await tap(tester, find.text('End stream'));
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('Stop recording'));
    await tap(
      tester,
      find.descendant(
        of: find.byType(SafeActionDialog),
        matching: find.text('Stop recording'),
      ),
    );
    expect(studio.calls, ['preview Camera 2', 'Cut', 'mute Mic', 'record']);
    await tap(tester, find.text('End stream'));
    obs.disconnect();
    connected();
    await tester.pump();
    await tap(
      tester,
      find.descendant(
        of: find.byType(SafeActionDialog),
        matching: find.text('End stream'),
      ),
    );
    expect(studio.calls, isNot(contains('stream')));
    expect(find.textContaining('status changed'), findsOneWidget);
  });

  testWidgets(
    'Normal and fullscreen modes both switch Program after rotation',
    (tester) async {
      await mount(tester);
      connected(mode: false, count: 12);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Open Live'));
      expect(find.text('Cut'), findsNothing);
      await tap(tester, find.text('Camera 2'));
      await tap(tester, find.byTooltip('Monitor mode'));
      tester.view.physicalSize = const Size(740, 360);
      await tester.pumpAndSettle();
      expect(find.text('Broadcast'), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      await tap(tester, find.text('Camera 2'));
      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Camera 9'), findsOneWidget);
      expect(studio.calls, ['program Camera 2', 'program Camera 2']);
      expect(find.byTooltip('Grid options'), findsNothing);
      expect(find.byType(LongPressDraggable<String>), findsNothing);
      await tap(tester, find.text('Exit'));
      expect(find.text('Broadcast'), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('At a glance'), findsOneWidget);
    },
  );

  testWidgets('Studio shows Preview left of Program in both orientations', (
    tester,
  ) async {
    await mount(tester);
    connected();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));

    void checkMonitors() {
      final monitors = find.byWidgetPredicate(
        (widget) => widget is ScenePreviewBox && widget.sceneIndex == null,
      );
      expect(monitors, findsNWidgets(2));
      expect(tester.widget<ScenePreviewBox>(monitors.first).isPreview, isTrue);
      expect(tester.widget<ScenePreviewBox>(monitors.last).isProgram, isTrue);
      final preview = tester.getRect(monitors.first);
      final program = tester.getRect(monitors.last);
      expect(preview.top, program.top);
      expect(preview.right, lessThan(program.left));
      expect(preview.size, program.size);
    }

    checkMonitors();
    await tap(tester, find.byTooltip('Monitor mode'));
    checkMonitors();
    tester.view.physicalSize = const Size(740, 360);
    await tester.pumpAndSettle();
    checkMonitors();
    await tap(tester, find.text('Exit'));
    checkMonitors();
  });

  testWidgets('Studio toggle and fullscreen staging use OBS state', (
    tester,
  ) async {
    await mount(tester);
    connected(mode: false);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    await tap(tester, find.text('Studio off'));
    connected();
    await tester.pumpAndSettle();
    expect(find.text('Studio on'), findsOneWidget);
    await tap(tester, find.byTooltip('Monitor mode'));
    expect(find.byTooltip('Grid options'), findsNothing);
    await tap(tester, find.text('Camera 2'));
    await tap(tester, find.text('Fade'));
    expect(studio.calls, ['studio', 'preview Camera 2', 'Fade']);
    container.read(transitionMixProvider.notifier).reset();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Studio on'));
    expect(studio.calls.last, 'studio');
  });

  testWidgets(
    'Black requires creation consent once and never follows a reconnect',
    (tester) async {
      await mount(tester);
      connected();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Open Live'));
      await tap(tester, find.text('Fade to black'));
      await tap(tester, find.text('Cancel'));
      expect(studio.calls, isEmpty);
      await tap(tester, find.text('Fade to black'));
      obs.disconnect();
      connected();
      await tester.pump();
      await tap(tester, find.text('Create and fade'));
      expect(studio.calls, isEmpty);
      await tap(tester, find.text('Fade to black'));
      await tap(tester, find.text('Create and fade'));
      expect(studio.calls, ['black true 300']);
      studio.onScenesUpdated!(
        const [
          ObsScene(name: 'Camera 0', sceneIndex: 0),
          ObsScene(name: 'Black', sceneIndex: 1),
        ],
        'Camera 0',
        'Black',
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Fade to black'));
      expect(find.byType(SafeActionDialog), findsNothing);
      expect(studio.calls.last, 'black false 300');
    },
  );

  testWidgets('Pending or failed commands never issue a second take', (
    tester,
  ) async {
    await mount(tester);
    connected();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    studio.pending = Completer();
    await tester.ensureVisible(find.text('Camera 2'));
    await tester.tap(find.text('Camera 2'));
    await tester.pump();
    expect(
      tester.widget<SceneGrid>(find.byType(SceneGrid)).onSelectScene,
      isNull,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    studio.pending!.completeError(StateError('failed'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Command unconfirmed'), findsOneWidget);
    expect(studio.calls, ['preview Camera 2']);
    obs.disconnect();
    await tester.pump();
    expect(find.byType(SceneGrid), findsNothing);
  });

  testWidgets(
    'About is inline below Preferences and links directly to licenses',
    (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'MULMEDMUMED',
        packageName: 'com.example.obscontrol_app',
        version: '2.3.4',
        buildNumber: '42',
        buildSignature: '',
      );
      await mount(tester);
      await tap(tester, find.text('Settings'));
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      final about = find.text('About MULMEDMUMED');
      expect(
        tester.getTopLeft(about).dy,
        greaterThan(tester.getBottomLeft(find.text('Haptic feedback')).dy),
      );
      expect(find.text('Version 2.3.4 · Build 42'), findsOneWidget);
      expect(find.byType(AboutListTile), findsNothing);
      await tap(tester, find.text('Open-source licenses'));
      expect(find.byType(AboutDialog), findsNothing);
      expect(find.byType(LicensePage), findsOneWidget);
    },
  );

  testWidgets('Profile editing, default and deletion preserve saved studios', (
    tester,
  ) async {
    await mount(tester, saved: true);
    await container
        .read(settingsProvider.notifier)
        .updateActiveProfileConnection(
          host: 'other.local',
          port: 4455,
          password: '',
          software: StreamingSoftware.obsStudio,
        );
    await tester.pumpAndSettle();
    expect(storage.loadProfiles().length, 2);
    await tap(tester, find.text('Settings'));
    await tap(tester, find.byTooltip('Manage Studio desk'));
    await tap(tester, find.text('Edit profile'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Profile name'),
      'Renamed',
    );
    await tap(tester, find.text('Save profile'));
    expect(storage.loadProfiles().first.name, 'Renamed');
    await tap(tester, find.byTooltip('Manage Renamed'));
    await tap(tester, find.text('Delete profile'));
    await tap(tester, find.text('Delete'));
    expect(storage.loadProfiles().single.host, 'other.local');
  });

  testWidgets('Hold and drag across pages changes only the local scene order', (
    tester,
  ) async {
    await mount(tester);
    connected(mode: false, count: 10);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    final grid = find.byType(SceneGrid);
    await tester.ensureVisible(grid);
    await tester.pumpAndSettle();
    final tiles = find.byType(LongPressDraggable<String>);
    final start = tester.getCenter(tiles.first);
    final hold = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    await hold.up();
    await tester.pumpAndSettle();
    expect(storage.getSceneOrder(), isEmpty);
    expect(studio.calls, isEmpty);
    final drag = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(Offset(tester.getRect(grid).right - 8, start.dy));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Camera 9'), findsOneWidget);
    await drag.moveTo(tester.getCenter(find.text('Camera 9')));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(studio.calls, isEmpty);
    expect(storage.getSceneOrder().last, 'Camera 0');
    connected(mode: false, count: 10);
    await tester.pumpAndSettle();
    expect(tester.widget<SceneGrid>(grid).scenes.last.name, 'Camera 0');
    await tap(tester, find.text('Camera 9'));
    expect(studio.calls, ['program Camera 9']);
  });

  testWidgets(
    'Pins follow the connected profile and never issue OBS commands',
    (tester) async {
      await mount(tester, saved: true);
      connected();
      studio.onAudioSourcesUpdated!([
        const ObsAudioSource(name: 'Mic'),
        const ObsAudioSource(name: 'Music'),
      ]);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Open Live'));
      await tap(tester, find.byTooltip('Grid options'));
      await tap(tester, find.byTooltip('Pin Camera 2'));
      await tap(tester, find.byTooltip('Close grid options'));
      expect(
        tester.widget<SceneGrid>(find.byType(SceneGrid)).scenes.first.name,
        'Camera 2',
      );
      final grid = find.byType(SceneGrid);
      await tester.ensureVisible(grid);
      await tester.pumpAndSettle();
      final tiles = find.byType(LongPressDraggable<String>);
      final drag = await tester.startGesture(tester.getCenter(tiles.last));
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveTo(tester.getCenter(tiles.at(1)));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(tester.widget<SceneGrid>(grid).scenes.map((s) => s.name), [
        'Camera 2',
        'Camera 1',
        'Camera 0',
      ]);
      await tap(tester, find.text('Audio'));
      await tap(tester, find.byTooltip('Mixer options'));
      await tap(tester, find.text('Channel visibility'));
      await tap(tester, find.byTooltip('Pin Music'));
      await tap(tester, find.text('Done'));
      expect(
        tester.getTopLeft(find.text('Music')).dy,
        lessThan(tester.getTopLeft(find.text('Mic')).dy),
      );
      final saved = storage.loadProfiles().single;
      expect(saved.pinnedChannels, ['Music']);
      expect(saved.pinnedScenes, ['Camera 2']);
      expect(studio.calls, isEmpty);
    },
  );

  testWidgets('Stale previews are hidden and fresh frames recover', (
    tester,
  ) async {
    await mount(tester);
    connected(mode: false);
    studio.onThumbnailsUpdated!([
      ObsScene(
        name: 'Camera 0',
        sceneIndex: 0,
        thumbnailBase64: 'old',
        capturedAt: DateTime.now().subtract(const Duration(seconds: 6)),
      ),
    ]);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    expect(find.text('Preview frames are stale'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    connected(mode: false);
    await tester.pump();
    expect(find.text('Preview frames are stale'), findsNothing);
  });

  testWidgets('Large text, long labels and narrow screens stay usable', (
    tester,
  ) async {
    await mount(tester, scale: 1.6);
    tester.view.physicalSize = const Size(320, 568);
    connected();
    studio.onScenesUpdated!(
      [ObsScene(name: 'Long scene ' * 8, sceneIndex: 1)],
      'Long scene ' * 8,
      'Long scene ' * 8,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Open Live'));
    expect(tester.takeException(), isNull);
    await tap(tester, find.byTooltip('Grid options'));
    await tap(tester, find.byTooltip('Close grid options'));
    await tap(tester, find.text('Audio'));
    await tap(tester, find.text('Settings'));
    expect(tester.takeException(), isNull);
  });
}
