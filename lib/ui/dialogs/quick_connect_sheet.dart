import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/services/discovery_service.dart';
import '../../core/services/cloudflare_credentials_service.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/obs_qr_parser.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';
import '../screens/barcode_scanner_screen.dart';
import 'connection_guide_dialog.dart';
import '../widgets/console_sheet.dart';
import '../widgets/connection_fields.dart';

class QuickConnectSheet extends ConsumerStatefulWidget {
  final ObsConnectionData? initialConnection;
  final bool saveProfile;
  final ObsConnectionProfile? profile;
  final Future<List<DiscoveredObsServer>> Function({
    StreamingSoftware? software,
    int? customPort,
    String? preferredHost,
    void Function(double progress, String status)? onProgress,
    void Function(DiscoveredObsServer server)? onDiscovered,
    bool Function()? isCancelled,
  })?
  discoveryScanner;

  const QuickConnectSheet({
    super.key,
    this.discoveryScanner,
    this.initialConnection,
    this.saveProfile = false,
    this.profile,
  });

  static Future<void> show(
    BuildContext context, {
    ObsConnectionData? initialConnection,
    bool saveProfile = false,
    ObsConnectionProfile? profile,
    Future<List<DiscoveredObsServer>> Function({
      StreamingSoftware? software,
      int? customPort,
      String? preferredHost,
      void Function(double progress, String status)? onProgress,
      void Function(DiscoveredObsServer server)? onDiscovered,
      bool Function()? isCancelled,
    })?
    discoveryScanner,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => QuickConnectSheet(
        discoveryScanner: discoveryScanner,
        initialConnection: initialConnection,
        saveProfile: saveProfile,
        profile: profile,
      ),
    );
  }

  @override
  ConsumerState<QuickConnectSheet> createState() => _QuickConnectSheetState();
}

class _QuickConnectSheetState extends ConsumerState<QuickConnectSheet> {
  final ScrollController _scrollController = ScrollController();
  late TextEditingController _hostController;
  late TextEditingController _portController;
  late TextEditingController _passwordController;
  final _connectionFields = GlobalKey<ConnectionFieldsState>();
  late final TextEditingController _name;
  bool _makeActive = false;
  bool _remote = false;
  bool _obscurePassword = true;
  bool _isScanning = false;
  bool _cancelScan = false;
  double _scanProgress = 0.0;
  String _scanStatusText = '';
  List<DiscoveredObsServer> _discoveredServers = [];

  late StreamingSoftware _selectedSoftware;

  @override
  void initState() {
    super.initState();
    final currentProfile = ref.read(settingsProvider).activeProfile;
    final profile = widget.profile;
    _name = TextEditingController(text: profile?.displayName);
    _makeActive = currentProfile == null || currentProfile.id == profile?.id;
    _selectedSoftware = widget.initialConnection == null
        ? profile?.software ??
              currentProfile?.software ??
              StreamingSoftware.obsStudio
        : widget.initialConnection!.host.startsWith('https://') &&
              !isQuickTunnelUri(
                Uri.tryParse(widget.initialConnection!.host) ?? Uri(),
              )
        ? StreamingSoftware.vmix
        : StreamingSoftware.obsStudio;
    final initial = widget.initialConnection;
    _hostController = TextEditingController(
      text: initial?.host ?? profile?.host,
    );
    _portController = TextEditingController(
      text: (initial?.port ?? profile?.port)?.toString(),
    );
    _passwordController = TextEditingController(
      text: initial?.password ?? profile?.password,
    );
    _remote = isCloudflareHost(_hostController.text);
  }

