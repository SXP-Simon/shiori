import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/services/player/subscription_probe.dart';

import 'fixtures.dart';

Matcher _issue(SourceIssue issue) =>
    throwsA(isA<SourceFailure>().having((e) => e.issue, 'issue', issue));

class _StaleLibrary extends SourceLibrary {
  @override
  bool isEnabled(String sourceId) => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final page = Uri.parse('https://a.example/ep/1');

  Future<(SourceLibrary, SourceRoad, SourceFixture)> session({
    Map<String, dynamic>? rule,
  }) async {
    final reader = SourceFixture();
    final library = await installed(reader, rule ?? xpathRule());
    addTearDown(library.dispose);
    final road = (await library.search([testName]).single).roads.single;
    reader.reply = (request, _) =>
        request.uri.path.startsWith('/detail') ? roadHtml() : '<video></video>';
    return (library, road, reader);
  }

  test(
    'a stale playback entry cannot turn a missing rule into a page',
    () async {
      final (_, road, _) = await session();
      final stale = _StaleLibrary();
      addTearDown(stale.dispose);
      expect(stale.pageFor(road, 1), isNull);
    },
  );

  test('only the reviewed episode is a top-level page', () {
    expect(matchesProbePage(page, '$page#player'), isTrue);
    for (final value in [
      'https://a.example/ep/2',
      'https://a.example/ep/1?redirect=1',
      'https://a.example.evil.example/ep/1',
      'https://user@a.example/ep/1',
      'http://a.example/ep/1',
      'javascript:alert(1)',
      'intent://play',
      'file:///data',
      'about:blank',
    ]) {
      expect(matchesProbePage(page, value), isFalse);
    }
    final media = page.resolve('/movie.mp4');
    expect(matchesProbePage(media, media.toString()), isFalse);
  });

  test('subframe navigation allows only public HTTPS URLs', () {
    expect(allowsProbeSubframe('https://player.example.com/embed'), isTrue);
    for (final blocked in [
      'http://player.example.com/embed',
      'https://127.0.0.1/embed',
      'https://localhost/embed',
      'https://user@player.example.com/embed',
      'javascript:alert(1)',
      'about:blank',
    ]) {
      expect(allowsProbeSubframe(blocked), isFalse, reason: blocked);
    }
  });

  test('Android and WebKit result forms preserve signed URL bytes', () {
    const link = 'https://cdn.example/movie.m3u8?sig=a%2Bb%2Fc%3D&v=2';
    expect(probeResult(link), link);
    expect(probeResult(jsonEncode(link)), link);
    for (final invalid in [
      'http://cdn.example/movie.mp4',
      'https://localhost/movie.mp4',
      'https://user:secret@cdn.example/movie.mp4',
      'https://10.0.0.1/private.m3u8',
      'file:///tmp/secret',
      '"malformed',
      'x' * 8193,
      false,
    ]) {
      expect(probeResult(invalid), isNull);
    }
  });

  test('an invalid or cancelled request cannot mount a WebView', () async {
    for (final (uri, token) in [
      (page, CancelToken()..cancel()),
      (Uri.parse('https://127.0.0.1/ep/1'), CancelToken()),
    ]) {
      final result = await probeSubscriptionPage(
        uri,
        'test',
        token,
        onView: (_) => fail('unexpected WebView'),
      );
      expect(result, isNull);
    }
  });

  test(
    'approved dynamic playback revalidates the URL before handoff',
    () async {
      final (library, road, reader) = await session(
        rule: xpathRule()..['userAgent'] = 'Fixture UA',
      );
      await expectLater(
        library.resolve(road, 1),
        _issue(SourceIssue.unsupported),
      );
      final stream = await library.resolveForPlayback(
        road,
        1,
        inspectPage: (uri, agent, cancel) async {
          expect(uri, page);
          expect(agent, 'Fixture UA');
          expect(cancel.isCancelled, isFalse);
          return '../movie.m3u8?sig=x%2By#fragment';
        },
      );
      expect(stream.m3u8Url, 'https://a.example/movie.m3u8?sig=x%2By');
      expect(stream.headers, {
        'User-Agent': 'Fixture UA',
        'Referer': 'https://a.example/',
      });
      expect(reader.played.single.toString(), stream.m3u8Url);
      reader.played.clear();
      for (final invalid in [
        'http://cdn.example/movie.mp4',
        'https://127.0.0.1/private.m3u8',
        'https://a.example/index.html?file=video.mp4',
        '/stream.mpd',
        '/segment.ts',
      ]) {
        await expectLater(
          library.resolveForPlayback(
            road,
            1,
            inspectPage: (_, _, _) async => invalid,
          ),
          throwsA(isA<SourceFailure>()),
        );
      }
      expect(reader.played, isEmpty);
    },
  );

  test('no probe for direct playback, challenges or disabled modes', () async {
    var calls = 0;
    Future<String?> inspect(Uri _, String _, CancelToken _) async {
      calls++;
      return null;
    }

    final (library, road, reader) = await session();
    reader.reply = (_, _) => '<video src="/movie.mp4"></video>';
    await library.resolveForPlayback(road, 1, inspectPage: inspect);
    for (final issue in [
      SourceIssue.verification,
      SourceIssue.limited,
      SourceIssue.blocked,
      SourceIssue.missing,
    ]) {
      reader.reply = (_, _) => throw SourceFailure(issue);
      await expectLater(
        library.resolveForPlayback(road, 1, inspectPage: inspect),
        _issue(issue),
      );
    }
    for (final option in ['useWebview', 'useNativePlayer']) {
      final (site, row, _) = await session(rule: xpathRule()..[option] = false);
      await expectLater(
        site.resolveForPlayback(row, 1, inspectPage: inspect),
        _issue(SourceIssue.unsupported),
      );
    }
    expect(calls, 0);
  });

  testWidgets('a stalled page is cancelled within the eight second budget', (
    tester,
  ) async {
    final (library, road, reader) = await session();
    final start = Completer<CancelToken>();
    final result = library.resolveForPlayback(
      road,
      1,
      inspectPage: (_, _, token) async {
        start.complete(token);
        await token.whenCancel;
        return '/late.mp4';
      },
    );
    final check = expectLater(result, _issue(SourceIssue.timeout));
    await tester.pump();
    final token = await start.future;
    await tester.pump(const Duration(seconds: 8));
    await check;
    expect(token.isCancelled, isTrue);
    expect(reader.played, isEmpty);
  });

  test('changing episode or disabling a source cancels observation', () async {
    final (library, road, reader) = await session();
    for (final disable in [false, true]) {
      final started = Completer<CancelToken>();
      final parent = CancelToken();
      final result = library.resolveForPlayback(
        road,
        1,
        cancelToken: parent,
        inspectPage: (_, _, cancel) async {
          started.complete(cancel);
          await cancel.whenCancel;
          return '/stale.mp4';
        },
      );
      final check = expectLater(result, _issue(SourceIssue.cancelled));
      final token = await started.future;
      if (disable) {
        await library.setEnabled(road.sourceId, false);
      } else {
        parent.cancel();
      }
      await check;
      expect(token.isCancelled, isTrue);
      expect(reader.played, isEmpty);
    }
  });
}
