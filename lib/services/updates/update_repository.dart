import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';

import 'package:shiori/services/updates/update_model.dart';

/// Fetches and validates GitHub Release metadata & `SHA256SUMS.txt` checksums
/// for `SXP-Simon/shiori`.
class UpdateRepository {
  UpdateRepository({HttpClient Function()? clientFactory})
    : _clientFactory = clientFactory ?? HttpClient.new;

  final HttpClient Function() _clientFactory;

  Future<String> _getText(Uri uri, {bool githubApi = false}) async {
    // Dispose of the previous response before requesting a redirect target.
    for (var redirects = 0; ; redirects++) {
      final client = _clientFactory()
        ..connectionTimeout = const Duration(seconds: 15);
      client.findProxy = HttpClient.findProxyFromEnvironment;
      try {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'Shiori-Updater/1.0');
        if (githubApi && redirects == 0) {
          request.headers.set(
            HttpHeaders.acceptHeader,
            'application/vnd.github+json',
          );
          request.headers.set('X-GitHub-Api-Version', '2022-11-28');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );

        if (response.statusCode == 403 || response.statusCode == 429) {
          throw const UpdateException(UpdateProblem.rateLimited);
        }

        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || redirects >= 5) {
            throw const UpdateException(UpdateProblem.invalidResponse);
          }
          final next = uri.resolve(location);
          if (next.scheme != 'https' ||
              next.hasPort ||
              next.userInfo.isNotEmpty ||
              !const {
                'api.github.com',
                'github.com',
                'release-assets.githubusercontent.com',
                'objects.githubusercontent.com',
              }.contains(next.host)) {
            throw const UpdateException(UpdateProblem.invalidResponse);
          }
          uri = next;
          continue;
        }

        if (response.statusCode != 200) {
          throw const UpdateException(UpdateProblem.network);
        }

        const maxBytes = 2 * 1024 * 1024;
        if (response.contentLength > maxBytes) {
          throw const UpdateException(UpdateProblem.invalidResponse);
        }
        final bytes = <int>[];
        await for (final chunk in response.timeout(
          const Duration(seconds: 20),
        )) {
          if (bytes.length + chunk.length > maxBytes) {
            throw const UpdateException(UpdateProblem.invalidResponse);
          }
          bytes.addAll(chunk);
        }
        return utf8.decode(bytes);
      } on UpdateException {
        rethrow;
      } catch (_) {
        throw const UpdateException(UpdateProblem.network);
      } finally {
        client.close(force: true);
      }
    }
  }

  /// Returns the latest applicable release.
  ///
  /// When [includePrerelease] is `false`, queries `/releases/latest` (stable
  /// releases only). When `true`, queries `/releases?per_page=10` and picks the
  /// highest non-draft semantic version (including pre-releases).
  Future<AppRelease> latest({bool includePrerelease = false}) async {
    if (!includePrerelease) {
      final raw = await _getText(
        Uri.https(
          'api.github.com',
          '/repos/$shioriReleaseRepository/releases/latest',
        ),
        githubApi: true,
      );
      final decoded = _decodeJson(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const UpdateException(UpdateProblem.invalidResponse);
      }
      final parsed = parseReleaseJson(decoded, allowPrerelease: false);
      if (parsed == null) {
        throw const UpdateException(UpdateProblem.invalidResponse);
      }
      return parsed;
    }

    final raw = await _getText(
      Uri.https(
        'api.github.com',
        '/repos/$shioriReleaseRepository/releases',
        const {'per_page': '10'},
      ),
      githubApi: true,
    );
    final decoded = _decodeJson(raw);
    if (decoded is! List) {
      throw const UpdateException(UpdateProblem.invalidResponse);
    }

    AppRelease? best;
    Version? bestVersion;
    for (final item in decoded) {
      if (item is! Map) continue;
      final candidate = parseReleaseJson(
        Map<String, dynamic>.from(item),
        allowPrerelease: true,
      );
      if (candidate == null) continue;
      final ver = parseAppVersion(candidate.version);
      if (ver == null) continue;
      if (bestVersion == null || ver.compareTo(bestVersion) > 0) {
        best = candidate;
        bestVersion = ver;
      }
    }
    if (best == null) {
      throw const UpdateException(UpdateProblem.invalidResponse);
    }
    return best;
  }

  Future<VerifiedPackage> verifiedPackage(
    AppRelease release,
    UpdateTarget target,
  ) async {
    if (target.preferredSuffixes.isEmpty) {
      throw const UpdateException(UpdateProblem.unsupportedPlatform);
    }
    final asset = release.packageFor(target);
    if (asset == null) {
      throw const UpdateException(UpdateProblem.missingAsset);
    }

    final sumsAsset = release.asset('SHA256SUMS.txt');
    if (sumsAsset == null) {
      // Older Android and Windows releases predate checksum manifests.
      // Every package for the additional platforms must have a manifest.
      if (target.os != 'android' && target.os != 'windows' ||
          release.assets.any((item) => item.name == 'SHA256SUMS.txt')) {
        throw const UpdateException(UpdateProblem.verification);
      }
      return VerifiedPackage(asset);
    }
    if (!isReleaseAssetUrl(sumsAsset.url) ||
        sumsAsset.url != asset.url.resolve(sumsAsset.name)) {
      throw const UpdateException(UpdateProblem.verification);
    }

    final text = await _getText(sumsAsset.url);
    final map = parseSha256Sums(text);
    final expected = map[asset.name];
    if (expected == null) {
      throw const UpdateException(UpdateProblem.verification);
    }
    final gzip = release.gzipFor(target, asset);
    if (gzip != null && map.containsKey(gzip.name)) {
      return VerifiedPackage(
        asset,
        sha256: expected,
        gzipAsset: gzip,
        gzipSha256: map[gzip.name],
      );
    }
    return VerifiedPackage(asset, sha256: expected);
  }

  Object? _decodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } on FormatException {
      throw const UpdateException(UpdateProblem.invalidResponse);
    }
  }
}

