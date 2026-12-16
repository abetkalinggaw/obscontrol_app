import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscontrol_app/core/services/cloudflare_credentials_service.dart';
import 'package:obscontrol_app/core/services/obs_websocket_service.dart';
import 'package:obscontrol_app/core/services/storage_service.dart';
import 'package:obscontrol_app/core/services/vmix_http_service.dart';
import 'package:obscontrol_app/core/utils/obs_qr_parser.dart';
import 'package:obscontrol_app/models/connection_state.dart';
import 'package:obscontrol_app/providers/obs_provider.dart';
import 'package:obscontrol_app/providers/settings_provider.dart';
import 'package:obscontrol_app/ui/widgets/connection_fields.dart';
import 'package:obscontrol_app/ui/dialogs/quick_connect_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _headers = {
  'CF-Access-Client-Id': 'test-client',
  'CF-Access-Client-Secret': 'test-secret',
};

class _RealHttpOverrides extends HttpOverrides {}

/// Send production HTTPS/WSS requests to a loopback test origin without TLS.
class _LoopbackClient implements HttpClient {
  final HttpClient _client = _RealHttpOverrides().createHttpClient(null);
  final int port;
  final uris = <Uri>[];
  _LoopbackClient(this.port);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    uris.add(url);
    return _client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ObsConnectionProfile _profile(String id) => ObsConnectionProfile(
  id: id,
  name: id,
  host: 'wss://obs.example.com',
  port: 443,
  password: '',
  lastUsed: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  test('Quick Tunnels accept HTTPS paste without Access and require an OBS password', () {
    final uri = connectionUri(
      'https://sample-tunnel.trycloudflare.com',
      4455,
      StreamingSoftware.obsStudio,
    );
    expect(uri.toString(), 'wss://sample-tunnel.trycloudflare.com:443');
    validateAccessHeaders(uri, {}, password: 'obs-test-password');
    expect(() => validateAccessHeaders(uri, {}), throwsFormatException);
    expect(
      () => validateAccessHeaders(uri, _headers, password: 'obs-test-password'),
      throwsFormatException,
    );
    expect(
      () => connectionUri(
        'https://sample-tunnel.trycloudflare.com',
        8088,
        StreamingSoftware.vmix,
      ),
      throwsFormatException,
    );
    expect(
      () => validateAccessHeaders(
        Uri.parse('wss://sample-tunnel.trycloudflare.com:8443'),
        {},
        password: 'obs-test-password',
      ),
      throwsFormatException,
    );
    expect(
      () => validateAccessHeaders(
        Uri.parse('wss://sample-tunnel.trycloudflare.com.evil.example:443'),
        {},
        password: 'obs-test-password',
      ),
      throwsFormatException,
    );
    expect(
      () => validateAccessHeaders(
        Uri.parse('ws://sample-tunnel.trycloudflare.com:443'),
        {},
        password: 'obs-test-password',
      ),
      throwsFormatException,
    );
    final scanned = ObsQrParser.parse(
      'https://sample-tunnel.trycloudflare.com',
    );
    expect(scanned!.host, uri.toString());
  });

  for (final authenticationEnabled in [false, true]) {
    test(
      'Quick Tunnel OBS handshake with authentication enabled=$authenticationEnabled',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        WebSocket? socket;
        Map? identify;
        var accessHeadersReceived = false;
        var closing = false;
        server.listen((request) async {
          accessHeadersReceived =
              request.headers.value('CF-Access-Client-Secret') != null;
          socket = await WebSocketTransformer.upgrade(request);
          socket!.add(
            jsonEncode({
              'op': 0,
              'd': {
                'rpcVersion': 1,
                if (authenticationEnabled)
                  'authentication': {
                    'challenge': 'test-challenge',
                    'salt': 'test-salt',
                  },
              },
            }),
          );
          socket!.listen((raw) {
            if (closing) return;
            final message = jsonDecode(raw as String) as Map;
            if (message['op'] == 1) {
              identify = message['d'] as Map;
              socket!.add(jsonEncode({'op': 2, 'd': {}}));
            } else if (message['op'] == 6) {
              socket!.add(
                jsonEncode({
                  'op': 7,
                  'd': {
                    'requestId': message['d']['requestId'],
                    'requestStatus': {'result': false},
                  },
                }),
              );
            }
          });
        });
        final service = ObsWebSocketService()..autoReconnect = false;
        final result = Completer<ObsConnectionStatus>();
        String? error;
        service.onStatusChanged = (status, message) {
          if (status == ObsConnectionStatus.connected ||
              status == ObsConnectionStatus.error) {
            error = message;
            if (!result.isCompleted) result.complete(status);
          }
        };
        addTearDown(() async {
          closing = true;
          service.disconnect(notify: false);
          await socket?.close();
          await server.close(force: true);
        });
        await service.connect(
          host: 'https://sample-tunnel.trycloudflare.com',
          port: 443,
          password: 'obs-test-password',
          httpClient: _LoopbackClient(server.port),
        );
        expect(
          await result.future.timeout(const Duration(seconds: 3)),
          authenticationEnabled
              ? ObsConnectionStatus.connected
              : ObsConnectionStatus.error,
        );
        expect(accessHeadersReceived, isFalse);
        if (authenticationEnabled) {
          expect(identify!['authentication'], isNotEmpty);
          expect(identify!['authentication'], isNot('obs-test-password'));
        } else {
          expect(identify, isNull);
          expect(error, contains('Enable WebSocket authentication'));
        }
      },
    );
  }

