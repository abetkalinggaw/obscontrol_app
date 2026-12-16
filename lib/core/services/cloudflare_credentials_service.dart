import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../models/connection_state.dart';

/// A full secure URL identifies a remote profile; bare hosts remain local.
Uri connectionUri(String host, int port, StreamingSoftware software) {
  final isVmix = software == StreamingSoftware.vmix;
  final value = host.trim();
  if (!value.contains('://')) {
    if (value.isEmpty ||
        value.contains(RegExp(r'[/@?#\s]')) ||
        port < 1 ||
        port > 65535) {
      throw const FormatException('Enter a valid host and port.');
    }
    return Uri(scheme: isVmix ? 'http' : 'ws', host: value, port: port);
  }
  var uri = Uri.tryParse(value);
  if (uri != null && isQuickTunnelUri(uri)) {
    if (isVmix) {
      throw const FormatException(
        'Quick Tunnels currently support OBS only. Use a protected Cloudflare tunnel for vMix.',
      );
    }
    if (uri.scheme == 'https') uri = uri.replace(scheme: 'wss');
  }
  final scheme = isVmix ? 'https' : 'wss';
  if (uri == null ||
      uri.scheme != scheme ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    throw FormatException(
      'Enter a $scheme:// server URL without a path, password, or query.',
    );
  }
  return uri.replace(path: '', port: uri.hasPort ? uri.port : 443);
}

bool isCloudflareHost(String host) => host.contains('://');

bool isQuickTunnelUri(Uri uri) =>
    RegExp(r'^[a-z0-9-]+\.trycloudflare\.com$').hasMatch(uri.host);

String cloudflareCredentialKey(String host, StreamingSoftware software) =>
    'cloudflare:${connectionUri(host, 443, software)}';

void validateAccessHeaders(
  Uri uri,
  Map<String, String> headers, {
  String password = '',
}) {
  if (isQuickTunnelUri(uri)) {
    if (uri.scheme != 'wss' || uri.port != 443 || headers.isNotEmpty) {
      throw const FormatException(
        'Quick Tunnels require a secure OBS URL on port 443 and use the OBS password instead of Access credentials.',
      );
    }
    if (password.trim().isEmpty) {
      throw const FormatException(
        'Enter the OBS WebSocket password and enable authentication in OBS before connecting through a Quick Tunnel.',
      );
    }
    return;
  }
  final secure = uri.scheme == 'wss' || uri.scheme == 'https';
  if (!secure && headers.isNotEmpty) {
    throw const FormatException(
      'Access credentials require a secure server URL.',
    );
  }
  if (secure &&
      (headers['CF-Access-Client-Id']?.trim().isNotEmpty != true ||
          headers['CF-Access-Client-Secret']?.trim().isNotEmpty != true)) {
    throw const FormatException(
      'Enter Cloudflare Access credentials for this server in connection settings.',
    );
  }
  if (headers.values.any((value) => value.contains(RegExp(r'[\r\n]')))) {
    throw const FormatException(
      'Access credentials cannot contain line breaks.',
    );
  }
}

class CloudflareCredentialsService {
  final FlutterSecureStorage _storage;

  CloudflareCredentialsService([this._storage = const FlutterSecureStorage()]);

  Future<Map<String, String>> read(String key) async {
    final raw = await _storage.read(key: key);
    if (raw == null) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  Future<void> save(String key, String clientId, String secret) async {
    final headers = {
      'CF-Access-Client-Id': clientId.trim(),
      'CF-Access-Client-Secret': secret.trim(),
    };
    validateAccessHeaders(Uri(scheme: 'https'), headers);
    await _storage.write(key: key, value: jsonEncode(headers));
  }

  Future<void> delete(String key) => _storage.delete(key: key);
}

final cloudflareCredentialsProvider = Provider<CloudflareCredentialsService>(
  (ref) => CloudflareCredentialsService(),
);
