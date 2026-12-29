import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/mangaupdates_client.dart';
import 'package:shiori/data/reading/mangaupdates_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/mangaupdates_screen.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// No third-party lookups until the user chooses a destination. Keep account
/// actions on the original detail page, independent of the selected edition.
class BookFinderButton extends StatelessWidget {
  const BookFinderButton({
    super.key,
    required this.controller,
    required this.title,
    this.mangaUpdatesClient,
    this.mangaUpdatesHistory,
  });

  final AppController controller;
  final ReadingTitle title;
  final MangaUpdatesClient? mangaUpdatesClient;
  final MangaUpdatesHistory? mangaUpdatesHistory;

  Future<void> _find(BuildContext context) async {
    var query = title.names.first;
    final open = await showNouveauGlassBottomSheet<VoidCallback>(
      context: context,
      title: title.animeHint
          ? context.tr('原作核对', 'Source book')
          : context.tr('找书', 'Find book'),
      titleIcon: title.animeHint
          ? Icons.auto_stories_rounded
          : Icons.menu_book_rounded,
      child: StatefulBuilder(
        builder: (sheet, update) {
          Widget destination(
            String name,
            String description,
            IconData icon,
            VoidCallback action, {
            bool external = false,
          }) => PrismListRow(
            titleMaxLines: null,
            subtitleMaxLines: null,
            leading: PrismGlyphBadge(icon: icon),
            title: name,
            subtitle: description,
            trailing: Icon(
              external
                  ? Icons.open_in_new_rounded
                  : Icons.chevron_right_rounded,
              size: 18,
            ),
            onTap: () => Navigator.pop(sheet, action),
          );

          final mangaUpdatesRow = destination(
            'MangaUpdates',
            sheet.tr(
              '核对版本、连载状态与动画起止卷话',
              'Check editions, status & anime chapter range',
            ),
            Icons.fact_check_outlined,
            () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => MangaUpdatesScreen(
                  title: title,
                  initialQuery: query,
                  client: mangaUpdatesClient,
                  history: mangaUpdatesHistory,
                ),
              ),
            ),
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title.names.length > 1)
                PrismListRow(
                  titleMaxLines: null,
                  subtitleMaxLines: null,
                  title: query,
                  subtitle: sheet.tr('切换书名或别名', 'Choose another title'),
                  trailing: const Icon(Icons.unfold_more_rounded),
                  onTap: () async {
                    final choice = await showReadingTitlePicker(
                      sheet,
                      names: title.names,
                      selected: query,
                    );
                    if (sheet.mounted && choice != null) {
                      update(() => query = choice);
                    }
                  },
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    query,
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                ),
              if (title.animeHint) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: NouveauNoticeBanner(
                    icon: Icons.info_outline_rounded,
                    message: sheet.tr(
                      '按标题检索原作信息，动画起止卷话以 MangaUpdates 详情为准。',
                      'Lookup uses title hints only. Verify the edition before relying on anime cutoffs.',
                    ),
                  ),
                ),
              ],
              PrismGroupedCard(
                children: [
                  if (title.animeHint) mangaUpdatesRow,
                  if (title.bangumiId == null)
                    destination(
                      'Bangumi',
                      sheet.tr('在书籍条目中搜索', 'Search the book catalog'),
                      Icons.local_library_outlined,
                      () => openBangumiSearch(
                        context,
                        controller,
                        type: 1,
                        initialQuery: query,
                        focus: false,
                      ),
                    )
                  else
                    destination(
                      'AniList',
                      title.format == ReadingFormat.novel
                          ? sheet.tr('搜索小说', 'Search novels')
                          : sheet.tr('搜索漫画和小说', 'Search manga and novels'),
                      Icons.local_library_outlined,
                      () => pushAniListPage(
                        context,
                        AniListPageScaffold(
                          title: context.tr(
                            'AniList 发现',
                            'Discover on AniList',
                          ),
                          child: AniListDiscover(
                            controller: controller,
                            initialKind: AniListKind.manga,
                            initialQuery: {
                              'search': query,
                              if (title.format == ReadingFormat.novel)
                                'format': 'NOVEL',
                            },
                          ),
                        ),
                      ),
                    ),
                  if (!title.animeHint) mangaUpdatesRow,
                  if (!title.animeHint)
                    destination(
                      sheet.tr('本机 CBZ 阅读', 'Local CBZ reader'),
                      sheet.tr(
                        '打开本机压缩包，支持翻页、条漫与续读',
                        'Open a local comic archive with flip, strip & resume',
                      ),
                      Icons.folder_zip_outlined,
                      () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => CbzReaderScreen(title: query),
                        ),
                      ),
                    ),
                  destination(
                    // Permit a line break at the star on narrow screens.
                    'BOOK☆\u200bWALKER',
                    sheet.tr(
                      '前往日本书店查找原版和试读',
                      'Find editions and previews in the Japanese store',
                    ),
                    Icons.storefront_outlined,
                    () => ShioriShare.openWithFeedback(
                      context,
                      Uri.https('bookwalker.jp', '/search/', {
                        'word': query,
                      }).toString(),
                    ),
                    external: true,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    if (context.mounted && ModalRoute.of(context)?.isCurrent != false) {
      open?.call();
    }
  }

  @override
  Widget build(BuildContext context) => NouveauTheaterRoutePill(
    icon: title.animeHint
        ? Icons.auto_stories_rounded
        : Icons.menu_book_rounded,
    iconColor: Theme.of(context).colorScheme.primary,
    label: title.animeHint
        ? context.tr('原作核对', 'Source book')
        : context.tr('找书', 'Find book'),
    onTap: () => _find(context),
  );
}