  testWidgets(
    'pasting a Quick Tunnel URL removes Access fields and validates the OBS password',
    (tester) async {
      final key = GlobalKey<ConnectionFieldsState>();
      final host = TextEditingController();
      final port = TextEditingController();
      final password = TextEditingController();
      addTearDown(host.dispose);
      addTearDown(port.dispose);
      addTearDown(password.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConnectionFields(
                  key: key,
                  hostController: host,
                  portController: port,
                  passwordController: password,
                  software: StreamingSoftware.obsStudio,
                ),
              ),
            ),
          ),
        ),
      );
      host.text = 'https://sample-tunnel.trycloudflare.com';
      await tester.pumpAndSettle();
      expect(find.text('Quick Tunnel (free)'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Access Client ID'), findsNothing);
      expect(await key.currentState!.validateAndSave(), isFalse);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Enter the OBS WebSocket password and enable'),
        findsOneWidget,
      );
      password.text = 'obs-test-password';
      expect(await key.currentState!.validateAndSave(), isTrue);
      expect(host.text, 'wss://sample-tunnel.trycloudflare.com:443');
      expect(port.text, '443');
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'secure URLs preserve their scheme, canonical identity, and default port',
    () {
      expect(
        connectionUri(
          'wss://OBS.example.com/',
          4455,
          StreamingSoftware.obsStudio,
        ).toString(),
        'wss://obs.example.com:443',
      );
      expect(
        connectionUri(
          'https://vmix.example.com',
          8088,
          StreamingSoftware.vmix,
        ).port,
        443,
      );
      expect(
        connectionUri(
          '192.168.1.2',
          4455,
          StreamingSoftware.obsStudio,
        ).toString(),
        'ws://192.168.1.2:4455',
      );
      expect(
        cloudflareCredentialKey(
          'wss://obs.example.com:443/',
          StreamingSoftware.obsStudio,
        ),
        cloudflareCredentialKey(
          'wss://obs.example.com',
          StreamingSoftware.obsStudio,
        ),
      );
      for (final url in [
        'ws://obs.example.com',
        'https://obs.example.com',
        'wss://user:secret@obs.example.com',
        'wss://obs.example.com/path',
        'wss://obs.example.com?token=secret',
        'wss://obs.example.com#secret',
        'wss://',
      ]) {
        expect(
          () => connectionUri(url, 443, StreamingSoftware.obsStudio),
          throwsFormatException,
          reason: url,
        );
      }
      expect(
        () => validateAccessHeaders(Uri.parse('ws://localhost'), _headers),
        throwsFormatException,
      );
      expect(
        () => validateAccessHeaders(Uri.parse('wss://obs.example.com'), {}),
        throwsFormatException,
      );
    },
  );

  test(
    'secure QR URLs retain scheme and never interpret paths as passwords',
    () {
      final data = ObsQrParser.parse('wss://obs.example.com');
      expect(data!.host, 'wss://obs.example.com:443');
      expect(data.port, 443);
      expect(data.password, isEmpty);
      expect(ObsQrParser.parse('wss://obs.example.com/secret'), isNull);
      expect(ObsQrParser.parse('wss://obs.example.com?auth=secret'), isNull);
      expect(
        ObsQrParser.parse('{"server":"wss://obs.example.com","port":4455}'),
        isNotNull,
      );
    },
  );

  test('Access credentials stay outside profile JSON and survive referenced history', () async {
    final storage = await StorageService.init();
    final container = ProviderContainer(
      overrides: [storageServiceProvider.overrideWithValue(storage)],
    );
    addTearDown(container.dispose);
    final credentials = container.read(cloudflareCredentialsProvider);
    final key = cloudflareCredentialKey(
      _profile('saved').host,
      StreamingSoftware.obsStudio,
    );
    await credentials.save(key, 'test-client', 'test-secret');
    final settings = container.read(settingsProvider.notifier);
    await settings.saveProfile(_profile('saved'));
    await settings.addRecentDevice(_profile('recent'));
    expect(
      jsonEncode(storage.loadProfiles().map((p) => p.toJson()).toList()),
      isNot(contains('test-secret')),
    );
    await settings.deleteProfile('saved');
    expect(await credentials.read(key), _headers);
    await settings.clearRecentDevices();
    expect(await credentials.read(key), isEmpty);
    expect(storage.loadProfiles().single.host, '192.168.1.100');
  });

  test('credentials can be replaced and incomplete/header-injection values are rejected', () async {
    final credentials = CloudflareCredentialsService();
    await credentials.save('test', 'client', 'old');
    await credentials.save('test', 'client', 'new');
    expect((await credentials.read('test'))['CF-Access-Client-Secret'], 'new');
    await expectLater(
      credentials.save('test', 'client', ''),
      throwsFormatException,
    );
    await expectLater(
      credentials.save('test', 'client\r\nInjected: yes', 'secret'),
      throwsFormatException,
    );
    expect((await credentials.read('test'))['CF-Access-Client-Secret'], 'new');
  });

  test(
    'missing Access credentials report an error before connecting',
    () async {
      final storage = await StorageService.init();
      final container = ProviderContainer(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);
      await container
          .read(obsProvider.notifier)
          .connect(host: 'wss://obs.example.com', port: 443, password: '');
      expect(container.read(obsProvider).status, ObsConnectionStatus.error);
      expect(
        container.read(obsProvider).errorMessage,
        contains('Access credentials'),
      );
      expect(storage.loadRecentDevices(), isEmpty);
    },
  );

  test(
    'OBS automatic reconnect retains the secure endpoint and Access headers',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final received = <Map<String, String?>>[];
      final sockets = <WebSocket>[];
      final clients = <_LoopbackClient>[];
      final closingSockets = <WebSocket>{};
      server.listen((request) async {
        received.add({
          for (final name in _headers.keys) name: request.headers.value(name),
        });
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.add(
          jsonEncode({
            'op': 0,
            'd': {'rpcVersion': 1},
          }),
        );
        socket.listen((raw) {
          if (closingSockets.contains(socket) ||
              socket.readyState != WebSocket.open) {
            return;
          }
          final message = jsonDecode(raw as String) as Map;
          if (message['op'] == 1) {
            socket.add(jsonEncode({'op': 2, 'd': {}}));
          } else if (message['op'] == 6) {
            final data = message['d'] as Map;
            socket.add(
              jsonEncode({
                'op': 7,
                'd': {
                  'requestId': data['requestId'],
                  'requestStatus': {'result': false},
                },
              }),
            );
          }
        });
      });
      final service = ObsWebSocketService();
      final first = Completer<void>();
      final reconnected = Completer<void>();
      service.onStatusChanged = (status, _) {
        if (status != ObsConnectionStatus.connected) return;
        if (!first.isCompleted) {
          first.complete();
        } else if (!reconnected.isCompleted) {
          reconnected.complete();
        }
      };
      addTearDown(() async {
        closingSockets.addAll(sockets);
        service.disconnect(notify: false);
        for (final socket in sockets) {
          await socket.close();
        }
        await server.close(force: true);
      });
      await HttpOverrides.runZoned(
        () async {
          await service.connect(
            host: 'wss://obs.example.com',
            port: 443,
            password: '',
            accessHeaders: _headers,
          );
          await first.future.timeout(const Duration(seconds: 3));
          closingSockets.add(sockets.first);
          await sockets.first.close();
          await reconnected.future.timeout(const Duration(seconds: 6));
        },
        createHttpClient: (_) {
          final client = _LoopbackClient(server.port);
          clients.add(client);
          return client;
        },
      );
      expect(received, [_headers, _headers]);
      expect(
        clients
            .expand((client) => client.uris)
            .every(
              (uri) =>
                  uri.scheme == 'https' &&
                  uri.host == 'obs.example.com' &&
                  uri.port == 443,
            ),
        isTrue,
      );
    },
  );

  test(
    'OBS rejects redirect responses without sending secrets to the target',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final paths = <String>[];
      server.listen((request) async {
        paths.add(request.uri.path);
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          'location',
          'http://127.0.0.1:${server.port}/stolen',
        );
        await request.response.close();
      });
      final service = ObsWebSocketService()..autoReconnect = false;
      final failed = Completer<String?>();
      service.onStatusChanged = (status, error) {
        if (status == ObsConnectionStatus.error && !failed.isCompleted) {
          failed.complete(error);
        }
      };
      addTearDown(() async {
        service.disconnect(notify: false);
        await server.close(force: true);
      });
      await service.connect(
        host: 'wss://obs.example.com',
        port: 443,
        password: '',
        accessHeaders: _headers,
        httpClient: _LoopbackClient(server.port),
      );
      expect(
        await failed.future.timeout(const Duration(seconds: 3)),
        contains('Access credentials'),
      );
      expect(paths, ['/']);
    },
  );

  test(
    'vMix authenticates status and commands and refuses redirected requests',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Uri>[];
      final received = <Map<String, String?>>[];
      var reject = false;
      server.listen((request) async {
        requests.add(request.uri);
        received.add({
          for (final name in _headers.keys) name: request.headers.value(name),
        });
        if (reject) {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            'location',
            'http://127.0.0.1:${server.port}/stolen',
          );
        } else {
          request.response.write(
            '<vmix><inputs></inputs><active>1</active><preview>2</preview></vmix>',
          );
        }
        await request.response.close();
      });
      final service = VmixHttpService()..autoReconnect = false;
      addTearDown(() async {
        service.disconnect(notify: false);
        await server.close(force: true);
      });
      final client = _LoopbackClient(server.port);
      await service.connect(
        host: 'https://vmix.example.com',
        port: 443,
        accessHeaders: _headers,
        httpClient: client,
      );
      expect(service.status, ObsConnectionStatus.connected);
      expect(service.userExplicitlyDisconnected, isFalse);
      await service.setCurrentProgramScene('Camera');
      expect(
        requests.any((uri) => uri.queryParameters['Function'] == 'CutDirect'),
        isTrue,
      );
      expect(
        received.every(
          (headers) => headers['CF-Access-Client-Secret'] == 'test-secret',
        ),
        isTrue,
      );
      expect(
        client.uris.every(
          (uri) => uri.scheme == 'https' && uri.path == '/api/',
        ),
        isTrue,
      );
      service.disconnect(notify: false);
      reject = true;
      await service.connect(
        host: 'https://vmix.example.com',
        port: 443,
        accessHeaders: _headers,
        httpClient: _LoopbackClient(server.port),
      );
      expect(service.status, ObsConnectionStatus.error);
      expect(requests.any((uri) => uri.path == '/stolen'), isFalse);
    },
  );

  test(
    'vMix reports denied credentials, unavailable origins, and unexpected HTML',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var status = 401;
      server.listen((request) async {
        request.response.statusCode = status;
        request.response.write('<html>Access login</html>');
        await request.response.close();
      });
      final service = VmixHttpService()..autoReconnect = false;
      String? error;
      service.onStatusChanged = (_, message) => error = message;
      addTearDown(() async {
        service.disconnect(notify: false);
        await server.close(force: true);
      });
      for (final response in {
        401: 'Access rejected',
        403: 'Access rejected',
        502: 'Tunnel',
        200: 'Unexpected server response',
      }.entries) {
        status = response.key;
        await service.connect(
          host: 'https://vmix.example.com',
          port: 443,
          accessHeaders: _headers,
          httpClient: _LoopbackClient(server.port),
        );
        expect(service.status, ObsConnectionStatus.error);
        expect(error, contains(response.value));
      }
    },
  );

  testWidgets(
    'scanned OBS remote URLs select OBS and hide LAN discovery even with an active vMix profile',
    (tester) async {
      final storage = await StorageService.init();
      await storage.saveProfiles([
        _profile('vmix').copyWith(
          host: '192.168.1.100',
          port: 8088,
          software: StreamingSoftware.vmix,
        ),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: QuickConnectSheet(
                initialConnection: ObsQrParser.parse('wss://obs.example.com'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Server URL'),
      );
      expect(field.decoration!.hintText, 'wss://studio.example.com');
      expect(find.text('Local Network Discovery'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Cloudflare fields show credential errors and save a secure URL',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey<ConnectionFieldsState>();
      final host = TextEditingController();
      final port = TextEditingController();
      addTearDown(host.dispose);
      addTearDown(port.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConnectionFields(
                  key: key,
                  hostController: host,
                  portController: port,
                  software: StreamingSoftware.obsStudio,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Cloudflare'));
      await tester.pumpAndSettle();
      host.text = 'wss://obs.example.com';
      expect(await key.currentState!.validateAndSave(), isFalse);
      await tester.pump();
      expect(
        find.textContaining('Enter Cloudflare Access credentials'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Access Client ID'),
        'test-client',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Access Client Secret'),
        'test-secret',
      );
      expect(await key.currentState!.validateAndSave(), isTrue);
      expect(port.text, '443');
      expect(host.text, 'wss://obs.example.com:443');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );
}
