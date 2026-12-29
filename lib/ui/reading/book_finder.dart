import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/reading/komga_screen.dart';
import 'package:shiori/ui/reading/opds_screen.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// No third-party lookups until the user chooses a destination. Keep account
/// actions on the original detail page, independent of the selected edition.
class BookFinderButton extends StatelessWidget {
  const BookFinderButton({
    super.key,
    required this.controller,
    required this.title,
  });

  final AppController controller;
  final ReadingTitle title;

  Future<void> _find(BuildContext context) async {
    var query = title.names.first;
    final trackerTarget = ReadingTrackerTarget(title: title);
    final open = await showNouveauGlassBottomSheet<VoidCallback>(
      context: context,
      title: context.tr('找书', 'Find book'),
      titleIcon: Icons.menu_book_rounded,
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
              PrismSectionHeader(
                title: sheet.tr('自备书库与本机阅读', 'Self-hosted & local reading'),
              ),
              const SizedBox(height: 6),
              PrismGroupedCard(
                children: [
                  destination(
                    sheet.tr('OPDS 通用书库', 'OPDS catalog'),
                    sheet.tr(
                      '支持 Kavita、Calibre-Web、Suwayomi 与公共书库，直读 EPUB/CBZ',
                      'Kavita, Calibre-Web, Suwayomi and public catalogs',
                    ),
                    Icons.rss_feed_rounded,
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => OpdsLibraryScreen(
                          initialQuery: query,
                          controller: controller,
                          trackerTarget: trackerTarget,
                        ),
                      ),
                    ),
                  ),
                  destination(
                    sheet.tr('Komga 自建书库', 'Komga library'),
                    sheet.tr(
                      '按权限检索系列、单册并在应用内直读或续读',
                      'Search series, volumes and read in app when permitted',
                    ),
                    Icons.dns_outlined,
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => KomgaLibraryScreen(
                          initialQuery: query,
                          controller: controller,
                          trackerTarget: trackerTarget,
                        ),
                      ),
                    ),
                  ),
                  destination(
                    sheet.tr('本机 EPUB 轻小说', 'Local EPUB reader'),
                    sheet.tr(
                      '目录锚点、注音插图排版与按段续读',
                      'TOC anchors, ruby furigana, images and resume',
                    ),
                    Icons.auto_stories_outlined,
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => EpubReaderScreen(
                          controller: controller,
                          trackerTarget: trackerTarget,
                        ),
                      ),
                    ),
                  ),
                  destination(
                    sheet.tr('本机 CBZ 漫画', 'Local CBZ reader'),
                    sheet.tr(
                      '单页翻页、条漫适宽阅读与本机断点续读',
                      'Single-page flip, webtoon strip and local resume',
                    ),
                    Icons.collections_bookmark_outlined,
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => CbzReaderScreen(
                          controller: controller,
                          trackerTarget: trackerTarget,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              PrismSectionHeader(
                title: sheet.tr('跨站书目与正版试读', 'Cross-catalog & storefronts'),
              ),
              const SizedBox(height: 6),
              PrismGroupedCard(
                children: [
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
    icon: Icons.menu_book_rounded,
    iconColor: Theme.of(context).colorScheme.primary,
    label: context.tr('找书', 'Find book'),
    onTap: () => _find(context),
  );
}
