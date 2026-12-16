import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/models/connection_state.dart';
import 'package:obscontrol_app/models/obs_scene.dart';
import 'package:obscontrol_app/models/obs_stats.dart';
import 'package:obscontrol_app/providers/obs_provider.dart';
import 'package:obscontrol_app/providers/scenes_provider.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/screens/live_screen.dart';
import 'package:obscontrol_app/ui/widgets/scene_grid.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Multiview Arrange & Lock Tests', () {
    test(
      'StorageService persists and restores scene order and lock state',
      () async {
        SharedPreferences.setMockInitialValues({});
        final storage = await StorageService.init();

        expect(storage.getSceneOrder(), isEmpty);
        expect(storage.getMultiviewLocked(), isFalse);

        await storage.setSceneOrder(['Scene C', 'Scene A', 'Scene B']);
        await storage.setMultiviewLocked(true);

        expect(storage.getSceneOrder(), ['Scene C', 'Scene A', 'Scene B']);
        expect(storage.getMultiviewLocked(), isTrue);
      },
    );

    test(
      'ScenesNotifier applies custom scene order and updates persistence',
      () async {
        SharedPreferences.setMockInitialValues({});
        final storage = await StorageService.init();

        final container = ProviderContainer(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
        );

        // Initialize scenesProvider to register onScenesUpdated callback
        container.read(scenesProvider);
        final broadcastService = container.read(broadcastServiceProvider);

        // Send initial scenes from OBS
        broadcastService.onScenesUpdated?.call(
          const [
            ObsScene(name: 'Scene 1', sceneIndex: 0),
            ObsScene(name: 'Scene 2', sceneIndex: 1),
            ObsScene(name: 'Scene 3', sceneIndex: 2),
          ],
          'Scene 1',
          'Scene 2',
        );

        var state = container.read(scenesProvider);
        expect(state.scenes.map((s) => s.name).toList(), [
          'Scene 1',
          'Scene 2',
          'Scene 3',
        ]);

        // Reorder scenes: move index 2 (Scene 3) to index 0
        container.read(scenesProvider.notifier).reorderScenes(2, 0);

        state = container.read(scenesProvider);
        expect(state.scenes.map((s) => s.name).toList(), [
          'Scene 3',
          'Scene 1',
          'Scene 2',
        ]);
        expect(storage.getSceneOrder(), ['Scene 3', 'Scene 1', 'Scene 2']);

        // Lock multiview
        container.read(scenesProvider.notifier).toggleMultiviewLock();
        state = container.read(scenesProvider);
        expect(state.isLocked, isTrue);
        expect(storage.getMultiviewLocked(), isTrue);

        // While locked, reordering should be blocked
        container.read(scenesProvider.notifier).reorderScenes(0, 2);
        state = container.read(scenesProvider);
        expect(state.scenes.map((s) => s.name).toList(), [
          'Scene 3',
          'Scene 1',
          'Scene 2',
        ]);
      },
    );

    testWidgets(
      'Hold and drag on the switcher persists order and respects the lock',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final storage = await StorageService.init();

        final container = ProviderContainer(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
        );

        container
            .read(obsProvider.notifier)
            .setMockState(
              status: ObsConnectionStatus.connected,
              stats: const ObsStats(
                studioModeEnabled: false,
                currentProgramScene: 'Scene 1',
              ),
            );

        container.read(scenesProvider);
        final obsService = container.read(obsWebSocketServiceProvider);
        obsService.onScenesUpdated?.call(
          const [
            ObsScene(name: 'Scene 1', sceneIndex: 0),
            ObsScene(name: 'Scene 2', sceneIndex: 1),
          ],
          'Scene 1',
          '',
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const Scaffold(body: LiveScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        addTearDown(container.dispose);
        final grid = find.byType(SceneGrid);
        await tester.ensureVisible(grid);
        final tiles = find.byType(LongPressDraggable<String>);
        expect(tiles, findsNWidgets(2));
        final drag = await tester.startGesture(tester.getCenter(tiles.last));
        await tester.pump(const Duration(milliseconds: 600));
        await drag.moveTo(tester.getCenter(tiles.first));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(storage.getSceneOrder(), ['Scene 2', 'Scene 1']);
        expect(tester.widget<SceneGrid>(grid).scenes.first.name, 'Scene 2');
        await tester.ensureVisible(find.byTooltip('Grid options'));
        await tester.tap(find.byTooltip('Grid options'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Lock scene order'));
        await tester.tap(find.text('Lock scene order'));
        await tester.pumpAndSettle();
        expect(container.read(scenesProvider).isLocked, isTrue);
        expect(tiles, findsNothing);
        await tester.tap(find.text('Lock scene order'));
        await tester.pumpAndSettle();
        expect(container.read(scenesProvider).isLocked, isFalse);
        expect(tiles, findsNWidgets(2));
      },
    );

    testWidgets(
      'SceneGrid in locked mode allows selecting scene but disables layout arrangement',
      (WidgetTester tester) async {
        var selected = '';
        const scenes = [
          ObsScene(name: 'Cam 1', sceneIndex: 0),
          ObsScene(name: 'Cam 2', sceneIndex: 1),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: SceneGrid(
                scenes: scenes,
                activeProgramScene: 'Cam 1',
                activePreviewScene: '',
                studioModeEnabled: false,
                onSelectScene: (name) => selected = name,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap on Cam 2 while locked - should successfully select scene
        await tester.tap(find.text('Cam 2'));
        await tester.pumpAndSettle();

        expect(selected, 'Cam 2');

        // Drag handles should NOT be rendered when locked
        expect(find.byIcon(Icons.drag_indicator_rounded), findsNothing);
        // DragTargets should NOT be rendered when locked
        expect(find.byType(DragTarget<String>), findsNothing);
      },
    );
  });
}
