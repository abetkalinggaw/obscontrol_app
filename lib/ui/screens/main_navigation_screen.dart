import 'package:flutter/material.dart';

import '../../core/utils/haptics.dart';
import 'audio_mixer_screen.dart';
import 'connection_settings_screen.dart';
import 'home_screen.dart';
import 'live_screen.dart';

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _index = 0;
  bool _fullscreen = false;

  void _toggleFullscreen() => setState(() => _fullscreen = !_fullscreen);

  void _select(int index) {
    if (_index == index) return;
    Haptics.selection();
    setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_fullscreen) {
          _toggleFullscreen();
        } else {
          _select(0);
        }
      },
      child: Scaffold(
        body: SafeArea(
          bottom: _fullscreen,
          child: IndexedStack(
            index: _index,
            children: [
              HomeScreen(
                openLive: () => _select(1),
                openAudio: () => _select(2),
              ),
              LiveScreen(
                visible: _index == 1,
                monitor: _fullscreen,
                onToggleFullscreen: _toggleFullscreen,
              ),
              const AudioMixerScreen(),
              const ConnectionSettingsScreen(),
            ],
          ),
        ),
        bottomNavigationBar: _fullscreen
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _select,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home_rounded),
                    label: 'Home',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.live_tv_rounded),
                    label: 'Live',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.graphic_eq_rounded),
                    label: 'Audio',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings_rounded),
                    label: 'Settings',
                  ),
                ],
              ),
      ),
    );
  }
}
