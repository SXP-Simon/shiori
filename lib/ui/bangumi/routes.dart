import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';

Widget bangumiPage(AppController app, BangumiLink link) => switch (link.page) {
  'index' => BgmIndexPage(controller: app, id: link.id),
  'calendar' => Builder(
    builder: (context) => BgmScaffold(
      title: context.tr('每日放送', 'Broadcast schedule'),
      url: 'https://bgm.tv/calendar',
      child: BangumiCalendar(controller: app),
    ),
  ),
  'search' => Builder(
    builder: (context) => BgmScaffold(
      title: context.tr('探索 Bangumi', 'Explore Bangumi'),
      child: BgmBrowse(controller: app, initialQuery: link.key),
    ),
  ),
  'group' when const {'all', 'discover', ''}.contains(link.key) =>
    BgmGroupsPage(controller: app),
  'group' => BgmGroupPage(controller: app, name: link.key),
  'groupTopic' => BgmGroupTopicPage(
    controller: app,
    id: link.id,
    highlightPostId: link.postId,
  ),
  'ep' =>
    link.postId != null
        ? BgmComments(
            controller: app,
            episode: BangumiEpisode(id: link.id, subjectId: 0),
            highlightPostId: link.postId,
          )
        : BgmEpisodePage(controller: app, id: link.id),
  'user' => BgmUserPage(
    controller: app,
    username: link.key,
    initialSection: link.section,
  ),
  'person' || 'character' =>
    link.postId != null
        ? BgmComments(
            controller: app,
            person: BangumiPerson(
              id: link.id,
              isCharacter: link.page == 'character',
            ),
            highlightPostId: link.postId,
          )
        : BgmPersonPage(
            controller: app,
            initial: BangumiPerson(
              id: link.id,
              isCharacter: link.page == 'character',
            ),
          ),
  'topic' || 'blog' => BgmPostPage(
    controller: app,
    id: link.id,
    isReview: link.page == 'blog',
    highlightPostId: link.postId,
  ),
  'subject' when link.section == 'characters' || link.section == 'persons' =>
    BgmCreditsPage(
      controller: app,
      subjectId: link.id,
      characters: link.section == 'characters',
    ),
  'subject' => AnimeDetailScreen(
    controller: app,
    infoUrl: 'https://bgm.tv/subject/${link.id}',
  ),
  _ => throw ArgumentError.value(link.page, 'page'),
};
