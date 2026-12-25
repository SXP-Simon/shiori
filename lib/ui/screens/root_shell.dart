import 'package:flutter/material.dart';

import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/prism_glass_bar.dart';

class RootShell extends StatefulWidget {
  const RootShell({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  static const List<IconData> _dockIcons = <IconData>[
    Icons.home_rounded,
    Icons.schedule_rounded,
    Icons.explore_rounded,
    Icons.bookmark_rounded,
    Icons.tune_rounded,
  ];

  static const List<String> _dockLabels = <String>[
    '首页',
    '放送表',
    '探索',
    '书签匣',
    '设置',
  ];

  final ValueNotifier<int> _shelfPaneNotifier = ValueNotifier<int>(0);
  int _selectedIndex = 0;

  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _pages = <Widget>[
      HomeScreen(
        controller: widget.controller,
        onNavigateTab: _openShelfHistory,
      ),
      ScheduleScreen(controller: widget.controller),
      DiscoverScreen(controller: widget.controller),
      ShelfScreen(
        controller: widget.controller,
        onGoDiscover: () => _onSelectTab(2),
        paneNotifier: _shelfPaneNotifier,
      ),
      ShelfScreen(
        controller: widget.controller,
        settingsOnly: true,
      ),
    ];
  }

  @override
  void dispose() {
    _shelfPaneNotifier.dispose();
    super.dispose();
  }

  void _openShelfHistory() {
    _shelfPaneNotifier.value = 1;
    _onSelectTab(3);
  }

  void _onSelectTab(int index) {
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final duration = disableMotion
        ? Duration.zero
        : const Duration(milliseconds: 420);

    return Scaffold(
      extendBody: true,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 840;

          final content = IndexedStack(
            index: _selectedIndex,
            children: List<Widget>.generate(_pages.length, (index) {
              final active = index == _selectedIndex;
              return AnimatedOpacity(
                opacity: active ? 1.0 : 0.0,
                duration: duration,
                curve: NouveauMotion.curve,
                child: AnimatedSlide(
                  offset: active ? Offset.zero : const Offset(0, 0.012),
                  duration: duration,
                  curve: NouveauMotion.curve,
                  child: _pages[index],
                ),
              );
            }),
          );

          return Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.only(left: isWide ? 86 : 0),
                child: content,
              ),
              if (isWide)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: SafeArea(
                    child: Center(
                      child: PrismGlassDock(
                        selectedIndex: _selectedIndex,
                        onSelect: _onSelectTab,
                        icons: _dockIcons,
                        labels: _dockLabels,
                        vertical: true,
                      ),
                    ),
                  ),
                )
              else
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: PrismGlassDock(
                        selectedIndex: _selectedIndex,
                        onSelect: _onSelectTab,
                        icons: _dockIcons,
                        labels: _dockLabels,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
