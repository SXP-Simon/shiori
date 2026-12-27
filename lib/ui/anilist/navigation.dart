import 'package:flutter/material.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';

import 'catalog.dart';
import 'common.dart';
import 'community.dart';
import 'discover.dart';
import 'profile.dart';
import 'notifications.dart';
import 'user.dart';

Future<void> pushAniListPage(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

Widget aniListRefPage(
  AppController controller,
  AniListRef ref, {
  String section = '',
  AniListStatsSelection? stats,
}) {
  if (ref.kind.isMedia) {
    final tab = AniListMediaTab.values
        .where((t) => t.name == section)
        .firstOrNull;
    if (tab != null) {
      return AniListMediaSectionScreen(
        controller: controller,
        media: ref,
        tab: tab,
      );
    }
    return AniListMediaDetailScreen(
      controller: controller,
      mediaId: ref.id,
      initialTitle: ref.name,
      initialCoverUrl: ref.imageUrl,
      initialKind: ref.kind,
    );
  }
  if (ref.kind == AniListKind.user) {
    return AniListUserScreen(
      controller: controller,
      initial: ref,
      section: section,
      initialStats: stats,
    );
  }
  return AniListProfileScreen(controller: controller, initial: ref);
}

Future<void> openAniListRef(
  BuildContext context,
  AppController controller,
  AniListRef ref, {
  String section = '',
}) =>
    pushAniListPage(context, aniListRefPage(controller, ref, section: section));

Widget aniListLinkPage(AppController controller, AniListLink link) {
  Widget section(String zh, String en, {required Widget child}) => Builder(
    builder: (context) =>
        AniListPageScaffold(title: context.tr(zh, en), child: child),
  );
  switch (link.page) {
    case 'review':
      return AniListReviewScreen(controller: controller, id: link.id!);
    case 'activity':
    case 'thread':
      return AniListDiscussionScreen(
        controller: controller,
        id: link.id!,
        thread: link.page == 'thread',
        commentId: link.commentId,
      );
    case 'notifications':
      return AniListNotificationsScreen(controller: controller);
    case 'recommendations':
      return section(
        '社区推荐',
        'Community picks',
        child: AniListRecommendations(controller: controller),
      );
    case 'reviews':
      return section(
        '长评',
        'Reviews',
        child: AniListReviews(controller: controller),
      );
    case 'forum':
      return section(
        '讨论串',
        'Threads',
        child: AniListThreads(
          controller: controller,
          newest: link.section == 'new',
          initialSearch: link.query['search'] ?? '',
          initialCategory: link.query['category'] ?? '',
        ),
      );
    case 'social':
    case 'home':
      return section(
        '社区',
        'Community',
        child: AniListFeed(controller: controller),
      );
    case 'search':
      return section(
        'AniList 发现',
        'Discover on AniList',
        child: AniListDiscover(
          controller: controller,
          initialKind: AniListKind.values.byName(link.name),
          initialSection: link.section,
          initialQuery: link.query,
        ),
      );
    default:
      return aniListRefPage(
        controller,
        AniListRef(
          kind: AniListKind.values.byName(link.page),
          id: link.id ?? 0,
          name: link.name,
        ),
        section: link.section,
        stats: link.stats,
      );
  }
}

Future<void> openAniListUrl(
  BuildContext context,
  AppController controller,
  String url,
) async {
  final link = AniListLink.parse(url, relative: true);
  if (link != null) {
    await pushAniListPage(context, aniListLinkPage(controller, link));
    return;
  }
  await ShioriShare.openWithFeedback(context, url);
}
