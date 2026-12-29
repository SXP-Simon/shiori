import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/scene_search.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';

String _time(Duration d) {
  String pad(int n) => n.toString().padLeft(2, '0');
  final hours = d.inHours == 0 ? '' : '${d.inHours}:';
  return '$hours${pad(d.inMinutes.remainder(60))}:${pad(d.inSeconds.remainder(60))}';
}

class SceneMatchCard extends StatelessWidget {
  const SceneMatchCard({
    super.key,
    required this.controller,
    required this.match,
    required this.preview,
    required this.bangumi,
  });

  final AppController controller;
  final SceneMatch match;
  final MemoryImage preview;
  final bool bangumi;

  String _title(BuildContext context) => [
    if (controller.titleLanguage == TitleLanguage.jp) match.titleNative,
    if (context.isChinese) match.titleChinese,
    match.titleEnglish,
    match.titleRomaji,
    match.title,
  ].firstWhere((v) => v.isNotEmpty);

  void _aniList(BuildContext context) {
    final title = _title(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AniListMediaDetailScreen(
          controller: controller,
          mediaId: match.anilistId,
          initialTitle: title,
        ),
      ),
    );
  }

  Future<void> _bangumi(BuildContext context) async {
    // Check both identifiers against the local catalog. Split seasons can
    // conflict, so fall back to a title search instead of guessing an ID.
    final row = await controller.catalog.index.find(
      aniList: match.anilistId,
      mal: match.malId,
    );
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (row != null) {
      await openBgmSubject(context, controller, row.subject);
    } else {
      final title = match.titleNative.isNotEmpty
          ? match.titleNative
          : _title(context);
      await openBangumiSearch(
        context,
        controller,
        focus: false,
        initialQuery: title,
      );
    }
  }

  void _sources(BuildContext context) {
    final query = [
      match.titleEnglish,
      match.titleRomaji,
      match.titleNative,
      match.title,
    ].firstWhere((name) => name.isNotEmpty);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NouveauPage(
          body: SafeArea(
            bottom: false,
            child: DiscoverScreen(
              controller: controller,
              showBackButton: true,
              initialQuery: query,
              aniListOrigin: (id: match.anilistId, malId: match.malId),
            ),
          ),
        ),
      ),
    );
  }

  void _compare(BuildContext context) {
    showNouveauSceneComparison(
      context: context,
      title: _title(context),
      preview: preview,
      imageUrl: match.imageUrl,
      closeTooltip: context.tr('关闭', 'Close'),
      previewCaption: context.tr('你的截图', 'Your screenshot'),
      resultCaption: 'trace.moe · ${_time(match.at)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final title = _title(context);
    final confidence = '${(match.similarity * 100).toStringAsFixed(1)}%';
    final episode = match.episodeLabel;
    final time = _time(match.at);
    final scene = [
      if (episode.isNotEmpty)
        match.episodeNumber != null
            ? context.tr('第 $episode 集', 'Episode $episode')
            : episode,
      time,
    ].join(' · ');

    final aniList = NouveauTheaterRoutePill(
      label: 'AniList',
      icon: Icons.open_in_new_rounded,
      iconColor: palette.accentInk,
      highlighted: !bangumi,
      onTap: () => _aniList(context),
    );
    final bgm = NouveauTheaterRoutePill(
      label: 'Bangumi',
      icon: Icons.live_tv_outlined,
      iconColor: palette.accentInk,
      highlighted: bangumi,
      onTap: () => _bangumi(context),
    );

    return NouveauSceneMatchCard(
      title: title,
      imageUrl: match.imageUrl,
      scene: scene,
      similarityLabel: context.tr('相似度 $confidence', '$confidence similarity'),
      lowConfidence: match.similarity < .9,
      compareTooltip: context.tr('对照画面', 'Compare frames'),
      onCompare: match.imageUrl.isEmpty ? null : () => _compare(context),
      actions: [
        if (bangumi) bgm,
        aniList,
        if (!bangumi) bgm,
        if (!controller.isMainland && match.titles.isNotEmpty)
          NouveauTheaterRoutePill(
            icon: Icons.search_rounded,
            iconColor: palette.accentInk,
            label: context.tr('搜片源', 'Find streams'),
            onTap: () => _sources(context),
          ),
      ],
    );
  }
}

typedef SceneMatchSkeleton = NouveauSceneMatchSkeleton;
