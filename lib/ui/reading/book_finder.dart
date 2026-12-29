import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/narou_client.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/reading/narou_screen.dart';
import 'package:shiori/ui/reading/ranobedb_screen.dart';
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
              if (title.edition case final work?)
                destination(
                  switch (work.name) {
                    'カクヨム' => sheet.tr(work.name, 'Kakuyomu'),
                    '小説家になろう' => sheet.tr(work.name, 'Shōsetsuka ni Narō'),
                    _ => work.name,
                  },
                  title.format == ReadingFormat.manga
                      ? sheet.tr(
                          'Bangumi 所列中文漫画，原站可能有阅读限制',
                          'Chinese edition listed by Bangumi. Access may be limited.',
                        )
                      : sheet.tr(
                          'Bangumi 所列日文网络版，原站可能已下架',
                          'Japanese web novel listed by Bangumi. It may no longer be available.',
                        ),
                  Icons.menu_book_rounded,
                  () => ShioriShare.openWithFeedback(context, work.url),
                  external: true,
                ),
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
                  if (title.format != ReadingFormat.manga)
                    () {
                      final ncode = NarouClient.extractNcodeFromUrl(
                        title.edition?.url,
                      );
                      final hasEditionRow = title.edition?.name == '小説家になろう';
                      return destination(
                        hasEditionRow
                            ? sheet.tr('なろう进度与跳话', 'Narō episodes & progress')
                            : sheet.tr('小説家になろう', 'Shōsetsuka ni Narō'),
                        ncode != null
                            ? sheet.tr(
                                '按已核验的 N 码查看连载进度并跳话',
                                'Check progress and jump episodes by N-code',
                              )
                            : sheet.tr(
                                '查询全年龄公开连载进度并直达指定话数',
                                'Check all-ages serialization progress and jump to an episode',
                              ),
                        Icons.format_list_numbered_rounded,
                        () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => NarouScreen(
                              title: title.withName(query),
                              initialNcode: ncode,
                            ),
                          ),
                        ),
                      );
                    }(),
                  if (title.format != ReadingFormat.manga)
                    destination(
                      'RanobeDB',
                      sheet.tr(
                        '核对轻小说文库版分卷、发售日与编号',
                        'Check bunko volumes, release dates, and IDs',
                      ),
                      Icons.auto_stories_outlined,
                      () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) =>
                              RanobeDbScreen(title: title.withName(query)),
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
