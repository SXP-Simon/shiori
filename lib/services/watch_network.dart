import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';

import 'package:shiori/data/sources/source_directories.dart';
import 'package:shiori/data/sources/source_http.dart' show publicSourceUri;
import 'package:shiori/data/sources/source_models.dart' show SourceFailure;
import 'package:shiori/services/bangumi_transport.dart';

export 'package:shiori/services/bangumi_transport.dart'
    show BangumiConnection, BangumiEndpoints;

enum NetworkService {
  bangumi,
  aniList,
  nineAnime,
  sourceCatalogs,
  imageSearch,
  appUpdates,
}

/// A user-configured CONNECT proxy. No hosted relay or credential field.
/// Normal certificate verification and the original service origin stay intact.
class WatchNetwork extends HttpOverrides {
  String _address = '';
  String get address => _address;
  Set<NetworkService> _services = const {};
  Set<NetworkService> get services => _services;
  String? get playbackProxy =>
      _services.contains(NetworkService.nineAnime) && address.isNotEmpty
      ? 'http://$address'
      : null;

  static String? parse(String text) {
    final raw = text.trim();
    if (raw.isEmpty) return '';
    final match = RegExp(
      r'^(?:http://)?([A-Za-z0-9.-]{1,253}):([1-9][0-9]{0,4})/?$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return null;
    final host = match[1]!.toLowerCase();
    if (host
        .split('.')
        .any(
          (l) => !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(l),
        )) {
      return null;
    }
    if (RegExp(r'^[0-9.]+$').hasMatch(host) &&
        InternetAddress.tryParse(host) == null) {
      return null;
    }
    final port = int.parse(match[2]!);
    if (port > 65535) return null;
    return '$host:$port';
  }

  BangumiConnection _bangumiConnection = BangumiConnection.auto;
  BangumiConnection get bangumiConnection => _bangumiConnection;
  BangumiEndpoints _bangumiEndpoints = const BangumiEndpoints();
  BangumiEndpoints get bangumiEndpoints => _bangumiEndpoints;
  BangumiTransport? _transport;

  BangumiTransport _createTransport() => BangumiTransport(
    mode: bangumiConnection,
    endpoints: bangumiEndpoints,
    proxyFor: (uri) => findProxyFromEnvironment(uri, null),
  );

  BangumiTransport get bangumi => _transport ??= _createTransport();

  bool configure(
    String address,
    Set<NetworkService> services, {
    BangumiConnection bangumiConnection = BangumiConnection.auto,
    BangumiEndpoints bangumiEndpoints = const BangumiEndpoints(),
  }) {
    final previous = _bangumiProxy;
    _address = parse(address) ?? '';
    _services = _address.isEmpty ? const {} : Set.unmodifiable(services);
    final normalized = bangumiEndpoints.normalized();
    if (_bangumiConnection != bangumiConnection ||
        _bangumiProxy != previous ||
        _bangumiEndpoints != normalized) {
      _bangumiConnection = bangumiConnection;
      _bangumiEndpoints = normalized;
      dispose();
      return true;
    }
    return false;
  }

  String? get _bangumiProxy =>
      _services.contains(NetworkService.bangumi) ? address : null;

  void dispose() {
    _transport?.close();
    _transport = null;
  }

  static const Set<String> _knownNineAnimeHosts = {
    '9anime.ms',
    'anisrc.com',
    'maplerivet.work',
    'quietharbor.live',
    'megaplay.buzz',
    'tryembed.site',
  };
  final _dynamicNineAnimeHosts = <String>{};

  static bool _knownPlayer(String host) => _knownNineAnimeHosts.any(
    (name) => host == name || host.endsWith('.$name'),
  );

  /// Only known player sites can run a visible embed. Discovering a media
  /// hostname for CONNECT must not turn it into a trusted navigation target.
  static bool allowsPlayerPage(String raw) {
    try {
      return _knownPlayer(publicSourceUri(raw).host);
    } on SourceFailure {
      return false;
    }
  }

  /// Discovery is scoped to this network and the exact observed HTTPS host.
  /// Long sessions can rotate CDN addresses without exhausting the cache.
  void registerNineAnimeHosts(Iterable<String> hosts) {
    for (final raw in hosts) {
      final value = raw.trim();
      final String host;
      try {
        final uri = publicSourceUri(
          value.contains('://') ? value : 'https://$value',
        );
        host = uri.host;
        if (!value.contains('://') && host != value.toLowerCase()) continue;
      } on SourceFailure {
        continue;
      }
      if (_knownPlayer(host)) continue;
      _dynamicNineAnimeHosts.remove(host);
      _dynamicNineAnimeHosts.add(host);
      if (_dynamicNineAnimeHosts.length > 32) {
        _dynamicNineAnimeHosts.remove(_dynamicNineAnimeHosts.first);
      }
    }
  }

  NetworkService? service(Uri url) {
    if (!url.isScheme('https') || url.port != 443 || url.userInfo.isNotEmpty) {
      return null;
    }
    bool under(String name) => url.host == name || url.host.endsWith('.$name');
    if (under('bgm.tv') ||
        under('bangumi.tv') ||
        under('chii.in') ||
        _bangumiEndpoints.matches(url)) {
      return NetworkService.bangumi;
    }
    if (under('anilist.co') ||
        under('anili.st') ||
        url.host == 'api.ani.zip' ||
        url.host == 'artworks.thetvdb.com' ||
        url.host == 'img1.ak.crunchyroll.com' ||
        url.host == 'api.themoviedb.org' ||
        url.host == 'image.tmdb.org') {
      return NetworkService.aniList;
    }
    if (isBuiltInSourceFile(url)) return NetworkService.sourceCatalogs;
    if (_knownPlayer(url.host) || _dynamicNineAnimeHosts.contains(url.host)) {
      return NetworkService.nineAnime;
    }
    if (url.host == 'api.trace.moe') return NetworkService.imageSearch;
    if (const {
      'api.github.com',
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
    }.contains(url.host)) {
      return NetworkService.appUpdates;
    }
    return null;
  }

  bool routed(Uri url) =>
      _address.isNotEmpty && _services.contains(service(url));
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      routed(url)
      ? 'PROXY $_address'
      : super.findProxyFromEnvironment(url, environment);
}

enum ProbeState {
  reachable,
  blocked,
  limited,
  invalid,
  timeout,
  tls,
  unavailable,
}

typedef ProbeResult = ({
  ProbeState state,
  int elapsed,
  int? status,
  BangumiConnection? route,
});

/// Explicit, anonymous diagnostics. This never uses an account's Dio instance
/// and never follows a redirect to a sign-in or challenge page.
enum WatchProbe {
  bangumi('https://api.bgm.tv/v0/subjects/262897'),
  recommendations('https://next.bgm.tv/p1/subjects/262897/recs?limit=1'),
  bangumiCover('https://lain.bgm.tv/r/100/pic/cover/l/0f/50/262897_d3555.jpg'),
  animekoSubs(animekoSubsDirectory),
  kazumiRules(kazumiDirectory),
  aniList('https://graphql.anilist.co'),
  nineAnime('https://9anime.ms/home');

