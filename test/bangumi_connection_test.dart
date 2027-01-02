import 'dart:convert';
import 'dart:io';

import 'package:ech_http/ech_http.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/services/bangumi_transport.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/network_image.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Network extends WatchNetwork {
  _Network(this.bangumi);
  @override
  final BangumiTransport bangumi;
}

class _Encrypted extends http.BaseClient {
  final calls = <http.Request>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls.add(request as http.Request);
    final path = request.url.path;
    final content = switch (path) {
      '/v0/me' => {'id': 7, 'username': 'test'},
      '/v0/users/-/collections/15' => null,
      '/p1/trending/subjects' => {
        'data': [
          {
            'subject': {'id': 15, 'name': '标题', 'type': 2},
          },
        ],
        'total': 1,
      },
      '/v0/search/subjects' => {
        'data': [
          {'id': 15, 'name': '标题', 'type': 2},
        ],
        'total': 1,
      },
      _ => throw StateError('Unexpected path $path'),
    };
    return EchResponse(
      Stream.value(content == null ? [] : utf8.encode(jsonEncode(content))),
      content == null ? 204 : 200,
      echAccepted: true,
      echRetries: 0,
      request: request,
    );
  }
}

void main() {
  test(
    'both viewing modes share the app transport and isolate the bearer',
    () async {
      final encrypted = _Encrypted();
      var direct = 0;
      final transport = BangumiTransport(
        mode: BangumiConnection.auto,
        proxyFor: (_) => 'DIRECT',
        direct: MockClient((_) async {
          direct++;
          throw const SocketException('Network unavailable');
        }),
        encrypted: encrypted,
      );
      addTearDown(transport.close);
      final controller = AppController(network: _Network(transport));
      addTearDown(controller.dispose);
      final client = controller.bangumi.client;
      const token = 'fake-token';
      final user = await client.me(verifying: token);
      expect(user.id, 7);
      client.bind(user, token);
      final search = await client.search('标题');
      expect(search.items.single.id, 15);
      expect((await client.trending()).items.single.title, '标题');
      await client.saveCollection(15, {
        'comment': '非常好',
        'private': true,
      }, create: false);
      expect(direct, 1);
      expect(encrypted.calls.map((r) => r.method), [
        'GET',
        'POST',
        'GET',
        'PATCH',
      ]);
      expect(
        encrypted.calls.every(
          (r) =>
              !r.followRedirects &&
              r.headers['user-agent']!.startsWith('umbrae-lab/shiori/'),
        ),
        isTrue,
      );
      expect(encrypted.calls.map((r) => r.headers['authorization']), [
        'Bearer $token',
        null,
        null,
        'Bearer $token',
      ]);
      expect(encrypted.calls[2].url.host, 'next.bgm.tv');
      expect(encrypted.calls.last.url.host, 'api.bgm.tv');
      expect(
        jsonDecode(utf8.decode(encrypted.calls[1].bodyBytes))['keyword'],
        '标题',
      );
      expect(jsonDecode(utf8.decode(encrypted.calls.last.bodyBytes)), {
        'comment': '非常好',
        'private': true,
      });
    },
  );

  test(
    'a throttled v0 reply survives Dio and applies only to that origin',
    () async {
      final hosts = <String>[];
      final transport = BangumiTransport(
        mode: BangumiConnection.auto,
        proxyFor: (_) => 'DIRECT',
        direct: MockClient((r) async {
          hosts.add(r.url.host);
          return r.url.host == 'api.bgm.tv'
              ? http.Response('', 429, headers: {'retry-after': '90'})
              : http.Response('{"data":[],"total":0}', 200);
        }),
      );
      addTearDown(transport.close);
      final client = BangumiClient(transport: () => transport);
      addTearDown(client.dispose);
      final after = DateTime.now().add(const Duration(seconds: 85));
      for (final id in [15, 16]) {
        await expectLater(
          client.subject(id),
          throwsA(
            isA<BangumiError>()
                .having((e) => e.status, 'status', 429)
                .having((e) => e.retryAt!.isAfter(after), 'retry after', true),
          ),
        );
      }
      expect((await client.trending()).items, isEmpty);
      expect(hosts, ['api.bgm.tv', 'next.bgm.tv']);
    },
  );

  testWidgets(
    'only secure Bangumi artwork uses the shared loader, even on thumbnails',
    (tester) async {
      final calls = <Uri>[];
      final transport = BangumiTransport(
        mode: BangumiConnection.direct,
        proxyFor: (_) => 'DIRECT',
        direct: MockClient((r) async {
          calls.add(r.url);
          if (r.url.path == '/missing') return http.Response('', 404);
          return MockClient.pngResponse();
        }),
      );
      addTearDown(transport.close);
      expect(transport.imageResolver, same(transport.imageResolver));
      for (final raw in [
        'https://s4.anilist.co/test.png',
        'http://lain.bgm.tv/test.jpg',
        'https://lain.bgm.tv.invalid/test.jpg',
        'https://api.bgm.tv/test.jpg',
        'https://lain.bgm.tv:444/test.jpg',
        'https://user@lain.bgm.tv/test.jpg',
      ]) {
        final original = NetworkImage(raw);
        expect(transport.resolveImage(original), same(original));
      }
      const cover = 'https://lain.bgm.tv/pic/cover/large.jpg';
      await tester.pumpWidget(
        MaterialApp(
          home: NouveauNetworkImageScope(
            resolve: transport.resolveImage,
            child: const Center(
              child: SizedBox(
                width: 80,
                height: 120,
                child: NouveauNetworkImage(
                  url: 'https://lain.bgm.tv/missing',
                  fallbackUrl: cover,
                  decodeToDisplaySize: true,
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        final image = tester
            .widgetList<RawImage>(find.byType(RawImage))
            .firstOrNull;
        if (image?.image != null) break;
      }
      expect(calls.map((u) => u.path), ['/missing', '/pic/cover/large.jpg']);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('custom image host rewrites Bangumi cover requests', (
    tester,
  ) async {
    final calls = <Uri>[];
    final transport = BangumiTransport(
      mode: BangumiConnection.auto,
      endpoints: const BangumiEndpoints(
        image: 'https://img-mirror.example.com/bgm',
      ),
      proxyFor: (_) => 'DIRECT',
      direct: MockClient((r) async {
        calls.add(r.url);
        return MockClient.pngResponse();
      }),
    );
    addTearDown(transport.close);
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauNetworkImageScope(
          resolve: transport.imageResolver,
          child: const Center(
            child: SizedBox(
              width: 80,
              height: 120,
              child: NouveauNetworkImage(
                url: 'https://lain.bgm.tv/pic/cover/l/0f/50/262897.jpg',
                decodeToDisplaySize: true,
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      final image = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .firstOrNull;
      if (image?.image != null) break;
    }
    expect(
      calls.single.toString(),
      'https://img-mirror.example.com/bgm/pic/cover/l/0f/50/262897.jpg',
    );
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