  @override
  void dispose() {
    _cancelScan = true;
    _scrollController.dispose();
    _name.dispose();
    _hostController.dispose();
    _portController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _onSoftwareChanged(StreamingSoftware sw) {
    if (_selectedSoftware == sw) return;
    setState(() {
      final prevDefault = _selectedSoftware.defaultPort;
      final currentPort = int.tryParse(_portController.text.trim());
      _selectedSoftware = sw;
      if (_portController.text.isEmpty || currentPort == prevDefault) {
        _portController.clear();
      }
    });
  }

  Future<void> _startLanScan() async {
    setState(() {
      _isScanning = true;
      _cancelScan = false;
      _scanProgress = 0.0;
      _scanStatusText = 'Starting local network scan...';
      _discoveredServers.clear();
    });

    final scanner =
        widget.discoveryScanner ?? DiscoveryService.scanLocalNetwork;
    try {
      final results = await scanner(
        software: _selectedSoftware,
        customPort: int.tryParse(_portController.text.trim()),
        preferredHost: _hostController.text.trim().isNotEmpty
            ? _hostController.text.trim()
            : null,
        isCancelled: () => !mounted || _cancelScan,
        onProgress: (p, status) {
          if (mounted && !_cancelScan) {
            setState(() {
              _scanProgress = p;
              _scanStatusText = status;
            });
          }
        },
        onDiscovered: (server) {
          if (mounted && !_cancelScan) {
            setState(() {
              if (!_discoveredServers.any(
                (s) => s.ip == server.ip && s.port == server.port,
              )) {
                _discoveredServers.add(server);
              }
            });
          }
        },
      );

      if (mounted && !_cancelScan) {
        setState(() {
          _isScanning = false;
          _discoveredServers = results;
          if (results.isEmpty) {
            _scanStatusText =
                'No active broadcast instances found on local subnet.';
          } else {
            _scanStatusText = 'Found ${results.length} instance(s)!';
          }
        });
      }
    } catch (e) {
      if (mounted && !_cancelScan) {
        setState(() {
          _isScanning = false;
          _scanStatusText = 'Scan error: $e';
        });
      }
    }
  }

  void _stopLanScan() {
    if (_isScanning) {
      setState(() {
        _cancelScan = true;
        _isScanning = false;
        _scanStatusText = 'Scan stopped.';
      });
    }
  }

  void _inputDiscoveredServer(DiscoveredObsServer server) {
    Haptics.selection();
    setState(() {
      _hostController.text = server.ip;
      _portController.text = server.port.toString();
      _selectedSoftware = server.software;
    });

    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }

    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Inputted ${server.ip}:${server.port} into Quick Connect',
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.surfaceElevated,
      ),
    );
  }

  Future<void> _submit() async {
    if (!await _connectionFields.currentState!.validateAndSave() || !mounted) {
      return;
    }
    final host = _hostController.text.trim();
    final port = int.parse(_portController.text.trim());
    final password = _passwordController.text;
    if (widget.saveProfile) {
      final settings = ref.read(settingsProvider.notifier);
      final now = DateTime.now();
      final profile = ObsConnectionProfile(
        id: widget.profile?.id ?? now.microsecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty
            ? '${_selectedSoftware.shortName} ($host)'
            : _name.text.trim(),
        host: host,
        port: port,
        password: password,
        software: _selectedSoftware,
        pinnedScenes: widget.profile?.pinnedScenes ?? const [],
        pinnedChannels: widget.profile?.pinnedChannels ?? const [],
        autoConnect: widget.profile?.autoConnect ?? false,
        lastUsed: widget.profile?.lastUsed ?? now,
      );
      try {
        await settings.saveProfile(profile);
        if (_makeActive) await settings.setActiveProfile(profile.id);
      } catch (_) {
        _connectionFields.currentState?.showSaveError();
        return;
      }
    } else {
      ref
          .read(obsProvider.notifier)
          .connect(
            host: host,
            port: port,
            password: password,
            software: _selectedSoftware,
          );
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isConnecting = ref.watch(obsProvider.select((s) => s.connecting));
    final profiles = ref.watch(settingsProvider.select((s) => s.profiles));

    return ConsoleSheet(
      controller: _scrollController,
      title: widget.saveProfile
          ? widget.profile == null
                ? 'Add profile'
                : 'Edit profile'
          : 'Quick Connect',
      action: IconButton(
        tooltip: 'Connection guide',
        icon: const Icon(Icons.help_outline),
        onPressed: () => ConnectionGuideDialog.show(
          context,
          initialSoftware: _selectedSoftware,
        ),
      ),
      children: [
        if (widget.saveProfile) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Profile name'),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use as default'),
            value: _makeActive,
            onChanged: (v) => setState(() => _makeActive = v == true),
          ),
        ] else if (profiles.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Saved profiles'),
            children: [
              for (final profile in profiles)
                ListTile(
                  title: Text(profile.displayName),
                  subtitle: Text(profile.addressLabel),
                  onTap: isConnecting
                      ? null
                      : () {
                          ref
                              .read(obsProvider.notifier)
                              .connectProfile(profile);
                          Navigator.pop(context);
                        },
                ),
            ],
          ),
        const SizedBox(height: 16),
        SegmentedButton<StreamingSoftware>(
          showSelectedIcon: false,
          segments: [
            for (final sw in StreamingSoftware.values)
              ButtonSegment(
                value: sw,
                label: Text(sw.displayName, textAlign: TextAlign.center),
              ),
          ],
          selected: {_selectedSoftware},
          onSelectionChanged: (values) => _onSoftwareChanged(values.single),
        ),
        if (_selectedSoftware != StreamingSoftware.vmix) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                _stopLanScan();
                FocusScope.of(context).unfocus();
                final scanned = await BarcodeScannerScreen.open(
                  context,
                  autoConnect: false,
                  allowSaveProfile: !widget.saveProfile,
                );
                if (scanned == null || !mounted) return;
                if (!isCloudflareHost(scanned.host)) {
                  _connectionFields.currentState?.useLocalNetwork();
                }
                setState(() {
                  _obscurePassword = true;
                  _hostController.text = scanned.host;
                  _portController.text = scanned.port.toString();
                  _passwordController.text = scanned.password;
                });
              },
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Scan OBS QR code'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        ConnectionFields(
          key: _connectionFields,
          hostController: _hostController,
          portController: _portController,
          passwordController: _passwordController,
          software: _selectedSoftware,
          onRemoteChanged: (remote) {
            if (remote) _stopLanScan();
            setState(() => _remote = remote);
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          decoration: InputDecoration(
            labelText: _selectedSoftware == StreamingSoftware.vmix
                ? 'Password (optional in vMix)'
                : 'OBS WebSocket Password',
            hintText: _selectedSoftware == StreamingSoftware.vmix
                ? 'Leave blank if unauthenticated'
                : 'WebSocket Password',
            prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                color: AppColors.textSecondary,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),

        const SizedBox(height: 16),

        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: isConnecting && !widget.saveProfile ? null : _submit,
            child: Text(widget.saveProfile ? 'Save profile' : 'Connect'),
          ),
        ),
        if (!_remote) ...[
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Local network',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton.icon(
                onPressed: _isScanning ? _stopLanScan : _startLanScan,
                icon: Icon(
                  _isScanning
                      ? Icons.stop_circle_outlined
                      : Icons.radar_rounded,
                ),
                label: Text(_isScanning ? 'Stop Scan' : 'Scan LAN'),
              ),
            ],
          ),
          if (_isScanning) LinearProgressIndicator(value: _scanProgress),
          if (_isScanning ||
              _discoveredServers.isEmpty && _scanStatusText.isNotEmpty)
            Text(_scanStatusText, style: Theme.of(context).textTheme.bodySmall),
          for (final server in _discoveredServers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(server.name),
              subtitle: Text(
                '${server.software.shortName} · ${server.ip}:${server.port}',
              ),
              onTap: () => _inputDiscoveredServer(server),
              trailing: TextButton(
                onPressed: () => _inputDiscoveredServer(server),
                child: const Text('Input'),
              ),
            ),
        ],
      ],
    );
  }
}
