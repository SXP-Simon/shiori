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
        builder: (_) => Scaffold(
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

  Widget _frame() => AspectRatio(
    aspectRatio: 16 / 9,
    child: NouveauNetworkImage(
      url: match.imageUrl,
      fit: BoxFit.contain,
      borderRadius: BorderRadius.circular(12),
      placeholder: const Center(child: Icon(Icons.movie_filter_outlined)),
    ),
  );

  void _compare(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _title(dialog),
                        style: Theme.of(dialog).textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(dialog),
                      tooltip: dialog.tr('关闭', 'Close'),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (_, box) {
                    final source = Column(
                      children: [
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image(image: preview, fit: BoxFit.contain),
                          ),
                        ),
                        Text(dialog.tr('你的截图', 'Your screenshot')),
                      ],
                    );
                    final result = Column(
                      children: [
                        _frame(),
                        Text('trace.moe · ${_time(match.at)}'),
                      ],
                    );
                    return box.maxWidth > 560
                        ? Row(
                            children: [
                              Expanded(child: source),
                              const SizedBox(width: 14),
                              Expanded(child: result),
                            ],
                          )
                        : Column(
                            children: [
                              source,
                              const SizedBox(height: 14),
                              result,
                            ],
                          );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final type = Theme.of(context).textTheme;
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

    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: type.titleSmall,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        Text(
          scene,
          style: type.bodySmall?.copyWith(
            color: palette.scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('相似度 $confidence', '$confidence similarity'),
          style: type.labelMedium?.copyWith(
            color: match.similarity < .9 ? palette.brassInk : palette.accentInk,
          ),
        ),
      ],
    );
    final picture = Tooltip(
      message: context.tr('对照画面', 'Compare frames'),
      child: PrismPress(
        onTap: match.imageUrl.isNotEmpty ? () => _compare(context) : null,
        borderRadius: BorderRadius.circular(12),
        child: _frame(),
      ),
    );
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

    return Container(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: palette.scheme.surfaceContainerLow,
        border: Border.all(color: palette.hairline),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MatchRow(picture: picture, caption: caption),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            children: [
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
          ),
        ],
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({required this.picture, required this.caption});
  final Widget picture;
  final Widget caption;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 264 ||
          box.maxWidth < 420 &&
              MediaQuery.textScalerOf(context).scale(14) > 20) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [picture, const SizedBox(height: 12), caption],
        );
      }
      return Row(
        children: [
          SizedBox(width: (box.maxWidth * .42).clamp(96, 218), child: picture),
          const SizedBox(width: 12),
          Expanded(child: caption),
        ],
      );
    },
  );
}

class SceneMatchSkeleton extends StatelessWidget {
  const SceneMatchSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(14, 26, 14, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _MatchRow(
          picture: AspectRatio(
            aspectRatio: 16 / 9,
            child: NouveauStreamingShimmer(radius: 12),
          ),
          caption: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NouveauSkeletonLine(fraction: .84, height: 16),
              SizedBox(height: 10),
              NouveauSkeletonLine(fraction: .6, height: 13),
              SizedBox(height: 8),
              NouveauSkeletonLine(fraction: .45, height: 12),
            ],
          ),
        ),
        SizedBox(height: 12),
        NouveauStreamingShimmer(width: 204, height: 32, radius: 16),
      ],
    ),
  );
}
