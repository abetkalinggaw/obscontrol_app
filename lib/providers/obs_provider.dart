import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/broadcast_service.dart';
import '../core/services/cloudflare_credentials_service.dart';
import '../core/services/obs_websocket_service.dart';
import '../core/services/vmix_http_service.dart';
import '../models/connection_state.dart';
import '../models/obs_stats.dart';
import 'settings_provider.dart';

class ObsConnectionState {
  String get addressLabel => currentHost.contains('://')
      ? currentHost
      : '${currentHost.isEmpty ? '127.0.0.1' : currentHost}:$currentPort';

  final ObsConnectionStatus status;
  final String? errorMessage;
  final ObsStats stats;
  final String currentHost;
  final int currentPort;
  final StreamingSoftware currentSoftware;

  const ObsConnectionState({
    this.status = ObsConnectionStatus.disconnected,
    this.errorMessage,
    this.stats = const ObsStats(),
    this.currentHost = '',
    this.currentPort = 4455,
    this.currentSoftware = StreamingSoftware.obsStudio,
  });

  bool get connected => status == ObsConnectionStatus.connected;
  bool get connecting => status == ObsConnectionStatus.connecting;

  String get connectionLabel => switch (status) {
    ObsConnectionStatus.connected => 'Connected',
    ObsConnectionStatus.connecting => 'Checking ${currentSoftware.shortName}',
    ObsConnectionStatus.error => 'Connection failed',
    ObsConnectionStatus.disconnected => 'Disconnected',
  };

  String profileName(SettingsState settings) {
    if (!connected && !connecting && status != ObsConnectionStatus.error) {
      return settings.activeProfile?.displayName ?? 'Not connected';
    }
    return matchingProfile(settings)?.displayName ??
        (currentHost.isEmpty ? currentSoftware.displayName : addressLabel);
  }

  ObsConnectionProfile? matchingProfile(SettingsState settings) => settings
      .profiles
      .where(
        (p) =>
            p.host == currentHost &&
            p.port == currentPort &&
            p.software == currentSoftware,
      )
      .firstOrNull;

  ObsConnectionState copyWith({
    ObsConnectionStatus? status,
    String? errorMessage,
    ObsStats? stats,
    String? currentHost,
    int? currentPort,
    StreamingSoftware? currentSoftware,
  }) {
    return ObsConnectionState(
      status: status ?? this.status,
      errorMessage: errorMessage,
      stats: stats ?? this.stats,
      currentHost: currentHost ?? this.currentHost,
      currentPort: currentPort ?? this.currentPort,
      currentSoftware: currentSoftware ?? this.currentSoftware,
    );
  }
}

class ObsNotifier extends Notifier<ObsConnectionState> {
  ObsWebSocketService get _obsService => ref.read(obsWebSocketServiceProvider);
  VmixHttpService get _vmixService => ref.read(vmixHttpServiceProvider);

  String _lastPassword = '';
  int _connectionGeneration = 0;
  bool _userExplicitlyDisconnected = false;

  int get session => _connectionGeneration;
  bool get userExplicitlyDisconnected => _userExplicitlyDisconnected;

  BroadcastService get activeService =>
      state.currentSoftware == StreamingSoftware.vmix
      ? _vmixService
      : _obsService;

  @override
  ObsConnectionState build() {
    final obsService = ref.watch(obsWebSocketServiceProvider);
    final vmixService = ref.watch(vmixHttpServiceProvider);
    final settings = ref.read(settingsProvider);

    obsService.autoReconnect = settings.autoReconnect;
    vmixService.autoReconnect = settings.autoReconnect;
    ref.listen(settingsProvider.select((s) => s.autoReconnect), (_, next) {
      obsService.autoReconnect = next;
      vmixService.autoReconnect = next;
    });

    obsService.onStatusChanged = (status, error) {
      if (state.currentSoftware != StreamingSoftware.vmix) {
        if (status == ObsConnectionStatus.connecting) _connectionGeneration++;
        state = state.copyWith(
          status: status,
          errorMessage: error,
          stats: status == ObsConnectionStatus.connected
              ? state.stats
              : const ObsStats(),
        );
        if (status == ObsConnectionStatus.connected &&
            state.currentHost.isNotEmpty) {
          ref
              .read(settingsProvider.notifier)
              .updateActiveProfileConnection(
                host: state.currentHost,
                port: state.currentPort,
                password: _lastPassword,
                software: state.currentSoftware,
              );
        }
      }
    };
    obsService.onStatsUpdated = (stats) {
      if (state.currentSoftware != StreamingSoftware.vmix) {
        state = state.copyWith(stats: stats);
      }
    };

    vmixService.onStatusChanged = (status, error) {
      if (state.currentSoftware == StreamingSoftware.vmix) {
        if (status == ObsConnectionStatus.connecting) _connectionGeneration++;
        state = state.copyWith(
          status: status,
          errorMessage: error,
          stats: status == ObsConnectionStatus.connected
              ? state.stats
              : const ObsStats(),
        );
        if (status == ObsConnectionStatus.connected &&
            state.currentHost.isNotEmpty) {
          ref
              .read(settingsProvider.notifier)
              .updateActiveProfileConnection(
                host: state.currentHost,
                port: state.currentPort,
                password: _lastPassword,
                software: StreamingSoftware.vmix,
              );
        }
      }
    };
    vmixService.onStatsUpdated = (stats) {
      if (state.currentSoftware == StreamingSoftware.vmix) {
        state = state.copyWith(stats: stats);
      }
    };

    return const ObsConnectionState();
  }

