import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/haptics.dart';
import '../../models/connection_state.dart';

/// Modal dialog providing step-by-step connection guides for OBS Studio,
/// Streamlabs, and vMix, along with local network troubleshooting.
class ConnectionGuideDialog extends StatefulWidget {
  final StreamingSoftware? initialSoftware;

  const ConnectionGuideDialog({super.key, this.initialSoftware});

  static Future<void> show(
    BuildContext context, {
    StreamingSoftware? initialSoftware,
  }) {
    Haptics.selection();
    return showDialog(
      context: context,
      builder: (ctx) => ConnectionGuideDialog(initialSoftware: initialSoftware),
    );
  }

  @override
  State<ConnectionGuideDialog> createState() => _ConnectionGuideDialogState();
}

class _ConnectionGuideDialogState extends State<ConnectionGuideDialog> {
  late int _selectedTab; // 0: OBS, 1: SLOBS, 2: vMix, 3: Network Tips

  @override
  void initState() {
    super.initState();
    if (widget.initialSoftware == StreamingSoftware.streamlabs) {
      _selectedTab = 1;
    } else if (widget.initialSoftware == StreamingSoftware.vmix) {
      _selectedTab = 2;
    } else {
      _selectedTab = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    const tabs = ['OBS', 'Streamlabs', 'vMix', 'Network'];
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Connection guide',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const CloseButton(),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey(_selectedTab),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (i, tab) in tabs.indexed)
                          ChoiceChip(
                            selected: i == _selectedTab,
                            showCheckmark: false,
                            label: Text(tab),
                            onSelected: (_) {
                              Haptics.selection();
                              setState(() => _selectedTab = i);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildCurrentTabContent(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCurrentTabContent() {
    switch (_selectedTab) {
      case 0:
        return _buildObsGuide();
      case 1:
        return _buildStreamlabsGuide();
      case 2:
        return _buildVmixGuide();
      case 3:
      default:
        return _buildNetworkGuide();
    }
  }

  Widget _buildObsGuide() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInfoBanner(
          icon: Icons.info_outline_rounded,
          title: 'Built-in WebSocket v5',
          description: 'OBS Studio v28.0 and above includes WebSocket server support natively without installing any 3rd-party plugins.',
        ),
        const SizedBox(height: 14),
        _buildStep(
          stepNumber: '1',
          title: 'Open OBS Studio on your PC or Mac',
          detail: 'For a local connection, join the same network as your computer. For remote access, see Network.',
        ),
        _buildStep(
          stepNumber: '2',
          title: 'Navigate to WebSocket Server Settings',
          detail: 'In the top menu bar, click on:',
          pillHighlight: 'Tools  >  WebSocket Server Settings',
        ),
        _buildStep(
          stepNumber: '3',
          title: 'Enable the WebSocket Server',
          detail: 'Check the box labeled "Enable WebSocket server". Default Server Port is 4455.',
          pillHighlight: 'Server Port: 4455',
        ),
        _buildStep(
          stepNumber: '4',
          title: 'Authentication & QR Code',
          detail: 'If "Enable Authentication" is checked, note or generate your Server Password. Click "Show Connect Info" to view the QR code on your PC monitor.',
        ),
        _buildStep(
          stepNumber: '5',
          title: 'Connect Instantly',
          detail: 'In this app, tap "Scan OBS QR code" to fill in the connection details, or type your computer\'s IP address and tap Connect.',
        ),
      ],
    );
  }

  Widget _buildStreamlabsGuide() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInfoBanner(
          icon: Icons.live_tv_rounded,
          title: 'Streamlabs Remote Access',
          description: 'Streamlabs utilizes the WebSocket v5 protocol for remote controller interaction.',
        ),
        const SizedBox(height: 14),
        _buildStep(
          stepNumber: '1',
          title: 'Launch Streamlabs',
          detail: 'Ensure Streamlabs is running on your streaming computer.',
        ),
        _buildStep(
          stepNumber: '2',
          title: 'Open Remote Settings',
          detail: 'Click the Settings gear icon in the bottom-left corner, then go to:',
          pillHighlight: 'Settings  >  Remote Control / API',
        ),
        _buildStep(
          stepNumber: '3',
          title: 'Verify WebSocket Port & Token',
          detail: 'Confirm WebSocket is enabled on port 4455. If a password or API token is generated, copy it.',
          pillHighlight: 'Default Port: 4455',
        ),
        _buildStep(
          stepNumber: '4',
          title: 'Connect From Mobile',
          detail: 'Select the "Streamlabs" tab in this app, enter your PC\'s local IP address and password, then tap Connect.',
        ),
      ],
    );
  }

  Widget _buildVmixGuide() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInfoBanner(
          icon: Icons.videocam_rounded,
          title: 'vMix Web Controller (REST/XML API)',
          description: 'vMix provides built-in HTTP Web Controller and API access directly on Windows.',
        ),
        const SizedBox(height: 14),
        _buildStep(
          stepNumber: '1',
          title: 'Open vMix on your Windows PC',
          detail: 'Ensure your project is loaded with your camera inputs and scenes.',
        ),
        _buildStep(
          stepNumber: '2',
          title: 'Access Web Controller Settings',
          detail: 'In the top-right toolbar of vMix, click on:',
          pillHighlight: 'Settings  >  Web Controller',
        ),
        _buildStep(
          stepNumber: '3',
          title: 'Enable Web Controller',
          detail: 'Check the "Enabled" box. Notice the default port number 8088 and the displayed local URL (e.g. http://192.168.1.xxx:8088).',
          pillHighlight: 'Default Port: 8088',
        ),
        _buildStep(
          stepNumber: '4',
          title: 'Authentication (Optional)',
          detail: 'Leave username/password empty for fast local control, or configure authentication if desired.',
        ),
        _buildStep(
          stepNumber: '5',
          title: 'Connect From Mobile',
          detail: 'In this app, select the "vMix" tab, enter your vMix PC\'s local IP address, and tap Connect.',
        ),
      ],
    );
  }

  Widget _buildNetworkGuide() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInfoBanner(
          icon: Icons.wifi_rounded,
          title: 'Connect over the internet without a VPN',
          description: 'For free OBS access, run cloudflared tunnel --url http://127.0.0.1:4455 on the computer. In this app choose Cloudflare > Quick Tunnel (free), paste the generated URL, and enter your OBS WebSocket password. Enable authentication in OBS and keep the terminal open. No domain or Access credentials are needed. The URL changes when the tunnel restarts. For permanent OBS or vMix access, choose Cloudflare Access and configure a protected hostname and Service Auth credentials. No router port forwarding is needed.',
        ),
        const SizedBox(height: 14),
        _buildInfoBanner(
          icon: Icons.wifi_rounded,
          title: 'Local Network Requirements',
          description: 'Your mobile device and PC must be on the same local network subnet (same Wi-Fi router).',
        ),
        const SizedBox(height: 14),
        _buildStep(
          stepNumber: '1',
          title: 'Find your PC\'s Local IP Address',
          detail: 'On Windows:\n• Press Win + R, type "cmd", and hit Enter.\n• Type "ipconfig" and look for "IPv4 Address" (e.g. 192.168.1.150).\n\nOn macOS:\n• Open System Settings > Wi-Fi > Details, or run "ipconfig getifaddr en0" in Terminal.',
          pillHighlight: 'e.g. 192.168.1.xxx',
        ),
        _buildStep(
          stepNumber: '2',
          title: 'Avoid "Guest" Wi-Fi Networks',
          detail: 'Guest networks often enable "Client Isolation", which blocks communication between devices. Always use your primary private Wi-Fi network.',
        ),
        _buildStep(
          stepNumber: '3',
          title: 'Check Windows Defender Firewall',
          detail: 'If the app fails to connect, ensure OBS or vMix has permission to accept incoming connections on Private networks, or temporarily allow TCP port 4455 / 8088.',
        ),
        _buildStep(
          stepNumber: '4',
          title: 'Use Auto-Discovery (Scan LAN)',
          detail: 'In Quick Connect, tap "Scan LAN" to let the app automatically search your subnet for running OBS instances.',
        ),
      ],
    );
  }

  Widget _buildInfoBanner({
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          description,
          style: Theme.of(context).dialogTheme.contentTextStyle,
        ),
      ],
    );
  }

  Widget _buildStep({
    required String stepNumber,
    required String title,
    required String detail,
    String? pillHighlight,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$stepNumber. $title', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Text(detail, style: theme.dialogTheme.contentTextStyle),
          if (pillHighlight != null)
            Text(
              pillHighlight,
              style: theme.textTheme.labelLarge?.copyWith(
                color: AppColors.primary,
              ),
            ),
        ],
      ),
    );
  }
}
