import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/obs_qr_parser.dart';
import '../../models/connection_state.dart';
import '../../providers/obs_provider.dart';
import '../../providers/settings_provider.dart';
import '../dialogs/quick_connect_sheet.dart';
import '../widgets/console_sheet.dart';

class BarcodeScannerScreen extends ConsumerStatefulWidget {
  const BarcodeScannerScreen({
    super.key,
    this.autoConnect = true,
    this.allowSaveProfile = true,
  });

  final bool autoConnect;
  final bool allowSaveProfile;

  static Future<ObsConnectionData?> open(
    BuildContext context, {
    bool autoConnect = true,
    bool allowSaveProfile = true,
  }) {
    return Navigator.push<ObsConnectionData>(
      context,
      MaterialPageRoute(
        builder: (_) => BarcodeScannerScreen(
          autoConnect: autoConnect,
          allowSaveProfile: allowSaveProfile,
        ),
      ),
    );
  }

  @override
  ConsumerState<BarcodeScannerScreen> createState() =>
      _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends ConsumerState<BarcodeScannerScreen>
    with WidgetsBindingObserver {
  final _camera = MobileScannerController();
  bool _reviewing = false;
  bool _readingImage = false;
  String? _errorMessage;

  bool get _busy => _reviewing || _readingImage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_camera.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      _camera.stop();
    } else if (state == AppLifecycleState.resumed && !_busy) {
      _restartCamera();
    }
  }

  void _restartCamera() {
    if (!_camera.value.isStarting && !_camera.value.isRunning) {
      _camera.start();
    }
  }

  void _showError(String message) {
    if (!mounted || _errorMessage == message) return;
    Haptics.light();
    setState(() => _errorMessage = message);
  }

  void _onDetect(BarcodeCapture capture) {
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent != true) return;
    for (final barcode in capture.barcodes) {
      final data = ObsQrParser.parse(barcode.rawValue);
      if (data == null || data.port < 1 || data.port > 65535) continue;
      Haptics.medium();
      setState(() {
        _reviewing = true;
        _errorMessage = null;
      });
      _reviewConnection(data);
      return;
    }
    _showError('No OBS connection found. Try the code from Show Connect Info.');
  }

  Future<void> _reviewConnection(ObsConnectionData data) async {
    bool saveAsProfile = widget.allowSaveProfile && widget.autoConnect;
    bool obscurePassword = true;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      builder: (sheetContext) => StatefulBuilder(
        builder: (_, setSheetState) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: ConsoleSheet(
            title: 'Review connection',
            closeButton: TextButton(
              onPressed: () => Navigator.pop(sheetContext, false),
              child: const Text('Rescan'),
            ),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(data.host),
                subtitle: Text('Port ${data.port}'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Password'),
                subtitle: Text(
                  data.password.isEmpty
                      ? 'None'
                      : obscurePassword
                      ? '••••••••'
                      : data.password,
                ),
                trailing: data.password.isEmpty
                    ? null
                    : IconButton(
                        tooltip: obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                        onPressed: () => setSheetState(
                          () => obscurePassword = !obscurePassword,
                        ),
                      ),
              ),
              if (widget.allowSaveProfile)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: saveAsProfile,
                  title: const Text('Save as default profile'),
                  onChanged: (value) =>
                      setSheetState(() => saveAsProfile = value == true),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.pop(sheetContext, true),
                child: Text(widget.autoConnect ? 'Connect now' : 'Use details'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (confirmed != true) {
      setState(() => _reviewing = false);
      if (_camera.value.hasCameraPermission) _restartCamera();
      return;
    }

    if (saveAsProfile) {
      final settings = ref.read(settingsProvider.notifier);
      final profile = ObsConnectionProfile(
        id: 'profile_${DateTime.now().millisecondsSinceEpoch}',
        name: data.name ?? 'OBS Studio (${data.host})',
        host: data.host,
        port: data.port,
        password: data.password,
        lastUsed: DateTime.now(),
      );
      try {
        await settings.saveProfile(profile);
        await settings.setActiveProfile(profile.id);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save profile.')),
        );
      }
      if (!mounted) return;
    }
    if (widget.autoConnect && data.host.contains('://')) {
      await QuickConnectSheet.show(context, initialConnection: data);
    } else if (widget.autoConnect) {
      ref
          .read(obsProvider.notifier)
          .connect(
            host: data.host,
            port: data.port,
            password: data.password,
            name: data.name,
          );
    }
    if (mounted && Navigator.canPop(context)) Navigator.pop(context, data);
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    Haptics.selection();
    setState(() {
      _readingImage = true;
      _errorMessage = null;
    });
    BarcodeCapture? result;
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (!mounted || picked == null) return;
      result = await _camera.analyzeImage(picked.path);
    } catch (_) {
      _showError('Could not read the image. Choose another photo.');
      return;
    } finally {
      if (mounted) {
        setState(() => _readingImage = false);
        if (_camera.value.hasCameraPermission) _restartCamera();
      }
    }
    if (!mounted) return;
    if (result == null || result.barcodes.isEmpty) {
      _showError('No code found. Choose an image with the full QR code.');
      return;
    }
    _onDetect(result);
  }

  Future<void> _cameraAction(Future<void> Function() action) async {
    Haptics.selection();
    try {
      await action();
    } catch (_) {
      _showError('Could not change the camera settings. Try again.');
    }
  }

  Widget _cameraControls() {
    return ValueListenableBuilder(
      valueListenable: _camera,
      builder: (context, camera, _) {
        final enabled = camera.isRunning && !_busy;
        final lit = camera.torchState == TorchState.on;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: lit ? 'Turn off flashlight' : 'Turn on flashlight',
              icon: Icon(
                lit ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              ),
              color: lit ? AppColors.primary : null,
              onPressed: enabled && camera.torchState != TorchState.unavailable
                  ? () => _cameraAction(_camera.toggleTorch)
                  : null,
            ),
            IconButton(
              tooltip: 'Switch camera',
              icon: const Icon(Icons.cameraswitch_outlined),
              onPressed: enabled && (camera.availableCameras ?? 2) > 1
                  ? () => _cameraAction(_camera.switchCamera)
                  : null,
            ),
          ],
        );
      },
    );
  }

  Widget _cameraError(BuildContext context, MobileScannerException error) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              color: AppColors.textSecondary,
              size: 32,
            ),
            const SizedBox(height: 12),
            Text(
              denied ? 'Camera access is off' : 'Camera unavailable',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              denied
                  ? 'Allow camera access in device settings or choose a photo.'
                  : 'Try again or choose a saved QR code.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _busy ? null : _restartCamera,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _viewfinder(double side) {
    final window = Rect.fromCenter(
      center: Offset(side / 2, side / 2),
      width: side * .78,
      height: side * .78,
    );
    return SizedBox.square(
      dimension: side,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: MobileScanner(
          controller: _camera,
          scanWindow: window,
          onDetect: _onDetect,
          placeholderBuilder: (_) => const Center(
            child: Icon(
              Icons.qr_code_scanner,
              size: 48,
              color: AppColors.textMuted,
            ),
          ),
          errorBuilder: _cameraError,
          overlayBuilder: (_, _) => ScanWindowOverlay(
            controller: _camera,
            scanWindow: window,
            borderRadius: BorderRadius.circular(10),
            borderColor: AppColors.primary,
            color: AppColors.backgroundDeep.withValues(alpha: .6),
          ),
        ),
      ),
    );
  }

  Widget _instructions(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Scan the OBS QR code', style: style.titleLarge),
        const SizedBox(height: 8),
        Text(
          'In OBS Studio, go to Tools → WebSocket Server Settings → Show Connect Info.',
          style: style.bodyMedium?.copyWith(
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _errorMessage!,
              style: style.bodyMedium?.copyWith(color: AppColors.previewAmber),
            ),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy ? null : _pickFromGallery,
          icon: _readingImage
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.photo_library_outlined),
          label: Text(_readingImage ? 'Reading image…' : 'Choose from gallery'),
        ),
        if (!widget.autoConnect) ...[
          const SizedBox(height: 4),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Enter manually'),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('QR scanner'),
        actions: [_cameraControls()],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final wide =
                  bounds.maxWidth >= 520 && bounds.maxWidth > bounds.maxHeight;
              final width = math.min(bounds.maxWidth, wide ? 860.0 : 440.0);
              final side = wide
                  ? math.min(bounds.maxHeight, (width - 24) / 2)
                  : width;
              return Center(
                child: SingleChildScrollView(
                  child: Flex(
                    direction: wide ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _viewfinder(side),
                      const SizedBox.square(dimension: 24),
                      SizedBox(
                        width: wide ? width - side - 24 : width,
                        child: _instructions(context),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