AppRelease? parseReleaseJson(
  Map<String, dynamic> data, {
  required bool allowPrerelease,
}) {
  if (data['draft'] == true) return null;
  final isPre = data['prerelease'] == true;
  if (isPre && !allowPrerelease) return null;

  final tag = data['tag_name'];
  final version = tag is String ? parseAppVersion(tag) : null;
  if (version == null) return null;
  if (version.isPreRelease && !allowPrerelease) return null;

  final rawAssets = data['assets'];
  if (rawAssets is! List) return null;

  final assets = <ReleaseAsset>[];
  for (final item in rawAssets) {
    if (item is! Map) continue;
    final name = item['name'];
    final url = item['browser_download_url'];
    final size = item['size'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (name is! String ||
        size is! int ||
        size < 0 ||
        uri == null ||
        !isReleaseAssetUrl(uri) ||
        uri.pathSegments[4] != tag ||
        uri.pathSegments.last != name) {
      if (name == 'SHA256SUMS.txt') return null;
      continue;
    }
    assets.add(ReleaseAsset(name, uri, size));
  }

  final publishedRaw = data['published_at'];
  final publishedAt = publishedRaw is String
      ? DateTime.tryParse(publishedRaw)
      : null;

  return AppRelease(
    version: version.toString(),
    tagName: tag.trim(),
    title:
        (data['name'] is String && (data['name'] as String).trim().isNotEmpty)
        ? (data['name'] as String).trim()
        : 'Shiori $tag',
    notes: data['body'] is String ? data['body'] as String : '',
    assets: assets,
    isPrerelease: isPre || version.isPreRelease,
    publishedAt: publishedAt,
  );
}

/// Parses standard `sha256sum` output (`<64-hex>  <filename>`).
Map<String, String> parseSha256Sums(String raw) {
  final map = <String, String>{};
  final re = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$');
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final m = re.firstMatch(trimmed);
    if (m == null) continue;
    final hash = m.group(1)!.toLowerCase();
    final fileName = m.group(2)!.trim().split('/').last;
    if (fileName.isNotEmpty) {
      if (map.containsKey(fileName)) {
        throw const UpdateException(UpdateProblem.verification);
      }
      map[fileName] = hash;
    }
  }
  return map;
}
