import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';

import 'package:shiori/data/sources/source_http.dart' show publicSourceUri;
import 'package:shiori/data/sources/source_models.dart' show SourceFailure;

enum NetworkService { bangumi, aniList, nineAnime }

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

  void configure(String address, Set<NetworkService> services) {
    _address = parse(address) ?? '';
    _services = _address.isEmpty ? const {} : Set.unmodifiable(services);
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
    if (under('bgm.tv') || under('bangumi.tv') || under('chii.in')) {
      return NetworkService.bangumi;
    }
    if (under('anilist.co') || under('anili.st')) return NetworkService.aniList;
    if (_knownPlayer(url.host) || _dynamicNineAnimeHosts.contains(url.host)) {
      return NetworkService.nineAnime;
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

typedef ProbeResult = ({ProbeState state, int elapsed, int? status});

/// Explicit, anonymous diagnostics. This never uses an account's Dio instance
/// and never follows a redirect to a sign-in or challenge page.
enum WatchProbe {
  bangumi('https://api.bgm.tv/v0/subjects/262897'),
  recommendations('https://next.bgm.tv/p1/subjects/262897/recs?limit=1'),
  animekoSubs('https://sub.creamycake.org/v1/css1.json'),
  kazumiRules(
    'https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json',
  ),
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
        WatchProbe.nineAnime => false,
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
    Future<ProbeState> read() async {
      final request = await client.openUrl(
        this == WatchProbe.aniList ? 'POST' : 'GET',
        uri,
      );
      request.followRedirects = false;
      var version = 'dev';
      try {
        version = (await PackageInfo.fromPlatform()).version;
      } catch (_) {
        /* Test host. */
      }
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'SXP-Simon/shiori/$version (${Platform.operatingSystem}) (https://github.com/SXP-Simon/shiori)',
      );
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
    }
    return (state: state, elapsed: clock.elapsedMilliseconds, status: status);
  }
}
