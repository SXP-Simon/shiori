import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';

Widget bangumiPage(AppController app, BangumiLink link) => switch (link.page) {
  'index' => BgmIndexPage(controller: app, id: link.id),
  'group' when const {'all', 'discover'}.contains(link.key) => BgmGroupsPage(
    controller: app,
  ),
  'group' => BgmGroupPage(controller: app, name: link.key),
  'groupTopic' => BgmGroupTopicPage(controller: app, id: link.id),
  'ep' => BgmEpisodePage(controller: app, id: link.id),
  'user' => BgmUserPage(controller: app, username: link.key),
  'person' || 'character' => BgmPersonPage(
    controller: app,
    initial: BangumiPerson(id: link.id, isCharacter: link.page == 'character'),
  ),
  'topic' || 'blog' => BgmPostPage(
    controller: app,
    id: link.id,
    isReview: link.page == 'blog',
  ),
  'subject' => AnimeDetailScreen(controller: app, infoUrl: link.siteUrl),
  _ => throw ArgumentError.value(link.page, 'page'),
};
