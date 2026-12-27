import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/revisions.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Wiki extends BangumiClient {
  final requests = <int>[];
  final reads = <int>[];

  @override
  Future<BangumiPage<BangumiRevision>> revisions(
    BangumiWiki kind,
    int id, {
    int offset = 0,
  }) async {
    requests.add(id);
    return BangumiPage(
      items: [
        for (final n in [999, 998])
          BangumiRevision(
            kind: kind,
            targetId: id,
            id: n,
            createdAt: 1720544354,
            creator: const BangumiUser(
              id: 1,
              username: 'public_editor',
              nickname: 'An editor with a very long nickname',
            ),
            summary: 'Edit $n',
          ),
      ],
      total: 2,
    );
  }

  @override
  Future<BangumiSnapshot> snapshot(BangumiRevision revision) async {
    reads.add(revision.id);
    if (revision.id == 998) return const BangumiSnapshot();
    return const BangumiSnapshot(
      name: 'New name',
      body: 'Original text',
      info: '[url=https://example.org]plain text[/url]',
    );
  }
}

void main() {
  for (final zh in [false, true]) {
    testWidgets(
      'Public edit history fetches only after a tap and handles sparse edits (zh=$zh)',
      (t) async {
        final api = _Wiki();
        final app = AppController(bangumi: BangumiSession(client: api));
        addTearDown(app.dispose);
        t.view.physicalSize = const Size(310, 760);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            locale: zh ? AppLanguage.zh.locale : AppLanguage.en.locale,
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: AppLanguage.localizationsDelegates,
            theme: buildNouveauTheme(app.palette, Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  BgmInfo(
                    fields: const {'名': '素材'},
                    history: BgmRevisionsButton(
                      app: app,
                      kind: BangumiWiki.subject,
                      id: 14,
                      title: 'Any title',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text(zh ? '更多资料' : 'More details'));
        await t.pumpAndSettle();
        expect(api.requests, isEmpty);
        await t.tap(find.text(zh ? '修订记录' : 'Edit history'));
        await t.pumpAndSettle();
        expect(api.requests, [14]);
        expect(api.reads, isEmpty);
        await t.tap(find.text('Edit 999'));
        await t.pumpAndSettle();
        expect(find.text('New name'), findsOneWidget);
        expect(find.text('Original text'), findsOneWidget);
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        await t.tap(find.text('Edit 998'));
        await t.pumpAndSettle();
        expect(api.reads, [999, 998]);
        expect(find.text('New name'), findsNothing);
        expect(
          find.text(
            zh
                ? '这次修订没有可显示的资料快照。'
                : 'No public snapshot is available for this edit.',
          ),
          findsOneWidget,
        );
      },
    );
  }
}
