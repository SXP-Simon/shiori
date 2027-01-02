import 'package:pub_semver/pub_semver.dart';

const String shioriReleaseRepository = 'umbrae-lab/shiori';
final Uri shioriReleasesPage = Uri.https(
  'github.com',
  '/$shioriReleaseRepository/releases',
);

enum UpdateProblem {
  network,
  rateLimited,
  invalidResponse,
  unknownVersion,
  unsupportedPlatform,
  missingAsset,
  verification,
  cancelled,
  storage,
  openFailed,
}

class UpdateException implements Exception {
  const UpdateException(this.problem);

  final UpdateProblem problem;

  @override
  String toString() => 'UpdateException(${problem.name})';
}

Version? parseAppVersion(String value) {
  final cleaned = value.trim();
  if (cleaned.isEmpty) return null;
  final stripped = cleaned.startsWith('v') || cleaned.startsWith('V')
      ? cleaned.substring(1)
      : cleaned;
  try {
    return Version.parse(stripped);
  } on FormatException {
    return null;
  }
}

const _androidApkAbis = {'arm64-v8a', 'armeabi-v7a', 'x86_64'};

class UpdateTarget {
  const UpdateTarget(this.os, this.arch);

  final String os;
  final String arch;

  String get platform => '$os-$arch';

  /// Ordered asset suffix candidates for this platform (most specific first).
  List<String> get preferredSuffixes => switch (os) {
    'android' => [
      if (_androidApkAbis.contains(arch)) '$arch.apk',
      'universal.apk',
    ],
    'windows' when arch == 'x64' => const ['windows-x64.zip'],
    'linux' when arch == 'x64' => const ['linux-x64.deb'],
    'macos' when arch == 'x64' || arch == 'arm64' => [
      'macos-$arch.zip',
      'macos-universal.zip',
    ],
    'ios' when arch == 'arm64' => const ['ios-unsigned.ipa'],
    _ => const [],
  };
}

UpdateTarget androidUpdateTarget(List<String> abis) {
  // Build.SUPPORTED_ABIS already ranks native and translated architectures.
  for (final abi in abis) {
    if (_androidApkAbis.contains(abi)) return UpdateTarget('android', abi);
  }
  return const UpdateTarget('android', 'unknown');
}

class InstalledApp {
  const InstalledApp(this.version, this.target, {this.buildNumber = 0});

  final String version;
  final UpdateTarget target;
  final int buildNumber;
}

class ReleaseAsset {
  const ReleaseAsset(this.name, this.url, this.size);

  final String name;
  final Uri url;
  final int size;

  bool get isDownloadable =>
      isReleaseAssetUrl(url) &&
      url.pathSegments.last == name &&
      RegExp(r'^Shiori-[\w.\-]+$').hasMatch(name) &&
      size > 0 &&
      size <= 1024 * 1024 * 1024;

  /// A gzip transport is useful only for a single-ABI APK. Keep the signed
  /// APK as the package to install, even when downloading its compressed copy.
  bool acceptsGzip(ReleaseAsset compressed) =>
      isDownloadable &&
      _androidApkAbis.any((abi) => name.endsWith('-$abi.apk')) &&
      compressed.isDownloadable &&
      compressed.name == '$name.gz' &&
      compressed.url == url.resolve(compressed.name) &&
      size - compressed.size >= 256 * 1024 &&
      compressed.size * 100 <= size * 95;
}

class AppRelease {
  const AppRelease({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.assets,
    this.isPrerelease = false,
    this.publishedAt,
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final List<ReleaseAsset> assets;
  final bool isPrerelease;
  final DateTime? publishedAt;

  Uri get page => Uri.https(
    'github.com',
    '/$shioriReleaseRepository/releases/tag/$tagName',
  );

  ReleaseAsset? asset(String name) {
    final matches = assets.where((item) => item.name == name).toList();
    return matches.length == 1 ? matches.single : null;
  }

  /// Matches `Shiori-v<version>-<suffix>` (or `Shiori-<tag>-<suffix>`).
  ReleaseAsset? packageFor(UpdateTarget target) {
    for (final suffix in target.preferredSuffixes) {
      final byTag = asset('Shiori-$tagName-$suffix');
      if (byTag != null) return byTag;
      final byVer = asset('Shiori-v$version-$suffix');
      if (byVer != null) return byVer;
    }
    return null;
  }

  /// Metadata-only candidate. Downloading it also requires both checksums.
  ReleaseAsset? gzipFor(UpdateTarget target, ReleaseAsset package) {
    if (target.os != 'android' ||
        !package.name.endsWith('-${target.arch}.apk') ||
        asset('SHA256SUMS.txt') == null) {
      return null;
    }
    final gzip = asset('${package.name}.gz');
    return gzip != null && package.acceptsGzip(gzip) ? gzip : null;
  }
}

class VerifiedPackage {
  const VerifiedPackage(
    this.asset, {
    this.sha256,
    this.gzipAsset,
    this.gzipSha256,
  });

  final ReleaseAsset asset;

  /// Lowercase 64-char SHA-256 hex digest from `SHA256SUMS.txt` when available.
  final String? sha256;

  final ReleaseAsset? gzipAsset;
  final String? gzipSha256;

  ReleaseAsset get transferAsset => gzipAsset ?? asset;
  int get transferSize => transferAsset.size;
}

bool isReleaseAssetUrl(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'github.com' &&
    !uri.hasPort &&
    uri.userInfo.isEmpty &&
    uri.pathSegments.length == 6 &&
    uri.path.startsWith('/$shioriReleaseRepository/releases/download/');

class DownloadCancellation {
  bool cancelled = false;
  void Function()? abort;

  void cancel() {
    cancelled = true;
    abort?.call();
  }

  void check() {
    if (cancelled) throw const UpdateException(UpdateProblem.cancelled);
  }
}

abstract interface class UpdateHost {
  Future<InstalledApp> installed();

  Future<String> download(
    VerifiedPackage package,
    DownloadCancellation cancellation,
    void Function(int received, int total) onProgress,
  );

  Future<void> open(String path, {String? sha256});
}
