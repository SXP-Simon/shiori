import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _DeferredAniList extends AniListClient {
  late final cast = Completer<AniListPage<AniListCharacterItem>>();
  late final profile = Completer<AniListProfile>();
  late final credits = Completer<AniListPage<AniListCredit>>();
  AniListCreditType? requestedCreditType;

  @override
  Future<AniListPage<AniListCharacterItem>> fetchCast({
    required int mediaId,
    int page = 1,
    String? token,
    String? language = 'JAPANESE',
    String? role,
  }) => cast.future;

  @override
  Future<AniListProfile> fetchProfile({
    required AniListKind kind,
    required int id,
    String? token,
  }) => profile.future;

  @override
  Future<AniListPage<AniListCredit>> fetchCredits({
    required AniListRef person,
    required AniListCreditType type,
    AniListKind? mediaType,
    String sort = 'START_DATE_DESC',
    String? language = 'JAPANESE',
    int page = 1,
    String? token,
  }) {
    requestedCreditType = type;
    return credits.future;
  }
}

Widget _page(Widget child) => MaterialApp(
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  home: child,
);

Finder _firstSkeleton() => find.byType(AniListSkeleton).first;

Finder _portraits(Finder skeleton) => find.descendant(
  of: skeleton,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is NouveauStreamingShimmer &&
        widget.width == 50 &&
        widget.height == 66,
  ),
);

void main() {
  late _DeferredAniList api;
  late AppController controller;
  setUp(() {
    api = _DeferredAniList();
    controller = AppController(anilist: api);
    addTearDown(controller.dispose);
  });

  for (final kind in [AniListKind.manga, AniListKind.anime]) {
    testWidgets('${kind.name} cast placeholder matches its narrow row', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(300, 700);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _page(
          AniListMediaSectionScreen(
            controller: controller,
            media: AniListRef(kind: kind, id: 1, name: 'A title'),
            tab: AniListMediaTab.characters,
          ),
        ),
      );
      final anime = kind == AniListKind.anime;
      expect(_portraits(_firstSkeleton()), findsNWidgets(anime ? 2 : 1));
      final size = tester.getSize(_firstSkeleton());

      api.cast.complete(
        AniListPage([
          AniListCharacterItem(
            id: 2,
            name: 'Character',
            voiceActors: [
              if (anime)
                const AniListRef(kind: AniListKind.staff, id: 3, name: 'Actor'),
            ],
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(AniListCreditCard)), size);
    });
  }

  for (final type in [AniListCreditType.studio, AniListCreditType.production]) {
    testWidgets('${type.name} credits keep single portrait cards on desktop', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 860);
      addTearDown(tester.view.reset);
      final studio = type == AniListCreditType.studio;
      final ref = AniListRef(
        kind: studio ? AniListKind.studio : AniListKind.staff,
        id: 42,
        name: 'Profile',
        subtitle: studio ? '' : 'Director',
      );
      await tester.pumpWidget(
        _page(AniListProfileScreen(controller: controller, initial: ref)),
      );
      final skeletons = find.byType(AniListSkeleton);
      final firstColumn = tester.getTopLeft(skeletons.first);
      final secondColumn = tester.getTopLeft(skeletons.at(1));
      expect(secondColumn.dx, greaterThan(firstColumn.dx));
      expect(secondColumn.dy, firstColumn.dy);
      if (studio) expect(_portraits(_firstSkeleton()), findsOneWidget);

      api.profile.complete(
        AniListProfile(
          ref: ref,
          hasProductionRoles: true,
          hasVoiceRoles: !studio,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(api.requestedCreditType, type);
      expect(_portraits(_firstSkeleton()), findsOneWidget);
      final size = tester.getSize(_firstSkeleton());
      expect(tester.getTopLeft(skeletons.at(1)).dx, secondColumn.dx);

      api.credits.complete(
        const AniListPage([
          AniListCredit(
            media: AniListRef(kind: AniListKind.anime, id: 1, name: 'Work A'),
          ),
          AniListCredit(
            media: AniListRef(kind: AniListKind.anime, id: 2, name: 'Work B'),
          ),
        ]),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(AniListCreditCard);
      expect(tester.getSize(cards.first), size);
      expect(tester.getTopLeft(cards.at(1)).dx, secondColumn.dx);
    });
  }

  testWidgets('gallery keeps a bounded dark tile if the image fails', (
    tester,
  ) async {
    const url = 'https://example.invalid/portrait';
    final key = await const ResizeImage(
      NetworkImage(url),
      width: 3072,
      height: 3072,
      policy: ResizeImagePolicy.fit,
    ).obtainKey(ImageConfiguration.empty);
    final frame = Completer<ImageInfo>();
    final cache = PaintingBinding.instance.imageCache;
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(frame.future));
    addTearDown(() => cache.evict(key));

    await tester.pumpWidget(
      _page(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAniListImage(context, url, 'Portrait'),
              child: const Text('View image'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('View image'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    final shimmer = find.byType(NouveauStreamingShimmer);
    expect(tester.widget<NouveauStreamingShimmer>(shimmer).onDark, isTrue);

    frame.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    final tile = find.ancestor(
      of: find.text('Couldn’t load image'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).color ==
                const Color(0xFF101617),
      ),
    );
    expect(tester.getSize(tile), const Size(300, 150));
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Open original'), findsOneWidget);
  });
}
