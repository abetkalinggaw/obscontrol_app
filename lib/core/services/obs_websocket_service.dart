import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/io.dart';

import '../../models/connection_state.dart';
import '../../models/obs_audio_source.dart';
import '../../models/obs_scene.dart';
import '../../models/obs_stats.dart';
import '../utils/upload_traffic_tracker.dart';
import 'broadcast_service.dart';
import 'cloudflare_credentials_service.dart';
import 'no_redirect_http_client.dart';

class ObsWebSocketService implements BroadcastService {
  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _pingTimer;
  Timer? _statsTimer;
  int _statsSession = 0;
  bool _isPollingStats = false;
  final _uploadClock = Stopwatch()..start();
  final _uploadTraffic = UploadTrafficTracker();
  Timer? _previewLoopTimer;
  Timer? _connectionTimeoutTimer;

  bool _isFetchingPreviews = false;
  bool _pendingImmediatePreview = false;
  int _backgroundSceneOffset = 0;

  ObsConnectionStatus _status = ObsConnectionStatus.disconnected;
  @override
  ObsConnectionStatus get status => _status;

  final Map<String, Completer<Map<String, dynamic>>> _pendingRequests = {};
  int _requestIdCounter = 0;

  // Listeners
  @override
  StatusCallback? onStatusChanged;
  @override
  StatsCallback? onStatsUpdated;
  @override
  ScenesCallback? onScenesUpdated;
  @override
  AudioSourcesCallback? onAudioSourcesUpdated;
  @override
  ThumbnailsCallback? onThumbnailsUpdated;

  // Cached state
  ObsStats _currentStats = const ObsStats();
  List<ObsScene> _currentScenes = [];
  List<ObsAudioSource> _currentAudioSources = [];

  // Fallback / Auto-reconnect
  String? _lastHost;
  int? _lastPort;
  String? _lastPassword;
  Map<String, String> _accessHeaders = const {};
  HttpClient? _socketClient;
  bool _userExplicitlyDisconnected = false;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool autoReconnect = true;

  String? get lastHost => _lastHost;
  int? get lastPort => _lastPort;
  String? get lastPassword => _lastPassword;
  bool get userExplicitlyDisconnected => _userExplicitlyDisconnected;

  // -------------------------------------------------------------
  // Connect to Real OBS Studio / Streamlabs (v5)
  // -------------------------------------------------------------
  @override
  Future<void> connect({
    required String host,
    required int port,
    required String password,
    Map<String, String> accessHeaders = const {},
    HttpClient? httpClient,
  }) async {
    _userExplicitlyDisconnected = false;
    _reconnectTimer?.cancel();
    _disconnectInternal();
    _lastHost = host;
    _lastPort = port;
    _lastPassword = password;
    _accessHeaders = Map.of(accessHeaders);

    _updateStatus(ObsConnectionStatus.connecting);

    try {
      final uri = connectionUri(host, port, StreamingSoftware.obsStudio);
      validateAccessHeaders(uri, accessHeaders, password: password);
      if (uri.scheme == 'wss') {
        _socketClient = NoRedirectHttpClient(httpClient);
        _channel = IOWebSocketChannel.connect(
          uri,
          headers: accessHeaders,
          customClient: _socketClient,
          connectTimeout: const Duration(seconds: 6),
        );
      } else {
        _channel = WebSocketChannel.connect(uri);
      }
      // Observe readiness errors as well as stream errors on failed handshakes.
      unawaited(_channel!.ready.catchError((Object _) {}));

      // Listen to raw messages
      _subscription = _channel!.stream.listen(
        (data) => _handleIncomingMessage(data, password),
        onError: (err) {
          _updateStatus(
            ObsConnectionStatus.error,
            error: _connectionError(err),
          );
          _scheduleReconnect();
        },
        onDone: () {
          debugPrint('OBS WebSocket connection closed');
          if (_channel?.closeCode == 4009) {
            _updateStatus(
              ObsConnectionStatus.error,
              error: 'OBS authentication failed. Check the OBS WebSocket password.',
            );
          } else if (_status != ObsConnectionStatus.disconnected &&
              _status != ObsConnectionStatus.error) {
            _updateStatus(ObsConnectionStatus.disconnected);
          }
          _scheduleReconnect();
        },
        cancelOnError: true,
      );

      // Timeout if no Hello received within 6 seconds
      _connectionTimeoutTimer?.cancel();
      _connectionTimeoutTimer = Timer(const Duration(seconds: 6), () {
        if (_status == ObsConnectionStatus.connecting) {
          _updateStatus(
            ObsConnectionStatus.error,
            error: 'Connection timed out. Check IP and port.',
          );
          _disconnectInternal();
          _scheduleReconnect();
        }
      });
    } catch (e) {
      _updateStatus(ObsConnectionStatus.error, error: _connectionError(e));
      _scheduleReconnect();
    }
  }

  String _connectionError(Object error) {
    if (error is FormatException) return error.message;
    if (isQuickTunnelUri(Uri.tryParse(_lastHost ?? '') ?? Uri())) {
      return 'Cannot connect through the Quick Tunnel. Check OBS and cloudflared, update the URL if restarted, and use OBS password authentication instead of browser email login.';
    }
    final cause = error is WebSocketChannelException ? error.inner : error;
    if (cause is WebSocketException) {
      final status = cause.httpStatusCode;
      if (status == 401 ||
          status == 403 ||
          (status != null && status >= 300 && status < 400)) {
        return 'Access rejected. Check Cloudflare Access credentials and the Service Auth policy.';
      }
      if (status != null && status >= 500) {
        return 'Tunnel or OBS unavailable. Check cloudflared and OBS on the computer.';
      }
    }
    if (isCloudflareHost(_lastHost ?? '')) {
      return 'Remote connection failed. Check Access credentials, the tunnel, and that OBS is running.';
    }
    return 'Connection failed. Check the host, port, and that OBS is running.';
  }

