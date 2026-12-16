import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/services/broadcast_service.dart';
import 'package:obscontrol_app/core/services/obs_websocket_service.dart';

void main() {
  test(
    'OBS only fades to a verified empty Black scene and reuses it',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final service = ObsWebSocketService()..autoReconnect = false;
      final ready = Completer<void>();
      final commands = <String>[];
      final sockets = <WebSocket>[];
      const target = {'sceneName': 'Black'};
      List? items = [];
      var created = false;
      var rejectDuration = false;
      service.onScenesUpdated = (_, _, _) {
        if (!ready.isCompleted) ready.complete();
      };
      addTearDown(() async {
        service.disconnect(notify: false);
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      });

      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.add(
          jsonEncode({
            'op': 0,
            'd': {'rpcVersion': 1},
          }),
        );
        socket.listen((raw) {
          if (socket.readyState != WebSocket.open) return;
          final message = jsonDecode(raw as String) as Map;
          if (message['op'] == 1) {
            socket.add(jsonEncode({'op': 2, 'd': {}}));
            return;
          }
          if (message['op'] != 6) return;
          final request = message['d'] as Map;
          final type = request['requestType'] as String;
          final args = request['requestData'];
          final data = <String, dynamic>{};
          switch (type) {
            case 'GetSceneList':
              data['scenes'] = [if (created) target];
            case 'CreateScene':
              expect(args, target);
              commands.add(type);
              created = true;
            case 'GetSceneItemList':
              expect(args, target);
              data['sceneItems'] = items;
            case 'SetCurrentSceneTransition':
              expect(args, {'transitionName': 'Fade'});
              commands.add(type);
            case 'SetCurrentSceneTransitionDuration':
              expect(args, {'transitionDuration': 500});
              commands.add(type);
            case 'SetCurrentProgramScene':
              expect(args, target);
              commands.add(type);
            case 'TriggerStudioModeTransition':
              fail('An unrelated Preview must never be taken live');
          }
          socket.add(
            jsonEncode({
              'op': 7,
              'd': {
                'requestId': request['requestId'],
                'requestStatus': {
                  'result':
                      !(rejectDuration &&
                          type == 'SetCurrentSceneTransitionDuration'),
                },
                'responseData': data,
              },
            }),
          );
        });
      });

      await service.connect(host: '127.0.0.1', port: server.port, password: '');
      await ready.future.timeout(const Duration(seconds: 4));
      Future<void> fade({bool create = false}) =>
          service.fadeToBlack(create: create, durationMs: 500);
      const fadeCommands = [
        'SetCurrentSceneTransition',
        'SetCurrentSceneTransitionDuration',
        'SetCurrentProgramScene',
      ];
      await fade(create: true);
      await fade();
      expect(commands, ['CreateScene', ...fadeCommands, ...fadeCommands]);
      commands.clear();
      items = [
        {'sourceName': 'Camera'},
      ];
      await expectLater(fade(), throwsA(isA<BlackSceneOccupied>()));
      items = null;
      await expectLater(fade(), throwsStateError);
      expect(commands, isEmpty);
      items = [];
      rejectDuration = true;
      await expectLater(fade(), throwsStateError);
      expect(commands, isNot(contains('SetCurrentProgramScene')));
    },
  );
}
