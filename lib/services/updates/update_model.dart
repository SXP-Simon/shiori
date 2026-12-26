import 'package:pub_semver/pub_semver.dart';

const String shioriReleaseRepository = 'SXP-Simon/shiori';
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

class UpdateTarget {
  const UpdateTarget(this.os, this.arch);

  final String os;
  final String arch;

  String get platform => '$os-$arch';

  /// Ordered asset suffix candidates for this platform (most specific first).
  List<String> get preferredSuffixes => switch ('$os-$arch') {
        'android-arm64-v8a' => const ['arm64-v8a.apk', 'universal.apk'],
        'android-armeabi-v7a' => const ['universal.apk'],
        'android-x86_64' => const ['universal.apk'],
        'android-unknown' => const ['universal.apk'],
        'windows-x64' => const ['windows-x64.zip'],
        _ => const [],
      };
}

UpdateTarget androidUpdateTarget(List<String> abis) {
  for (final abi in abis) {
    if (abi == 'arm64-v8a') return const UpdateTarget('android', 'arm64-v8a');
  }
  for (final abi in abis) {
    if (abi == 'armeabi-v7a' || abi == 'x86_64') {
      return UpdateTarget('android', abi);
    }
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

  Uri get page =>
      Uri.https('github.com', '/$shioriReleaseRepository/releases/tag/$tagName');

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
}

class VerifiedPackage {
  const VerifiedPackage(this.asset, {this.sha256});

  final ReleaseAsset asset;

  /// Lowercase 64-char SHA-256 hex digest from `SHA256SUMS.txt` when available.
  final String? sha256;
}

bool isReleaseAssetUrl(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'github.com' &&
    !uri.hasPort &&
    uri.userInfo.isEmpty &&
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
