import 'package:flutter/material.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/hub.dart' show BangumiBookshelf;
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/profile.dart';

Future<void> openBgmSubject(
  BuildContext context,
  AppController app,
  BangumiSubject subject,
) => pushBgm<void>(
  context,
  BangumiDetailScreen(controller: app, id: subject.id, initial: subject),
);

Future<void> openBgmPerson(
  BuildContext context,
  AppController app,
  BangumiPerson person,
) => pushBgm<void>(context, BgmPersonPage(controller: app, initial: person));

Future<void> openBgmUser(
  BuildContext context,
  AppController app,
  String username,
) => pushBgm<void>(context, BgmUserPage(controller: app, username: username));

/// The tracking shelf is anime-only. Open books on their own route so the
/// selected anime status and scroll position survive a visit to the bookshelf.
Future<void> openBgmBookshelf(BuildContext context, AppController app) =>
    pushBgm<void>(context, BangumiBookshelf(app: app));
