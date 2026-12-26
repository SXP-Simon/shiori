import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/updates/update_prompt_coordinator.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/app_update_sheet.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  static const List<IconData> _dockIcons = <IconData>[
    Icons.home_rounded,
    Icons.schedule_rounded,
    ShioriIcons.anilist,
    Icons.bookmark_rounded,
    Icons.tune_rounded,
  ];

  final _searchFocus = FocusNode();
  final ValueNotifier<int> _shelfPaneNotifier = ValueNotifier<int>(0);
  int _selectedIndex = 0;
  final _visited = <int>{0};

  late final List<Widget> _pages;
  late final UpdatePromptCoordinator _updateCoordinator;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pages = <Widget>[
      HomeScreen(
        controller: widget.controller,
        onNavigateTab: _openShelfHistory,
        onSearch: _openSearch,
      ),
      ScheduleScreen(controller: widget.controller),
      AniListScreen(controller: widget.controller, embedded: true),
      ShelfScreen(
        controller: widget.controller,
        onGoDiscover: _openSearch,
        paneNotifier: _shelfPaneNotifier,
      ),
      ShelfScreen(controller: widget.controller, settingsOnly: true),
    ];
    _updateCoordinator = UpdatePromptCoordinator(
      controller: widget.controller.updates,
      ready: () {
        if (!mounted || _lifecycleState != AppLifecycleState.resumed) {
          return false;
        }
        final route = ModalRoute.of(context);
        return route != null && route.isCurrent;
      },
      present: (_) => showAppUpdateSheet(context, widget.controller.updates),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      _updateCoordinator.evaluate();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updateCoordinator.dispose();
    _searchFocus.dispose();
    _shelfPaneNotifier.dispose();
    super.dispose();
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => Scaffold(
          backgroundColor: Theme.of(routeContext).colorScheme.surface,
          body: SafeArea(
            bottom: false,
            child: DiscoverScreen(
              controller: widget.controller,
              searchFocus: _searchFocus,
              showBackButton: true,
            ),
          ),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _openShelfHistory() {
    _shelfPaneNotifier.value = 1;
    _onSelectTab(3);
  }

  void _onSelectTab(int index) {
    if (index == _selectedIndex) return;
    _searchFocus.unfocus();
    setState(() {
      _visited.add(index);
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return NouveauAdaptiveShell(
      railHeader: const ShioriWordmark(),
      railDecoration: const NouveauSprig(),
      selectedIndex: _selectedIndex,
      onSelect: _onSelectTab,
      icons: _dockIcons,
      labels: [
        context.tr('首页', 'Home'),
        context.tr('放送表', 'Schedule'),
        'AniList',
        context.tr('书签匣', 'Library'),
        context.tr('设置', 'Settings'),
      ],
      // Defer the schedule and discovery requests until the first visit,
      // then keep each tab's filters and scroll position alive.
      pages: [
        for (var i = 0; i < _pages.length; i++)
          _visited.contains(i)
              ? SafeArea(bottom: false, child: _pages[i])
              : const SizedBox.shrink(),
      ],
    );
  }
}