  Future<void> connectCurrentProfile() async {
    final settings = ref.read(settingsProvider);
    final profile = settings.activeProfile;
    if (profile == null) return;
    await connectProfile(profile);
  }

  Future<void> connectProfile(ObsConnectionProfile profile) async {
    await connect(
      host: profile.host,
      port: profile.port,
      password: profile.password,
      name: profile.name,
      software: profile.software,
    );
  }

  Future<void> retry() => connect(
    host: state.currentHost,
    port: state.currentPort,
    software: state.currentSoftware,
    password: _lastPassword,
  );

  Future<void> connect({
    required String host,
    required int port,
    required String password,
    String? name,
    StreamingSoftware software = StreamingSoftware.obsStudio,
  }) async {
    _userExplicitlyDisconnected = false;
    _lastPassword = password;
    disconnect();
    _userExplicitlyDisconnected =
        false; // Reset after disconnect() sets it to true

    final generation = _connectionGeneration;
    final autoReconnect = ref.read(settingsProvider).autoReconnect;
    _obsService.autoReconnect = autoReconnect;
    _vmixService.autoReconnect = autoReconnect;

    state = state.copyWith(
      currentHost: host,
      currentPort: port,
      currentSoftware: software,
      status: ObsConnectionStatus.connecting,
    );

    Map<String, String> accessHeaders = const {};
    try {
      final uri = connectionUri(host, port, software);
      if (isCloudflareHost(host) && !isQuickTunnelUri(uri)) {
        accessHeaders = await ref
            .read(cloudflareCredentialsProvider)
            .read(cloudflareCredentialKey(host, software));
      }
      validateAccessHeaders(uri, accessHeaders, password: password);
    } catch (error) {
      if (generation == _connectionGeneration) {
        state = state.copyWith(
          status: ObsConnectionStatus.error,
          errorMessage: error is FormatException ? error.message : 'Cannot read secure credentials. Open connection settings and enter them again.',
        );
      }
      return;
    }
    if (generation != _connectionGeneration) return;

    try {
      await ref
          .read(settingsProvider.notifier)
          .addRecentDevice(
            ObsConnectionProfile(
              id: 'recent_${host}_$port',
              name:
                  name ??
                  (host == '127.0.0.1' || host == 'localhost'
                      ? 'Local Studio'
                      : '${software.shortName} ($host)'),
              host: host,
              port: port,
              password: password,
              software: software,
              lastUsed: DateTime.now(),
            ),
          );
    } catch (_) {
      if (generation == _connectionGeneration) {
        state = state.copyWith(
          status: ObsConnectionStatus.error,
          errorMessage: 'Cannot save connection history. Please try again.',
        );
      }
      return;
    }

    if (generation != _connectionGeneration) return;
    if (software == StreamingSoftware.vmix) {
      await _vmixService.connect(
        host: host,
        port: port,
        password: password,
        accessHeaders: accessHeaders,
      );
    } else {
      await _obsService.connect(
        host: host,
        port: port,
        password: password,
        accessHeaders: accessHeaders,
      );
    }
  }

  void disconnect() {
    _connectionGeneration++;
    _userExplicitlyDisconnected = true;
    _obsService.disconnect();
    _vmixService.disconnect();
    state = state.copyWith(
      status: ObsConnectionStatus.disconnected,
      stats: const ObsStats(),
    );
  }

  /// Testing helper to set mock state without demo timers
  void setMockState({
    ObsConnectionStatus? status,
    ObsStats? stats,
    String? currentHost,
    int? currentPort,
    StreamingSoftware? software,
  }) {
    state = state.copyWith(
      status: status,
      stats: stats,
      currentHost: currentHost,
      currentPort: currentPort,
      currentSoftware: software,
    );
  }

  Future<void> toggleStream() async {
    await activeService.toggleStream();
  }

  Future<void> toggleRecord() async {
    await activeService.toggleRecord();
  }

  Future<void> saveReplayBuffer() async {
    await activeService.saveReplayBuffer();
  }

  Future<void> toggleStudioMode() async {
    await activeService.toggleStudioMode();
  }
}

final obsWebSocketServiceProvider = Provider<ObsWebSocketService>((ref) {
  final service = ObsWebSocketService();
  ref.onDispose(() => service.disconnect(notify: false));
  return service;
});

final vmixHttpServiceProvider = Provider<VmixHttpService>((ref) {
  final service = VmixHttpService();
  ref.onDispose(() => service.disconnect(notify: false));
  return service;
});

final broadcastServiceProvider = Provider<BroadcastService>((ref) {
  final software = ref.watch(obsProvider.select((s) => s.currentSoftware));
  if (software == StreamingSoftware.vmix) {
    return ref.watch(vmixHttpServiceProvider);
  }
  return ref.watch(obsWebSocketServiceProvider);
});

final obsProvider = NotifierProvider<ObsNotifier, ObsConnectionState>(
  ObsNotifier.new,
);
