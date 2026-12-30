import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/updates/update_prompt_coordinator.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/app_update_sheet.dart';

class RootShell extends StatefulWidget {
  const RootShell({
    super.key,
    required this.controller,
    this.now = DateTime.now,
  });

  final AppController controller;
  final DateTime Function() now;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  List<IconData> get _dockIcons => <IconData>[
    Icons.home_rounded,
    Icons.schedule_rounded,
    widget.controller.useBangumi ? Icons.live_tv_rounded : ShioriIcons.anilist,
    Icons.bookmark_rounded,
    Icons.tune_rounded,
  ];

  final _searchFocus = FocusNode();
  final ValueNotifier<int> _shelfPaneNotifier = ValueNotifier<int>(0);
  final List<ScrollController> _tabScrolls = List<ScrollController>.generate(
    5,
    (_) => ScrollController(),
  );
  int _selectedIndex = 0;
  final _visited = <int>{0};

  late List<Widget> _pages;
  late (bool, bool) _mode;
  DateTime? _today;
  Timer? _dayTimer;

  // Home and Schedule stay mounted together. Share one midnight timer and
  // check the wall clock on resume in case the app slept through several days.
  void _scheduleDay() {
    _dayTimer?.cancel();
    final app = widget.controller;
    final day = bangumiDay(widget.now());
    final previous = _today;
    _today = day.date;
    if (_lifecycleState == AppLifecycleState.resumed) {
      _dayTimer = Timer(day.untilTomorrow, _scheduleDay);
    }
    if (previous != null && previous != _today) {
      setState(_buildPages);
      if (app.isMainland) unawaited(app.catalog.refresh());
      unawaited(app.loadSeason(day: _today));
    }
  }

  void _buildPages() {
    final app = widget.controller;
    _mode = (app.isMainland, app.useBangumi);
    _pages = [
      if (app.isMainland)
        BangumiFront(
          controller: app,
          today: _today,
          onHistory: _openShelfHistory,
          onSearch: _openSearch,
        )
      else
        HomeScreen(
          controller: app,
          today: _today,
          onNavigateTab: _openShelfHistory,
          onSearch: _openSearch,
        ),
      if (app.isMainland)
        BangumiCalendar(controller: app, today: _today)
      else
        ScheduleScreen(controller: app),
      if (app.useBangumi)
        BangumiHub(controller: app, embedded: true)
      else
        AniListScreen(controller: app, embedded: true),
      ShelfScreen(
        controller: app,
        onGoDiscover: _openSearch,
        paneNotifier: _shelfPaneNotifier,
      ),
      ShelfScreen(controller: app, settingsOnly: true),
    ];
  }

  void _modeChanged() {
    final app = widget.controller;
    if (_mode == (app.isMainland, app.useBangumi)) return;
    if (_mode.$1 != app.isMainland) _scheduleDay();
    setState(() {
      if (_mode.$1 != app.isMainland && _selectedIndex != 1) _visited.remove(1);
      if (_mode.$2 != app.useBangumi && _selectedIndex != 2) _visited.remove(2);
      _buildPages();
    });
  }

  late final UpdatePromptCoordinator _updateCoordinator;
  late AppLifecycleState _lifecycleState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    _scheduleDay();
    _buildPages();
    widget.controller.addListener(_modeChanged);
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
      _scheduleDay();
      _updateCoordinator.evaluate();
      if (widget.controller.useBangumi) {
        unawaited(widget.controller.bangumi.syncIfNeeded());
      }
    } else {
      _dayTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_modeChanged);
    _updateCoordinator.dispose();
    _searchFocus.dispose();
    _shelfPaneNotifier.dispose();
    for (final c in _tabScrolls) {
      c.dispose();
    }
    super.dispose();
  }

  void _openSearch() {
    if (widget.controller.isMainland) {
      openBangumiSearch(context, widget.controller);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => NouveauPage(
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

  void _onReselectTab(int index) {
    if (index < 0 || index >= _tabScrolls.length) return;
    final controller = _tabScrolls[index];
    if (!controller.hasClients) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    for (final position in controller.positions) {
      if (position.pixels > 0) {
        if (reduceMotion) {
          position.jumpTo(0);
        } else {
          position.animateTo(
            0,
            duration: NouveauMotion.quick,
            curve: NouveauMotion.curve,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return NouveauAdaptiveShell(
      railHeader: ViewingBrand(controller: widget.controller),
      railDecoration: const NouveauSprig(),
      selectedIndex: _selectedIndex,
      onSelect: _onSelectTab,
      onReselect: _onReselectTab,
      icons: _dockIcons,
      labels: [
        context.tr('首页', 'Home'),
        context.tr('放送表', 'Schedule'),
        trackingName(widget.controller),
        context.tr('书签匣', 'Library'),
        context.tr('设置', 'Settings'),
      ],
      // Defer the schedule and discovery requests until the first visit,
      // then keep each tab's filters and scroll position alive.
      pages: [
        for (var i = 0; i < _pages.length; i++)
          _visited.contains(i)
              ? PrimaryScrollController(
                  controller: _tabScrolls[i],
                  child: SafeArea(bottom: false, child: _pages[i]),
                )
              : const SizedBox.shrink(),
      ],
    );
  }
}
