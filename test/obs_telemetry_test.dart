import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/constants/app_theme.dart';
import 'package:obscontrol_app/core/services/obs_websocket_service.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/models/connection_state.dart';
import 'package:obscontrol_app/models/obs_stats.dart';
import 'package:obscontrol_app/providers/obs_provider.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/screens/connection_settings_screen.dart';
import 'package:obscontrol_app/ui/widgets/telemetry_header.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttpOverrides extends HttpOverrides {}

const _stats = ObsStats(
  obsVersion: '32.0.1',
  obsWebSocketVersion: '5.6.3',
  enginePlatform: 'Windows 11',
  baseWidth: 2560,
  baseHeight: 1440,
  outputWidth: 1920,
  outputHeight: 1080,
  fpsNumerator: 60000,
  fpsDenominator: 1001,
  activeFps: 59.93,
  cpuUsage: 0,
  memoryUsage: 345.6,
  averageFrameTimeMs: 2.37,
  renderTotalFrames: 1000,
  renderSkippedFrames: 10,
  outputTotalFrames: 2000,
  outputSkippedFrames: 40,
  droppedFrames: 15,
  totalStreamFrames: 500,
  uploadBytesPerSecond: 562500,
  uploadedBytes: 12500000,
  hasUploadSample: true,
);