  void _handleIncomingMessage(dynamic raw, String password) {
    try {
      final json = jsonDecode(raw as String) as Map<String, dynamic>;
      final op = json['op'] as int?;
      final d = json['d'] as Map<String, dynamic>? ?? {};

      switch (op) {
        case 0: // Hello
          _handleHello(d, password);
          break;
        case 2: // Identified
          _handleIdentified(d);
          break;
        case 5: // Event
          _handleEvent(d);
          break;
        case 7: // RequestResponse
        case 9: // RequestBatchResponse
          _handleRequestResponse(d);
          break;
        default:
          break;
      }
    } catch (e) {
      debugPrint('Error parsing OBS message: $e');
    }
  }

  void _handleHello(Map<String, dynamic> data, String password) {
    final auth = data['authentication'] as Map<String, dynamic>?;
    if (isQuickTunnelUri(Uri.tryParse(_lastHost ?? '') ?? Uri()) &&
        auth == null) {
      _updateStatus(
        ObsConnectionStatus.error,
        error: 'Enable WebSocket authentication in OBS, then reconnect to the Quick Tunnel.',
      );
      _disconnectInternal();
      return;
    }
    String? authString;

    if (auth != null) {
      final challenge = auth['challenge'] as String;
      final salt = auth['salt'] as String;

      // OBS v5 auth formula:
      // secret = base64(sha256(password + salt))
      // auth = base64(sha256(secret + challenge))
      final secretBytes = sha256.convert(utf8.encode(password + salt)).bytes;
      final secretBase64 = base64Encode(secretBytes);
      final authBytes = sha256
          .convert(utf8.encode(secretBase64 + challenge))
          .bytes;
      authString = base64Encode(authBytes);
    }

    // Send Opcode 1: Identify
    // Event subscriptions: 2047 (All events) | (1 << 16) (InputVolumeMeters)
    final identifyData = <String, dynamic>{
      'rpcVersion': 1,
      'eventSubscriptions': 2047 | (1 << 16),
    };
    if (authString != null) {
      identifyData['authentication'] = authString;
    }

    final identifyMsg = {'op': 1, 'd': identifyData};

    _sendRaw(identifyMsg);
  }

  void _handleIdentified(Map<String, dynamic> data) async {
    _connectionTimeoutTimer?.cancel();
    _reconnectAttempts = 0;
    _reconnectTimer?.cancel();
    _updateStatus(ObsConnectionStatus.connected);

    // Initial State Fetch
    final session = _statsSession;
    await _fetchInitialState();
    if (session != _statsSession || _status != ObsConnectionStatus.connected) {
      return;
    }

    // Start periodic telemetry poll (stats & duration)
    _startStatsPolling();

    // Start thumbnail polling for scene previews
    _startThumbnailPolling();
  }

  void _handleEvent(Map<String, dynamic> data) {
    final eventType = data['eventType'] as String? ?? '';
    final eventData = data['eventData'] as Map<String, dynamic>? ?? {};

    switch (eventType) {
      case 'CurrentProgramSceneChanged':
        final sceneName = eventData['sceneName'] as String? ?? '';
        _currentStats = _currentStats.copyWith(currentProgramScene: sceneName);
        _markScenesActive(program: sceneName);
        onStatsUpdated?.call(_currentStats);
        _fetchRealtimeMultiviewPreviews(immediate: true);
        _fetchAudioInputs();
        break;

      case 'CurrentPreviewSceneChanged':
        final sceneName = eventData['sceneName'] as String? ?? '';
        _currentStats = _currentStats.copyWith(currentPreviewScene: sceneName);
        _markScenesActive(preview: sceneName);
        onStatsUpdated?.call(_currentStats);
        _fetchRealtimeMultiviewPreviews(immediate: true);
        if (_currentStats.studioModeEnabled) {
          _fetchAudioInputs();
        }
        break;

      case 'SceneTransitionStarted':
        _fetchRealtimeMultiviewPreviews(immediate: true);
        break;

      case 'SceneTransitionEnded':
        _fetchRealtimeMultiviewPreviews(immediate: true);
        _fetchAudioInputs();
        break;

      case 'StreamStateChanged':
        if (eventData['outputActive'] is! bool) break;
        final active = eventData['outputActive'] as bool? ?? false;
        if (active != _currentStats.isStreaming) {
          _uploadTraffic.reset();
        }
        _currentStats = _currentStats.copyWith(
          uploadBytesPerSecond: 0,
          networkDropping: false,
          hasUploadSample: !active,
          isStreaming: active,
          streamTimecodeSeconds: active
              ? _currentStats.streamTimecodeSeconds
              : 0,
        );
        onStatsUpdated?.call(_currentStats);
        break;

      case 'RecordStateChanged':
        if (eventData['outputActive'] is! bool) break;
        final active = eventData['outputActive'] as bool? ?? false;
        final paused = eventData['outputPaused'] as bool? ?? false;
        _currentStats = _currentStats.copyWith(
          isRecording: active,
          isRecordingPaused: paused,
          recordTimecodeSeconds: active
              ? _currentStats.recordTimecodeSeconds
              : 0,
        );
        onStatsUpdated?.call(_currentStats);
        break;

      case 'ReplayBufferStateChanged':
        final active = eventData['outputActive'] as bool? ?? false;
        _currentStats = _currentStats.copyWith(isReplayBufferActive: active);
        onStatsUpdated?.call(_currentStats);
        break;

      case 'StudioModeStateChanged':
        final enabled = eventData['studioModeEnabled'] as bool? ?? false;
        _currentStats = _currentStats.copyWith(studioModeEnabled: enabled);
        if (enabled) {
          _fetchCurrentPreviewScene();
        }
        onStatsUpdated?.call(_currentStats);
        _fetchRealtimeMultiviewPreviews(immediate: true);
        break;

      case 'InputVolumeChanged':
        final inputName = eventData['inputName'] as String? ?? '';
        final volMul = (eventData['inputVolumeMul'] as num?)?.toDouble() ?? 1.0;
        final volDb = (eventData['inputVolumeDb'] as num?)?.toDouble() ?? 0.0;
        _updateAudioSource(inputName, volumeMul: volMul, volumeDb: volDb);
        break;

      case 'InputMuteStateChanged':
        final inputName = eventData['inputName'] as String? ?? '';
        final muted = eventData['inputMuted'] as bool? ?? false;
        _updateAudioSource(inputName, muted: muted);
        break;

      case 'InputVolumeMeters':
        final inputs = eventData['inputs'] as List? ?? [];
        for (final item in inputs) {
          if (item is Map) {
            final name = item['inputName'] as String? ?? '';
            final levels = item['inputLevelsMul'] as List? ?? [];
            if (levels.isNotEmpty) {
              // OBS WebSocket v5: inputLevelsMul[ch] = [magnitude, peak, input_peak]
              // Use index 1 (peak) — matches what OBS Studio VU meter displays.
              // Convert linear multiplier → dB → 0-1 fraction (same -60..0 dB range as scale).
              final left = _mulToDisplayFrac(
                (levels[0] is List && (levels[0] as List).length > 1)
                    ? ((levels[0] as List)[1] as num).toDouble()
                    : (levels[0] is List && (levels[0] as List).isNotEmpty)
                    ? ((levels[0] as List)[0] as num).toDouble()
                    : 0.0,
              );
              final right =
                  (levels.length > 1 &&
                      levels[1] is List &&
                      (levels[1] as List).isNotEmpty)
                  ? _mulToDisplayFrac(
                      ((levels[1] as List).length > 1)
                          ? ((levels[1] as List)[1] as num).toDouble()
                          : ((levels[1] as List)[0] as num).toDouble(),
                    )
                  : left;
              _updateAudioSource(name, leftLevel: left, rightLevel: right);
            }
          }
        }
        break;

      case 'SceneListChanged':
        _fetchScenes().then(
          (_) => _fetchRealtimeMultiviewPreviews(immediate: true),
        );
        break;

      case 'InputCreated':
      case 'InputRemoved':
      case 'InputNameChanged':
      case 'SceneItemCreated':
      case 'SceneItemRemoved':
      case 'SceneItemEnableStateChanged':
        _fetchAudioInputs();
        break;
    }
  }

