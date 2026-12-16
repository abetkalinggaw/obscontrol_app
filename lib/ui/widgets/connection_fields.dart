import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/cloudflare_credentials_service.dart';
import '../../models/connection_state.dart';

/// Shared endpoint and Access fields for Quick Connect and saved profiles.
class ConnectionFields extends ConsumerStatefulWidget {
  final TextEditingController hostController;
  final TextEditingController portController;
  final TextEditingController? passwordController;
  final StreamingSoftware software;
  final ValueChanged<bool>? onRemoteChanged;

  const ConnectionFields({
    super.key,
    required this.hostController,
    required this.portController,
    required this.software,
    this.passwordController,
    this.onRemoteChanged,
  });

  @override
  ConsumerState<ConnectionFields> createState() => ConnectionFieldsState();
}

class ConnectionFieldsState extends ConsumerState<ConnectionFields> {
  final _clientId = TextEditingController();
  final _secret = TextEditingController();
  late bool _remote;
  late bool _quick;
  bool _saving = false;
  String? _error;

  void showSaveError() {
    if (mounted) {
      setState(
        () => _error = 'Could not save the connection. Please try again.',
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _remote = isCloudflareHost(widget.hostController.text);
    _quick = isQuickTunnelUri(
      Uri.tryParse(widget.hostController.text) ?? Uri(),
    );
    widget.hostController.addListener(_hostChanged);
  }

  void useLocalNetwork() {
    setState(() {
      _remote = false;
      _quick = false;
      _error = null;
    });
    _clientId.clear();
    _secret.clear();
    widget.onRemoteChanged?.call(false);
  }

  void _hostChanged() {
    if (isCloudflareHost(widget.hostController.text)) {
      final quick = isQuickTunnelUri(
        Uri.tryParse(widget.hostController.text) ?? Uri(),
      );
      if (_remote && _quick == quick) return;
      setState(() {
        _remote = true;
        _quick = quick;
      });
      widget.onRemoteChanged?.call(true);
    }
  }

  @override
  void dispose() {
    widget.hostController.removeListener(_hostChanged);
    _clientId.dispose();
    _secret.dispose();
    super.dispose();
  }

  /// Validate and save before closing the parent or persisting profile metadata.
  Future<bool> validateAndSave() async {
    if (_saving) return false;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!_remote && widget.hostController.text.trim().isEmpty) {
        throw const FormatException('Enter the studio IP address or host.');
      }
      final host = widget.hostController.text.trim();
      if (_remote && !isCloudflareHost(host)) {
        throw const FormatException('Enter the full secure server URL.');
      }
      final port = int.tryParse(widget.portController.text.trim());
      final uri = connectionUri(
        host,
        port ?? widget.software.defaultPort,
        widget.software,
      );
      if (!_remote &&
          widget.portController.text.trim().isNotEmpty &&
          port == null) {
        throw const FormatException('Enter a valid port number.');
      }
      if (_remote) {
        if (_quick) {
          if (!isQuickTunnelUri(uri)) {
            throw const FormatException(
              'Enter the trycloudflare.com URL printed by cloudflared.',
            );
          }
          validateAccessHeaders(
            uri,
            const {},
            password: widget.passwordController?.text ?? '',
          );
        } else {
          final storage = ref.read(cloudflareCredentialsProvider);
          final key = cloudflareCredentialKey(host, widget.software);
          if (_clientId.text.isEmpty && _secret.text.isEmpty) {
            validateAccessHeaders(uri, await storage.read(key));
          } else {
            await storage.save(key, _clientId.text, _secret.text);
          }
        }
        if (!mounted) return false;
        widget.hostController.text = uri.toString();
        widget.portController.text = uri.port.toString();
      }
      if (!_remote && widget.portController.text.isEmpty) {
        widget.portController.text = widget.software.defaultPort.toString();
      }
      return true;
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException ? error.message : 'Cannot access secure storage. Try entering your credentials again.',
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = widget.software == StreamingSoftware.vmix ? 'https' : 'wss';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(minimumSize: const Size(0, 48)),
          segments: const [
            ButtonSegment(value: false, label: Text('Local')),
            ButtonSegment(value: true, label: Text('Cloudflare')),
          ],
          selected: {_remote},
          onSelectionChanged: _saving
              ? null
              : (values) {
                  final remote = values.single;
                  setState(() {
                    _remote = remote;
                    _quick = false;
                    _error = null;
                  });
                  widget.hostController.clear();
                  widget.portController.clear();
                  _clientId.clear();
                  _secret.clear();
                  widget.onRemoteChanged?.call(remote);
                },
        ),
        const SizedBox(height: 12),
        if (_remote) ...[
          DropdownButtonFormField<bool>(
            key: ValueKey(_quick),
            initialValue: _quick,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Tunnel type'),
            items: [
              const DropdownMenuItem(
                value: false,
                child: Text('Cloudflare Access'),
              ),
              DropdownMenuItem(
                value: true,
                enabled: widget.software != StreamingSoftware.vmix,
                child: const Text('Quick Tunnel (free)'),
              ),
            ],
            onChanged: _saving
                ? null
                : (quick) {
                    if (quick == null) return;
                    setState(() {
                      _quick = quick;
                      _error = null;
                    });
                    widget.hostController.clear();
                    _clientId.clear();
                    _secret.clear();
                  },
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: widget.hostController,
          enabled: !_saving,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: _remote ? 'Server URL' : 'IP Address / Host',
            hintText: _remote
                ? (_quick
                      ? 'https://your-tunnel.trycloudflare.com'
                      : '$scheme://studio.example.com')
                : '192.168.1.100',
            prefixIcon: Icon(
              _remote ? Icons.cloud_outlined : Icons.computer_rounded,
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (!_remote)
          TextField(
            controller: widget.portController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Port',
              hintText: '${widget.software.defaultPort}',
            ),
          ),
        if (_remote && _quick)
          const Text(
            'Paste the URL printed by cloudflared. Enter your OBS WebSocket password below. Keep the tunnel running; its address changes when restarted.',
          ),
        if (_remote && !_quick) ...[
          const Text(
            'Use your protected tunnel hostname. Leave both Access fields blank to reuse credentials saved for this URL.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _clientId,
            enabled: !_saving,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Access Client ID'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _secret,
            enabled: !_saving,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Access Client Secret',
            ),
          ),
        ],
        if (_saving) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ],
    );
  }
}