class _ConnectedObs extends ObsNotifier {
  final ObsStats telemetry;
  _ConnectedObs(this.telemetry);
  @override
  ObsConnectionState build() => ObsConnectionState(
    status: ObsConnectionStatus.connected,
    stats: telemetry,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('OBS upload traffic follows stream bytes without a helper', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final service = ObsWebSocketService()..autoReconnect = false;
    final sockets = <WebSocket>[];
    final closing = <WebSocket>{};
    final samples = StreamController<ObsStats>.broadcast();
    service.onStatsUpdated = samples.add;
    var bytes = 1000000;
    var networkRate = 562500;
    final trafficClock = Stopwatch()..start();
    var lastTrafficMs = trafficClock.elapsedMilliseconds;
    var duration = 10000;
    var active = true;
    var fail = false;
    var fpsNumerator = 60000;
    var outputWidth = 1920;
    var slowStats = false;
    var statsInFlight = 0;
    var maxStatsInFlight = 0;
    final requestedTypes = <String>[];
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.add(
        jsonEncode({
          'op': 0,
          'd': {'rpcVersion': 1},
        }),
      );
      socket.listen((raw) async {
        if (closing.contains(socket) || socket.readyState != WebSocket.open) {
          return;
        }
        final message = jsonDecode(raw as String) as Map;
        if (message['op'] == 1) {
          socket.add(jsonEncode({'op': 2, 'd': {}}));
        } else if (message['op'] == 6) {
          final request = message['d'] as Map;
          requestedTypes.add(request['requestType'] as String);
          if (request['requestType'] == 'GetStats' && slowStats) {
            statsInFlight++;
            if (statsInFlight > maxStatsInFlight) {
              maxStatsInFlight = statsInFlight;
            }
            await Future<void>.delayed(const Duration(milliseconds: 1200));
            statsInFlight--;
            if (closing.contains(socket) ||
                socket.readyState != WebSocket.open) {
              return;
            }
          }
          if (request['requestType'] == 'GetStreamStatus') {
            final now = trafficClock.elapsedMilliseconds;
            if (active) bytes += networkRate * (now - lastTrafficMs) ~/ 1000;
            lastTrafficMs = now;
          }
          final data = switch (request['requestType']) {
            'GetStats' => {
              'activeFps': 59.93,
              'cpuUsage': 0,
              'memoryUsage': 345.6,
              'averageFrameRenderTime': 2.37,
              'renderTotalFrames': 1000,
              'renderSkippedFrames': 10,
              'outputTotalFrames': 2000,
              'outputSkippedFrames': 40,
            },
            'GetVersion' => {
              'obsVersion': '32.0.1',
              'obsWebSocketVersion': '5.6.3',
              'platformDescription': 'Windows 11',
            },
            'GetVideoSettings' => {
              'baseWidth': 2560,
              'baseHeight': 1440,
              'outputWidth': outputWidth,
              'outputHeight': 1080,
              'fpsNumerator': fpsNumerator,
              'fpsDenominator': 1001,
            },
            'GetStreamStatus' => {
              'outputActive': active,
              'outputDuration': duration,
              'outputBytes': bytes,
              'outputSkippedFrames': 15,
              'outputTotalFrames': 500,
            },
            'GetRecordStatus' => {
              'outputActive': true,
              'outputPaused': false,
              'outputDuration': 12500,
            },
            _ => <String, dynamic>{},
          };
          socket.add(
            jsonEncode({
              'op': 7,
              'd': {
                'requestId': request['requestId'],
                'requestStatus': {'result': !fail},
                'responseData': data,
              },
            }),
          );
        }
      });
    });
    addTearDown(() async {
      closing.addAll(sockets);
      service.disconnect(notify: false);
      for (final socket in sockets) {
        await socket.close();
      }
      await server.close(force: true);
      await samples.close();
    });
    Future<ObsStats> next(bool Function(ObsStats) predicate) => samples.stream
        .firstWhere(predicate)
        .timeout(const Duration(seconds: 8));
    await HttpOverrides.runWithHttpOverrides(() async {
      final initial = next(
        (s) =>
            s.recordTimecodeSeconds == 12 &&
            s.configuredFps != null &&
            s.obsVersion != null,
      );
      await service.connect(host: '127.0.0.1', port: server.port, password: '');
      final first = await initial;
      expect(first.activeFps, 59.93);
      expect(first.cpuUsage, 0);
      expect(first.memoryUsage, 345.6);
      expect(first.averageFrameTimeMs, 2.37);
      expect(first.configuredFps, closeTo(59.94006, 0.00001));
      expect(first.baseWidth, 2560);
      expect(first.outputHeight, 1080);
      expect(first.enginePlatform, 'Windows 11');
      expect(first.hasUploadSample, false);
      expect(first.renderSkippedFrames, 10);
      expect(first.outputSkippedFrames, 40);
      expect(first.droppedFrames, 15);
      fpsNumerator = 30000;
      outputWidth = 1280;
      slowStats = true;
      final measured = await next((s) => s.hasUploadSample);
      expect(measured.uploadBytesPerSecond, closeTo(562500, 20000));
      // Duration stays frozen: bandwidth must follow elapsed time, not frames.
      expect(measured.streamTimecodeSeconds, 10);
      networkRate = 812500;
      final changed = await next(
        (s) =>
            s.hasUploadSample &&
            (s.uploadBytesPerSecond - 812500).abs() < 20000,
      );
      expect(changed.uploadedBytes, greaterThan(measured.uploadedBytes!));
      expect(measured.configuredFps, closeTo(29.97003, 0.00001));
      expect(measured.outputWidth, 1280);
      active = false;
      final stopped = await next((s) => !s.isStreaming && s.hasUploadSample);
      expect(stopped.uploadBytesPerSecond, 0);
      expect(maxStatsInFlight, 1);
      expect(requestedTypes, isNot(contains('GetProfileParameter')));
      fail = true;
      slowStats = false;
      closing.addAll(sockets);
      service.disconnect(notify: false);
      final unavailable = next((s) => s.activeFps == null);
      await service.connect(host: '127.0.0.1', port: server.port, password: '');
      final failed = await unavailable;
      expect(failed.activeFps, isNull);
      expect(failed.configuredFps, isNull);
      expect(failed.hasUploadSample, false);
    }, _RealHttpOverrides());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('settings telemetry uses identical OBS values on $platform', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'obs_auto_reconnect': false});
      final storage = await StorageService.init();
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            obsProvider.overrideWith(() => _ConnectedObs(_stats)),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme.copyWith(platform: platform),
            home: const Scaffold(body: ConnectionSettingsScreen()),
          ),
        ),
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -6000));
      await tester.pumpAndSettle();
      for (final value in [
        '59.94 FPS',
        '59.93 FPS',
        '0.0%',
        '2.37 ms',
        '0.563 MB/s',
        '12.50 MB',
        '10 (1.0%)',
        '40 (2.0%)',
        '15 (3.0%)',
        '2560 × 1440',
        '1920 × 1080',
        'Windows 11',
      ]) {
        expect(find.text(value), findsOneWidget);
      }
      expect(find.text(platform.name), findsOneWidget);
      expect(find.textContaining('BITRATE'), findsNothing);
      expect(find.text('OBS UPLOAD TRAFFIC'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'offline header does not show stale OBS telemetry on $platform',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme.copyWith(platform: platform),
            home: Scaffold(
              body: TelemetryHeader(
                connectionStatus: ObsConnectionStatus.disconnected,
                stats: _stats.copyWith(isStreaming: true),
                onToggleCollapse: () {},
                onToggleStream: () {},
                onToggleRecord: () {},
              ),
            ),
          ),
        );
        expect(find.text('OFFLINE'), findsOneWidget);
        expect(find.text('— FPS'), findsOneWidget);
        expect(find.text('CPU 0.0%'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