  void _handleRequestResponse(Map<String, dynamic> data) {
    final requestId = data['requestId'] as String?;
    if (requestId != null && _pendingRequests.containsKey(requestId)) {
      final completer = _pendingRequests.remove(requestId);
      completer?.complete(data);
    }
  }

  Future<Map<String, dynamic>> sendRequest(
    String requestType, [
    Map<String, dynamic>? requestData,
  ]) {
    final completer = Completer<Map<String, dynamic>>();
    final reqId = 'req_${++_requestIdCounter}';
    _pendingRequests[reqId] = completer;

    final reqPayload = <String, dynamic>{
      'requestType': requestType,
      'requestId': reqId,
    };
    if (requestData != null) {
      reqPayload['requestData'] = requestData;
    }

    final msg = {'op': 6, 'd': reqPayload};

    _sendRaw(msg);

    return completer.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () {
        _pendingRequests.remove(reqId);
        return {
          'requestStatus': {'result': false, 'comment': 'Timed out'},
        };
      },
    );
  }

  /// Sends a RequestBatch (op 8). Requests execute serially on OBS's side
  /// without network round-trips in between.
  Future<Map<String, dynamic>> sendBatch(List<Map<String, dynamic>> requests) {
    final completer = Completer<Map<String, dynamic>>();
    final reqId = 'batch_${++_requestIdCounter}';
    _pendingRequests[reqId] = completer;
    _sendRaw({
      'op': 8,
      'd': {'requestId': reqId, 'executionType': 0, 'requests': requests},
    });
    return completer.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () {
        _pendingRequests.remove(reqId);
        return {'results': []};
      },
    );
  }

  void _sendRaw(Map<String, dynamic> json) {
    try {
      _channel?.sink.add(jsonEncode(json));
    } catch (e) {
      debugPrint('Error sending OBS packet: $e');
    }
  }

  // -------------------------------------------------------------
  // Data Fetching
  // -------------------------------------------------------------
  Future<void> refreshScenes() async {
    if (_status != ObsConnectionStatus.connected) return;
    await Future.wait([_fetchScenes(), _fetchStudioMode()]);
    _fetchRealtimeMultiviewPreviews(immediate: true);
  }

  Future<void> _fetchInitialState() async {
    await Future.wait([
      _fetchScenes(),
      _fetchAudioInputs(),
      _pollTelemetry(),
      _fetchVersion(),
      _fetchStudioMode(),
    ]);
  }

  Future<void> _fetchStudioMode() async {
    final session = _statsSession;
    try {
      final resp = await sendRequest('GetStudioModeEnabled');
      final d = _responseData(resp);
      if (session == _statsSession &&
          d != null &&
          d['studioModeEnabled'] is bool) {
        final enabled = d['studioModeEnabled'] as bool? ?? false;
        _currentStats = _currentStats.copyWith(studioModeEnabled: enabled);
        if (enabled) {
          await _fetchCurrentPreviewScene();
        }
        if (session == _statsSession &&
            _status == ObsConnectionStatus.connected) {
          onStatsUpdated?.call(_currentStats);
        }
      }
    } catch (e) {
      debugPrint('Error fetching studio mode: $e');
    }
  }

  Future<void> _fetchCurrentPreviewScene() async {
    try {
      final session = _statsSession;
      final resp = await sendRequest('GetCurrentPreviewScene');
      if (session != _statsSession ||
          _status != ObsConnectionStatus.connected) {
        return;
      }
      final d = resp['responseData'] as Map<String, dynamic>?;
      if (d != null) {
        final previewName = d['currentPreviewSceneName'] as String? ?? '';
        if (previewName.isNotEmpty) {
          _currentStats = _currentStats.copyWith(
            currentPreviewScene: previewName,
          );
          _markScenesActive(preview: previewName);
          onStatsUpdated?.call(_currentStats);
        }
      }
    } catch (e) {
      debugPrint('Error fetching current preview scene: $e');
    }
  }

  Future<void> _fetchScenes() async {
    final session = _statsSession;
    final resp = await sendRequest('GetSceneList');
    if (session != _statsSession || _status != ObsConnectionStatus.connected) {
      return;
    }
    final d = resp['responseData'] as Map<String, dynamic>?;
    if (d != null) {
      final currentProg = d['currentProgramSceneName'] as String? ?? '';
      final currentPrev = d['currentPreviewSceneName'] as String? ?? '';
      final rawScenes = d['scenes'] as List? ?? [];

      _currentScenes = rawScenes.map((s) {
        final name = s['sceneName'] as String;
        final idx = s['sceneIndex'] as int? ?? 0;
        return ObsScene(
          name: name,
          sceneIndex: idx,
          isProgram: name == currentProg,
          isPreview: name == currentPrev,
        );
      }).toList();

      _currentStats = _currentStats.copyWith(
        currentProgramScene: currentProg,
        currentPreviewScene: currentPrev,
      );

      onScenesUpdated?.call(_currentScenes, currentProg, currentPrev);
      onStatsUpdated?.call(_currentStats);
    }
  }

  Future<void> _fetchAudioInputs() async {
    final session = _statsSession;
    try {
      // 1. Query Special / Global Inputs from OBS (Desktop Audio 1-2, Mic/Aux 1-4)
      final specialResp = await sendRequest('GetSpecialInputs');
      final specialData =
          specialResp['responseData'] as Map<String, dynamic>? ?? {};
      final specialInputNames = <String>[];
      for (final key in [
        'desktop1',
        'desktop2',
        'mic1',
        'mic2',
        'mic3',
        'mic4',
      ]) {
        final val = specialData[key] as String?;
        if (val != null && val.isNotEmpty && !specialInputNames.contains(val)) {
          specialInputNames.add(val);
        }
      }

      // 2. Query scene items for active Program scene (and Preview if in Studio Mode)
      final activeSceneAudioNames = <String>{};
      final activeScenesToQuery = <String>{};
      if (_currentStats.currentProgramScene.isNotEmpty) {
        activeScenesToQuery.add(_currentStats.currentProgramScene);
      }
      if (_currentStats.studioModeEnabled &&
          _currentStats.currentPreviewScene.isNotEmpty) {
        activeScenesToQuery.add(_currentStats.currentPreviewScene);
      }

      for (final sceneName in activeScenesToQuery) {
        try {
          final itemsResp = await sendRequest('GetSceneItemList', {
            'sceneName': sceneName,
          });
          final items =
              (itemsResp['responseData']?['sceneItems'] as List?) ?? [];
          for (final item in items) {
            if (item is Map) {
              final sName = item['sourceName'] as String?;
              if (sName != null && sName.isNotEmpty) {
                activeSceneAudioNames.add(sName);
              }
            }
          }
        } catch (_) {}
      }

      // 3. Query all inputs from OBS
      final resp = await sendRequest('GetInputList');
      final d = resp['responseData'] as Map<String, dynamic>?;
      if (d == null) return;

      final rawInputs = d['inputs'] as List? ?? [];
      final Map<String, Map<String, dynamic>> rawInputMap = {};
      for (final inp in rawInputs) {
        if (inp is Map) {
          final name = inp['inputName'] as String?;
          if (name != null) {
            rawInputMap[name] = Map<String, dynamic>.from(inp);
          }
        }
      }

      // 4. Candidate names that belong to the OBS Audio Mixer:
      // Global Audio Devices + Sources in current active Program / Preview scene(s)
      final Set<String> candidateNames = {};
      if (specialInputNames.isNotEmpty || activeSceneAudioNames.isNotEmpty) {
        candidateNames.addAll(specialInputNames);
        candidateNames.addAll(activeSceneAudioNames);
      } else {
        candidateNames.addAll(rawInputMap.keys);
      }

      // 5. Query volume and mute ONLY for candidates that actually exist in rawInputs
      final List<ObsAudioSource> verifiedSources = [];

      await Future.wait(
        candidateNames.map((name) async {
          final inpInfo = rawInputMap[name];
          if (inpInfo == null) return;
          final kind = (inpInfo['inputKind'] as String?) ?? '';

          try {
            final volResp = await sendRequest('GetInputVolume', {
              'inputName': name,
            });
            final volData = volResp['responseData'] as Map<String, dynamic>?;

            // CRITICAL: If volData is null or inputVolumeMul is null, OBS says this source has NO audio!
            // Filter it out so non-audio sources (images, text, color, non-audio video) never appear in the mixer.
            if (volData == null || volData['inputVolumeMul'] == null) {
              return;
            }

            final volMul =
                (volData['inputVolumeMul'] as num?)?.toDouble() ?? 1.0;
            final volDb = (volData['inputVolumeDb'] as num?)?.toDouble() ?? 0.0;

            final muteResp = await sendRequest('GetInputMute', {
              'inputName': name,
            });
            final muteData = muteResp['responseData'] as Map<String, dynamic>?;
            final isMuted = muteData?['inputMuted'] as bool? ?? false;

            // Preserve existing live VU meter levels if already cached
            final existing = _currentAudioSources.firstWhere(
              (s) => s.name == name,
              orElse: () => ObsAudioSource(name: name),
            );

            verifiedSources.add(
              ObsAudioSource(
                name: name,
                inputKind: kind,
                volumeMul: volMul,
                volumeDb: volDb,
                muted: isMuted,
                leftLevel: existing.leftLevel,
                rightLevel: existing.rightLevel,
                peakHold: existing.peakHold,
              ),
            );
          } catch (_) {}
        }),
      );

      // 6. Sort channels identically to OBS Studio Audio Mixer:
      // Special/Global audio devices first (in specialInputNames order),
      // then active scene audio sources.
      verifiedSources.sort((a, b) {
        final aSpecialIdx = specialInputNames.indexOf(a.name);
        final bSpecialIdx = specialInputNames.indexOf(b.name);

        if (aSpecialIdx != -1 && bSpecialIdx != -1) {
          return aSpecialIdx.compareTo(bSpecialIdx);
        }
        if (aSpecialIdx != -1) return -1;
        if (bSpecialIdx != -1) return 1;

        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

      if (session != _statsSession ||
          _status != ObsConnectionStatus.connected) {
        return;
      }
      _currentAudioSources = verifiedSources;
      onAudioSourcesUpdated?.call(_currentAudioSources);
    } catch (e) {
      debugPrint('Error fetching audio inputs: $e');
    }
  }

  Map<String, dynamic>? _responseData(Map<String, dynamic> response) {
    if ((response['requestStatus'] as Map?)?['result'] != true) return null;
    return response['responseData'] as Map<String, dynamic>?;
  }

  Future<void> _fetchVersion() async {
    final session = _statsSession;
    final data = _responseData(await sendRequest('GetVersion'));
    if (data == null ||
        session != _statsSession ||
        _status != ObsConnectionStatus.connected) {
      return;
    }
    _currentStats = _currentStats.copyWith(
      obsVersion: data['obsVersion'] as String?,
      obsWebSocketVersion: data['obsWebSocketVersion'] as String?,
      enginePlatform: data['platformDescription'] as String?,
    );
    onStatsUpdated?.call(_currentStats);
  }

  Future<void> _fetchVideoSettings() async {
    final session = _statsSession;
    final data = _responseData(await sendRequest('GetVideoSettings'));
    if (data == null ||
        session != _statsSession ||
        _status != ObsConnectionStatus.connected) {
      return;
    }
    _currentStats = _currentStats.copyWith(
      baseWidth: (data['baseWidth'] as num?)?.toInt(),
      baseHeight: (data['baseHeight'] as num?)?.toInt(),
      outputWidth: (data['outputWidth'] as num?)?.toInt(),
      outputHeight: (data['outputHeight'] as num?)?.toInt(),
      fpsNumerator: (data['fpsNumerator'] as num?)?.toInt(),
      fpsDenominator: (data['fpsDenominator'] as num?)?.toInt(),
    );
    onStatsUpdated?.call(_currentStats);
  }

  Future<void> _fetchStats() async {
    final session = _statsSession;
    final d = _responseData(await sendRequest('GetStats'));
    if (d == null ||
        session != _statsSession ||
        _status != ObsConnectionStatus.connected) {
      return;
    }
    _currentStats = _currentStats.copyWith(
      activeFps: (d['activeFps'] as num?)?.toDouble(),
      cpuUsage: (d['cpuUsage'] as num?)?.toDouble(),
      memoryUsage: (d['memoryUsage'] as num?)?.toDouble(),
      averageFrameTimeMs: (d['averageFrameRenderTime'] as num?)?.toDouble(),
      renderSkippedFrames: (d['renderSkippedFrames'] as num?)?.toInt(),
      renderTotalFrames: (d['renderTotalFrames'] as num?)?.toInt(),
      outputSkippedFrames: (d['outputSkippedFrames'] as num?)?.toInt(),
      outputTotalFrames: (d['outputTotalFrames'] as num?)?.toInt(),
    );
    onStatsUpdated?.call(_currentStats);
  }

  Future<void> _fetchStreamAndRecordStatus() async {
    final session = _statsSession;
    final sd = _responseData(await sendRequest('GetStreamStatus'));
    if (session != _statsSession || _status != ObsConnectionStatus.connected) {
      return;
    }
    if (sd != null && sd['outputActive'] is bool) {
      final active = sd['outputActive'] as bool? ?? false;
      final duration = (sd['outputDuration'] as num?)?.toInt();
      final dropped = (sd['outputSkippedFrames'] as num?)?.toInt();
      final bytes = (sd['outputBytes'] as num?)?.toInt();
      int? uploadRate;
      if (active && bytes != null) {
        uploadRate = _uploadTraffic.sample(
          bytes,
          _uploadClock.elapsedMilliseconds,
        );
      } else {
        _uploadTraffic.reset();
        if (!active) uploadRate = 0;
      }
      _currentStats = _currentStats.copyWith(
        isStreaming: active,
        streamTimecodeSeconds: (duration ?? 0) ~/ 1000,
        uploadBytesPerSecond: uploadRate ?? 0,
        uploadedBytes: bytes != null && bytes >= 0 ? bytes : null,
        hasUploadSample: uploadRate != null,
        networkDropping:
            active &&
            _currentStats.isStreaming &&
            dropped != null &&
            dropped > (_currentStats.droppedFrames ?? dropped),
        droppedFrames: dropped,
        totalStreamFrames: (sd['outputTotalFrames'] as num?)?.toInt(),
      );
    } else {
      _uploadTraffic.reset();
      _currentStats = _currentStats.copyWith(
        streamKnown: false,
        hasUploadSample: false,
        uploadBytesPerSecond: 0,
      );
    }
    onStatsUpdated?.call(_currentStats);
    final rd = _responseData(await sendRequest('GetRecordStatus'));
    if (session != _statsSession || _status != ObsConnectionStatus.connected) {
      return;
    }
    if (rd != null && rd['outputActive'] is bool) {
      _currentStats = _currentStats.copyWith(
        isRecording: rd['outputActive'] as bool? ?? false,
        isRecordingPaused: rd['outputPaused'] as bool? ?? false,
        recordTimecodeSeconds:
            ((rd['outputDuration'] as num?)?.toInt() ?? 0) ~/ 1000,
      );
    } else {
      _currentStats = _currentStats.copyWith(recordKnown: false);
    }
    onStatsUpdated?.call(_currentStats);
  }

  Future<void> _pollTelemetry() async {
    if (_isPollingStats || _status != ObsConnectionStatus.connected) return;
    final session = _statsSession;
    _isPollingStats = true;
    try {
      await Future.wait([
        _fetchStats(),
        _fetchVideoSettings(),
        _fetchStreamAndRecordStatus(),
      ]);
    } catch (e) {
      debugPrint('Error polling OBS telemetry: $e');
    } finally {
      if (session == _statsSession) _isPollingStats = false;
    }
  }

  void _startStatsPolling() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _pollTelemetry(),
    );
  }

  /// Starts adaptive high-cadence real-time preview streaming across ALL visible
  /// multiview scenes and active program/preview monitors simultaneously.
  void _startThumbnailPolling() {
    _previewLoopTimer?.cancel();
    _fetchRealtimeMultiviewPreviews(immediate: true);
  }

  /// Schedules the next real-time multiview preview capture.
  /// Uses an adaptive non-overlapping backpressure loop (~100ms gap) to guarantee
  /// fluid ~6-8 fps live preview across all multiview scenes with zero request pileup.
  void _scheduleNextPreviewFrame([int delayMs = 100]) {
    _previewLoopTimer?.cancel();
    if (_status != ObsConnectionStatus.connected) return;

    _previewLoopTimer = Timer(Duration(milliseconds: delayMs), () {
      if (_status == ObsConnectionStatus.connected) {
        _fetchRealtimeMultiviewPreviews();
      }
    });
  }

  /// Fetches real-time screenshots for ALL multiview scenes (all visible scenes in grid
  /// plus Program and Preview) concurrently using Future.wait.
  Future<void> _fetchRealtimeMultiviewPreviews({bool immediate = false}) async {
    if (_status != ObsConnectionStatus.connected || _currentScenes.isEmpty) {
      return;
    }

    if (_isFetchingPreviews) {
      if (immediate) {
        _pendingImmediatePreview = true;
      }
      return;
    }

    final session = _statsSession;
    _isFetchingPreviews = true;
    _previewLoopTimer?.cancel();

    try {
      final targets = <String>{};
      final program = _currentStats.currentProgramScene;
      final preview = _currentStats.currentPreviewScene;

      // 1. Always prioritize active Program & Preview scenes
      if (program.isNotEmpty) targets.add(program);
      if (_currentStats.studioModeEnabled && preview.isNotEmpty) {
        targets.add(preview);
      }

      // 2. Add all scenes displayed in the multiview wall (up to 8 scenes)
      for (final s in _currentScenes.take(8)) {
        targets.add(s.name);
      }

      // 3. If there are additional scenes beyond 8, include them in round-robin batches (up to 12 total targets)
      if (_currentScenes.length > 8) {
        final extraScenes = _currentScenes.skip(8).toList();
        if (extraScenes.isNotEmpty) {
          for (var i = 0; i < 4 && i < extraScenes.length; i++) {
            final idx = (_backgroundSceneOffset + i) % extraScenes.length;
            targets.add(extraScenes[idx].name);
          }
          _backgroundSceneOffset =
              (_backgroundSceneOffset + 4) % extraScenes.length;
        }
      }

      if (targets.isEmpty) return;

      final capturedAt = DateTime.now();
      final updatedMap = <String, String>{};
      bool anyUpdated = false;

      // Parallel batch screenshot fetch with optimized dimensions (280x158, quality 38)
      // for instant transmission, low latency, and fluid multi-tile live rendering.
      await Future.wait(
        targets.map((sceneName) async {
          try {
            final resp = await sendRequest('GetSourceScreenshot', {
              'sourceName': sceneName,
              'imageFormat': 'jpeg',
              'imageWidth': 280,
              'imageHeight': 158,
              'imageCompressionQuality': 38,
            });
            final d = resp['responseData'] as Map<String, dynamic>?;
            final imageData = d?['imageData'] as String?;
            if (imageData != null && imageData.isNotEmpty) {
              final base64Data = imageData.contains(',')
                  ? imageData.split(',').last
                  : imageData;
              updatedMap[sceneName] = base64Data;
              anyUpdated = true;
            }
          } catch (_) {}
        }),
      );

      if (session != _statsSession ||
          _status != ObsConnectionStatus.connected) {
        return;
      }
      if (anyUpdated && _currentScenes.isNotEmpty) {
        _currentScenes = _currentScenes.map((s) {
          if (updatedMap.containsKey(s.name)) {
            return s.copyWith(
              thumbnailBase64: updatedMap[s.name],
              capturedAt: capturedAt,
            );
          }
          return s;
        }).toList();
        onThumbnailsUpdated?.call(List.from(_currentScenes));
      }
    } finally {
      if (session == _statsSession) _isFetchingPreviews = false;

      if (session == _statsSession &&
          _status == ObsConnectionStatus.connected) {
        if (_pendingImmediatePreview) {
          _pendingImmediatePreview = false;
          _scheduleNextPreviewFrame(0);
        } else {
          _scheduleNextPreviewFrame(100);
        }
      }
    }
  }

  void _markScenesActive({String? program, String? preview}) {
    _currentScenes = _currentScenes.map((s) {
      return s.copyWith(
        isProgram: program != null ? s.name == program : s.isProgram,
        isPreview: preview != null ? s.name == preview : s.isPreview,
      );
    }).toList();
    onScenesUpdated?.call(
      _currentScenes,
      program ?? _currentStats.currentProgramScene,
      preview ?? _currentStats.currentPreviewScene,
    );
  }

  /// Converts an OBS linear volume multiplier (0.0–1.0+) to a 0.0–1.0 display
  /// fraction using the same dB scale OBS Studio uses in its audio mixer:
  ///   -60 dB (or silence) → 0.0 (bottom of meter)
  ///    0 dB               → 1.0 (top of meter)
  /// Uses a linear-in-dB mapping, which matches OBS's VU meter tick placement.
  double _mulToDisplayFrac(double mul) {
    if (mul <= 0.0) return 0.0;
    const double minDb = -60.0;
    const double maxDb = 0.0;
    final db = 20.0 * math.log(mul) / math.ln10; // 20 * log10(mul)
    final clamped = db.clamp(minDb, maxDb);
    return (clamped - minDb) / (maxDb - minDb);
  }

  void _updateAudioSource(
    String name, {
    double? volumeMul,
    double? volumeDb,
    bool? muted,
    double? leftLevel,
    double? rightLevel,
  }) {
    final idx = _currentAudioSources.indexWhere((s) => s.name == name);
    if (idx != -1) {
      final s = _currentAudioSources[idx];
      final newLeft = leftLevel ?? s.leftLevel;
      final newRight = rightLevel ?? s.rightLevel;
      final peak = math.max(newLeft, newRight);
      final newPeakHold = peak > s.peakHold
          ? peak
          : math.max(0.0, s.peakHold - 0.05);

      _currentAudioSources[idx] = s.copyWith(
        volumeMul: volumeMul ?? s.volumeMul,
        volumeDb: volumeDb ?? s.volumeDb,
        muted: muted ?? s.muted,
        leftLevel: newLeft,
        rightLevel: newRight,
        peakHold: newPeakHold,
      );
      onAudioSourcesUpdated?.call(List.from(_currentAudioSources));
    }
  }

  // -------------------------------------------------------------
  // Public OBS Operations
  // -------------------------------------------------------------
  Future<void> _command(String type, [Map<String, dynamic>? data]) async {
    if (_status != ObsConnectionStatus.connected) return;
    final session = _statsSession;
    final result = await sendRequest(type, data);
    if (session != _statsSession ||
        _status != ObsConnectionStatus.connected ||
        (result['requestStatus'] as Map?)?['result'] != true) {
      throw StateError('Command not confirmed');
    }
  }

  @override
  Future<void> setCurrentProgramScene(String sceneName) async {
    await _command('SetCurrentProgramScene', {'sceneName': sceneName});
    _fetchRealtimeMultiviewPreviews(immediate: true);
  }

  @override
  Future<void> setCurrentPreviewScene(String sceneName) async {
    await _command('SetCurrentPreviewScene', {'sceneName': sceneName});
    _fetchRealtimeMultiviewPreviews(immediate: true);
  }

  @override
  Future<void> triggerStudioTransition([String transitionName = 'Cut']) async {
    if (transitionName.isNotEmpty) {
      await _command('SetCurrentSceneTransition', {
        'transitionName': transitionName,
      });
    }
    await _command('TriggerStudioModeTransition');
    _fetchRealtimeMultiviewPreviews(immediate: true);
  }

  @override
  Future<void> fadeToBlack({
    required bool create,
    required int durationMs,
  }) async {
    final session = _statsSession;
    void checkSession() {
      if (session != _statsSession ||
          _status != ObsConnectionStatus.connected) {
        throw StateError('Studio disconnected');
      }
    }

    checkSession();
    const target = {'sceneName': 'Black'};
    if (create && !_currentScenes.any((scene) => scene.name == 'Black')) {
      await _command('CreateScene', target);
      checkSession();
      await _fetchScenes();
      checkSession();
    }
    // A scene named Black can contain real sources. Never put those on air.
    final items = _responseData(
      await sendRequest('GetSceneItemList', target),
    )?['sceneItems'];
    checkSession();
    if (items is! List) throw StateError('Cannot verify Black');
    if (items.isNotEmpty) throw const BlackSceneOccupied();
    await _command('SetCurrentSceneTransition', {'transitionName': 'Fade'});
    checkSession();
    await _command('SetCurrentSceneTransitionDuration', {
      'transitionDuration': durationMs,
    });
    checkSession();
    await setCurrentProgramScene('Black');
  }

  @override
  Future<void> setTransitionDuration(int durationMs) async {
    if (_status != ObsConnectionStatus.connected) return;
    try {
      await sendRequest('SetCurrentSceneTransitionDuration', {
        'transitionDuration': durationMs,
      });
    } catch (e) {
      debugPrint('Error setting transition duration: $e');
    }
  }

  Future<void>? _tbarPrepare;

  String? _tbarTransitionName;

  /// OBS rejects T-Bar input when the current transition is fixed (e.g. "Cut"),
  /// which is what the Cut button leaves selected. Switch to Fade in that case.
  Future<void> _ensureTBarCompatibleTransition() async {
    try {
      final res = await sendRequest('GetCurrentSceneTransition');
      final data = res['responseData'] as Map<String, dynamic>? ?? res;
      final fixed = data['transitionFixed'] as bool? ?? false;
      final name = data['transitionName'] as String? ?? '';
      if (fixed || name == 'Cut') {
        await sendRequest('SetCurrentSceneTransition', {
          'transitionName': 'Fade',
        });
        _tbarTransitionName = 'Fade';
      } else {
        _tbarTransitionName = name;
      }
    } catch (e) {
      debugPrint('Error preparing T-Bar transition: $e');
    }
  }

  // ---- T-Bar streaming --------------------------------------------------
  // All T-Bar requests go through a single serialized "latest value wins"
  // pump. Previously each slider update was an independent async call, so a
  // stale mid-drag position could reach OBS *after* the 100% release. OBS then
  // started a brand-new manual transition from the new Program back toward
  // the old scene — the visible "blink".
  double? _tbarPendingPos;
  bool _tbarPendingRelease = false;
  bool _tbarPumping = false;
  DateTime _tbarCommittedAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Future<void> setTBarPosition(double position, {bool release = true}) async {
    if (_status != ObsConnectionStatus.connected) return;
    final clamped = position.clamp(0.0, 1.0).toDouble();

    if (!release) {
      // Ignore trailing drag updates right after a commit.
      if (DateTime.now().difference(_tbarCommittedAt) <
          const Duration(milliseconds: 350)) {
        return;
      }
      // A pending release must never be overwritten by a drag update.
      if (_tbarPendingRelease) return;
    }

    _tbarPendingPos = clamped;
    _tbarPendingRelease = release;
    if (release && clamped >= 0.95) {
      _tbarCommittedAt = DateTime.now();
    }
    if (_tbarPumping) return;

    _tbarPumping = true;
    try {
      while (_tbarPendingPos != null) {
        final pos = _tbarPendingPos!;
        final rel = _tbarPendingRelease;
        _tbarPendingPos = null;
        _tbarPendingRelease = false;
        await _sendTBar(pos, rel);
      }
    } finally {
      _tbarPumping = false;
    }
  }

  Future<void> _sendTBar(double pos, bool release) async {
    try {
      // No manual transition is running → a release is meaningless, and
      // sending it would make OBS start + abort a transition (a flash).
      if (release && _tbarPrepare == null) return;

      if (pos > 0.0) {
        _tbarPrepare ??= _ensureTBarCompatibleTransition();
        await _tbarPrepare;
      }

      // IMPORTANT (verified on OBS 32): over websocket, OBS's T-Bar "release"
      // ALWAYS behaves as a cancel. The API drives the transition without
      // moving OBS's own slider widget, so TBarReleased() reads slider = 0
      // and fades Program back to the old scene. Therefore:
      //  • release near 0%  → plain release (cancel = correct revert)
      //  • release mid-way  → don't release, just hold the position
      //  • release near 100% → hold at 100%, then in ONE batch release + Cut
      //    to the preview scene. Both land in the same OBS UI tick, so the
      //    output goes straight from the fully-faded frame to the committed
      //    scene with no visible step back.
      if (release && pos <= 0.1) {
        await sendRequest('SetTBarPosition', {
          'position': 0.0,
          'release': true,
        });
        _tbarPrepare = null;
        _fetchRealtimeMultiviewPreviews(immediate: true);
        return;
      }

      if (release && pos >= 0.9) {
        await sendRequest('SetTBarPosition', {
          'position': 1.0,
          'release': false,
        });
        // Let OBS's manual-transition smoothing settle fully on the new scene.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        final restore = _tbarTransitionName;
        await sendBatch([
          {
            'requestType': 'SetTBarPosition',
            'requestData': {'position': 1.0, 'release': true},
          },
          {
            'requestType': 'SetCurrentSceneTransition',
            'requestData': {'transitionName': 'Cut'},
          },
          {'requestType': 'TriggerStudioModeTransition'},
        ]);
        _tbarPrepare = null;
        // Restore the user's transition once the cut has finished
        // (OBS ignores transition changes while one is in progress).
        if (restore != null && restore != 'Cut') {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          try {
            await sendRequest('SetCurrentSceneTransition', {
              'transitionName': restore,
            });
          } catch (_) {}
        }
        _fetchRealtimeMultiviewPreviews(immediate: true);
        return;
      }

      await sendRequest('SetTBarPosition', {'position': pos, 'release': false});
    } catch (e) {
      debugPrint('Error setting T-Bar position: $e');
    }
  }

  @override
  Future<void> toggleStudioMode() async {
    final nextState = !_currentStats.studioModeEnabled;
    await _command('SetStudioModeEnabled', {'studioModeEnabled': nextState});
  }

  @override
  Future<void> setInputVolume(String inputName, double volumeMul) async {
    await sendRequest('SetInputVolume', {
      'inputName': inputName,
      'inputVolumeMul': volumeMul,
    });
  }

  @override
  Future<void> toggleInputMute(String inputName) async {
    await _command('ToggleInputMute', {'inputName': inputName});
  }

  @override
  Future<void> toggleStream() async {
    if (!_currentStats.streamKnown) return;
    await _command(_currentStats.isStreaming ? 'StopStream' : 'StartStream');
    await _fetchStreamAndRecordStatus();
  }

  @override
  Future<void> toggleRecord() async {
    if (!_currentStats.recordKnown) return;
    await _command(_currentStats.isRecording ? 'StopRecord' : 'StartRecord');
    await _fetchStreamAndRecordStatus();
  }

  @override
  Future<void> saveReplayBuffer() async {
    await sendRequest('SaveReplayBuffer');
  }

  // -------------------------------------------------------------
  // Cleanup & Disconnect
  // -------------------------------------------------------------
  @override
  void disconnect({bool notify = true}) {
    _userExplicitlyDisconnected = true;
    _reconnectTimer?.cancel();
    _disconnectInternal();
    if (notify) {
      _updateStatus(ObsConnectionStatus.disconnected);
    }
  }

  void _scheduleReconnect() {
    if (_userExplicitlyDisconnected) return;
    if (!autoReconnect) return;
    if (_lastHost == null || _lastPort == null) return;
    if (_status == ObsConnectionStatus.connected) return;

    _reconnectTimer?.cancel();
    // Exponential backoff: 2s, 4s, 8s, 10s max
    final delay = math.min(10, 2 * (1 << math.min(_reconnectAttempts, 2)));
    _reconnectAttempts++;
    debugPrint(
      'OBS WebSocket auto-reconnect scheduled in $delay s (attempt $_reconnectAttempts)...',
    );
    _reconnectTimer = Timer(Duration(seconds: delay), () {
      if (!_userExplicitlyDisconnected &&
          _status != ObsConnectionStatus.connected &&
          _status != ObsConnectionStatus.connecting) {
        connect(
          host: _lastHost!,
          port: _lastPort!,
          password: _lastPassword ?? '',
          accessHeaders: _accessHeaders,
        );
      }
    });
  }

  void _disconnectInternal() {
    _statsSession++;
    _isPollingStats = false;
    _uploadTraffic.reset();
    _currentStats = const ObsStats();
    _currentScenes = [];
    _currentAudioSources = [];
    _socketClient?.close(force: true);
    _socketClient = null;
    _connectionTimeoutTimer?.cancel();
    _reconnectTimer?.cancel();
    _statsTimer?.cancel();
    _previewLoopTimer?.cancel();
    _isFetchingPreviews = false;
    _pendingImmediatePreview = false;
    _pingTimer?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    _channel = null;
    _pendingRequests.clear();
  }

  void _updateStatus(ObsConnectionStatus status, {String? error}) {
    _status = status;
    onStatusChanged?.call(status, error);
  }
}