  const WatchProbe(this.endpoint);
  final String endpoint;
  Uri get uri => Uri.parse(endpoint);

  ProbeState classify(int status, String body) {
    if (status == 429) return ProbeState.limited;
    if (status == 403 ||
        status == 401 ||
        status == 451 ||
        body.contains('cf-chl-')) {
      return ProbeState.blocked;
    }
    if (status != 200) return ProbeState.unavailable;
    if (this == WatchProbe.nineAnime) {
      return body.contains('ix-card') || body.contains('data-ix-')
          ? ProbeState.reachable
          : ProbeState.invalid;
    }
    try {
      final obj = jsonDecode(body);
      final valid = switch (this) {
        WatchProbe.aniList => obj['data']['Media']['id'] == 1,
        WatchProbe.bangumi => obj['id'] == 262897,
        WatchProbe.recommendations => obj['data'] is List,
        WatchProbe.animekoSubs =>
          obj is Map &&
              obj['mediaSources'] is List &&
              (obj['mediaSources'] as List).isNotEmpty,
        WatchProbe.kazumiRules => obj is List && obj.isNotEmpty,
        WatchProbe.nineAnime || WatchProbe.bangumiCover => false,
      };
      return valid ? ProbeState.reachable : ProbeState.invalid;
    } catch (_) {
      return ProbeState.invalid;
    }
  }

  Future<ProbeResult> check(WatchNetwork network) async {
    const timeout = Duration(seconds: 8);
    final clock = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (url) => network.findProxyFromEnvironment(url, null);
    int? status;
    BangumiConnection? route;
    BangumiTransport? transport;
    Future<ProbeState> read() async {
      var version = 'dev';
      try {
        version = (await PackageInfo.fromPlatform()).version;
      } catch (_) {
        /* Test host. */
      }
      final agent =
          'umbrae-lab/shiori/$version (${Platform.operatingSystem}) (https://github.com/umbrae-lab/shiori)';
      if (BangumiTransport.supports(uri)) {
        // A diagnostic must neither inherit a bearer nor change the route
        // remembered by the active session.
        transport = network._createTransport();
        final result = await transport!.request(
          uri,
          headers: {'User-Agent': agent},
          timeout: timeout,
          maxBytes: 384 * 1024,
        );
        route = result.route;
        status = result.status;
        final bytes = result.bytes;
        if (this == WatchProbe.bangumiCover && status == 200) {
          final isJpeg =
              bytes.length > 100 && bytes[0] == 0xff && bytes[1] == 0xd8;
          final isPng =
              bytes.length > 100 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4e &&
              bytes[3] == 0x47;
          final isWebp =
              bytes.length > 100 &&
              bytes[0] == 0x52 &&
              bytes[1] == 0x49 &&
              bytes[2] == 0x46 &&
              bytes[3] == 0x46 &&
              bytes[8] == 0x57 &&
              bytes[9] == 0x45 &&
              bytes[10] == 0x42 &&
              bytes[11] == 0x50;
          return isJpeg || isPng || isWebp
              ? ProbeState.reachable
              : ProbeState.invalid;
        }
        return classify(
          result.status,
          utf8.decode(bytes, allowMalformed: true),
        );
      }
      final request = await client.openUrl(
        this == WatchProbe.aniList ? 'POST' : 'GET',
        uri,
      );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, agent);
      if (this == WatchProbe.aniList) {
        request.headers.contentType = ContentType.json;
        request.write(
          jsonEncode({
            'query':
                'query ShioriConnectivity { Media(id: 1, type: ANIME) { id } }',
          }),
        );
      }
      final response = await request.close();
      status = response.statusCode;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        bytes.add(chunk);
        if (bytes.length > 384 * 1024) break;
      }
      return classify(
        response.statusCode,
        utf8.decode(bytes.takeBytes(), allowMalformed: true),
      );
    }

    ProbeState state;
    try {
      state = await read().timeout(timeout);
    } on TimeoutException {
      state = ProbeState.timeout;
    } on TlsException {
      state = ProbeState.tls;
    } catch (_) {
      state = ProbeState.unavailable;
    } finally {
      client.close(force: true);
      transport?.close();
    }
    return (
      state: state,
      elapsed: clock.elapsedMilliseconds,
      status: status,
      route: route,
    );
  }
}
