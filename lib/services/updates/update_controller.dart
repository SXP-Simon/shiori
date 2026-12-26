import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shiori/services/updates/update_host.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/services/updates/update_repository.dart';

enum UpdatePhase {
  idle,
  checking,
  current,
  available,
  downloading,
  ready,
  failed,
}

class UpdateNotice {
  const UpdateNotice({
    required this.sequence,
    required this.version,
    required this.automatic,
  });

  final int sequence;
  final String version;
  final bool automatic;
}

/// Manages Shiori's release check, preference persistence, notice lifecycle,
/// verified package download, and installer hand-off (inspired by Panache).
class UpdateController extends ChangeNotifier {
  UpdateController({
    UpdateHost? host,
    UpdateRepository? repository,
    Future<SharedPreferences> Function()? preferences,
  }) : host = host ?? NativeUpdateHost(),
       repository = repository ?? UpdateRepository(),
       _preferences = preferences ?? SharedPreferences.getInstance;

  static const String autoCheckKey = 'shiori.updates.autoCheck';
  static const String includePrereleaseKey = 'shiori.updates.includePrerelease';
  static const String ignoredVersionKey = 'shiori.updates.ignoredVersion';

  final UpdateHost host;
  final UpdateRepository repository;
  final Future<SharedPreferences> Function() _preferences;

  InstalledApp? installed;
  AppRelease? release;
  UpdatePhase phase = UpdatePhase.idle;
  UpdateProblem? problem;

  bool autoCheck = true;
  bool includePrerelease = false;
  String ignoredVersion = '';
  bool opening = false;

  int received = 0;
  int total = 0;
  String? downloadedPath;
  VerifiedPackage? _verifiedPackage;
  DownloadCancellation? _cancellation;

  UpdateNotice? notice;
  int _noticeSequence = 0;
  int _claimedSequence = 0;
  final Set<String> _seenAutoVersions = <String>{};
  bool _disposed = false;

  bool get busy =>
      phase == UpdatePhase.checking || phase == UpdatePhase.downloading;

  bool get hasAvailableUpdate =>
      (phase == UpdatePhase.available ||
          phase == UpdatePhase.downloading ||
          phase == UpdatePhase.ready) &&
      release != null;

  bool get canDownload =>
      installed != null && release?.packageFor(installed!.target) != null;

  /// Estimated from release metadata until the checksums confirm the transfer.
  int get transferSize {
    final latest = release;
    final target = installed?.target;
    if (latest == null || target == null) return 0;
    final package = latest.packageFor(target);
    if (package == null) return 0;
    if (_verifiedPackage?.asset == package) {
      return _verifiedPackage!.transferSize;
    }
    return latest.gzipFor(target, package)?.size ?? package.size;
  }

  double? get downloadProgress {
    if (phase != UpdatePhase.downloading) return null;
    if (total <= 0) return null;
    return (received / total).clamp(0.0, 1.0);
  }

  bool claimNotice(UpdateNotice candidate) {
    if (phase != UpdatePhase.available ||
        notice?.sequence != candidate.sequence ||
        candidate.sequence <= _claimedSequence) {
      return false;
    }
    _claimedSequence = candidate.sequence;
    if (candidate.automatic && _seenAutoVersions.contains(candidate.version)) {
      return false;
    }
    if (candidate.automatic && ignoredVersion == candidate.version) {
      return false;
    }
    _seenAutoVersions.add(candidate.version);
    return true;
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize({bool runAutoCheck = true}) async {
    try {
      final prefs = await _preferences();
      autoCheck = prefs.getBool(autoCheckKey) ?? true;
      includePrerelease = prefs.getBool(includePrereleaseKey) ?? false;
      ignoredVersion = prefs.getString(ignoredVersionKey) ?? '';
    } catch (_) {}

    try {
      installed = await host.installed();
    } catch (_) {
      problem = UpdateProblem.unknownVersion;
    }
    if (_disposed) return;
    _emit();

    if (runAutoCheck && autoCheck) {
      await check(automatic: true);
    }
  }

  Future<void> setAutoCheck(bool value) async {
    if (autoCheck == value) return;
    autoCheck = value;
    _emit();
    try {
      await (await _preferences()).setBool(autoCheckKey, value);
    } catch (_) {}
  }

  Future<void> setIncludePrerelease(bool value) async {
    if (includePrerelease == value) return;
    includePrerelease = value;
    _emit();
    try {
      await (await _preferences()).setBool(includePrereleaseKey, value);
    } catch (_) {}
  }

  Future<void> ignoreCurrentRelease() async {
    final ver = release?.version;
    if (ver == null || ver.isEmpty) return;
    ignoredVersion = ver;
    notice = null;
    _emit();
    try {
      await (await _preferences()).setString(ignoredVersionKey, ver);
    } catch (_) {}
  }

  Future<void> check({bool automatic = false}) async {
    if (busy || opening || _disposed) return;
    phase = UpdatePhase.checking;
    notice = null;
    problem = null;
    _emit();

    try {
      try {
        installed ??= await host.installed();
      } catch (_) {
        throw const UpdateException(UpdateProblem.unknownVersion);
      }

      final local = parseAppVersion(installed!.version);
      if (local == null) {
        throw const UpdateException(UpdateProblem.unknownVersion);
      }

      final latest = await repository.latest(
        includePrerelease: includePrerelease,
      );
      if (_disposed) return;

      final remote = parseAppVersion(latest.version);
      if (remote == null) {
        throw const UpdateException(UpdateProblem.invalidResponse);
      }

      release = latest;
      if (remote.compareTo(local) <= 0) {
        phase = UpdatePhase.current;
      } else {
        phase = UpdatePhase.available;
        if (installed!.target.preferredSuffixes.isEmpty) {
          problem = UpdateProblem.unsupportedPlatform;
        } else if (latest.packageFor(installed!.target) == null) {
          problem = UpdateProblem.missingAsset;
        }
        if (!automatic ||
            (ignoredVersion != latest.version &&
                !_seenAutoVersions.contains(latest.version))) {
          notice = UpdateNotice(
            sequence: ++_noticeSequence,
            version: latest.version,
            automatic: automatic,
          );
        }
      }
    } on UpdateException catch (e) {
      if (_disposed) return;
      // Silent failure on automatic background check so we never annoy users offline.
      if (automatic) {
        phase = UpdatePhase.idle;
        problem = null;
      } else {
        phase = UpdatePhase.failed;
        problem = e.problem;
      }
    } catch (_) {
      if (_disposed) return;
      if (automatic) {
        phase = UpdatePhase.idle;
        problem = null;
      } else {
        phase = UpdatePhase.failed;
        problem = UpdateProblem.network;
      }
    }
    _emit();
  }

  Future<void> downloadAndOpen({bool autoOpen = true}) async {
    final targetRelease = release;
    final currentApp = installed;
    if (busy ||
        opening ||
        _disposed ||
        targetRelease == null ||
        currentApp == null) {
      return;
    }

    phase = UpdatePhase.downloading;
    problem = null;
    received = 0;
    total = 0;
    downloadedPath = null;
    _verifiedPackage = null;
    final cancellation = DownloadCancellation();
    _cancellation = cancellation;
    _emit();

    try {
      final verified = await repository.verifiedPackage(
        targetRelease,
        currentApp.target,
      );
      cancellation.check();
      _verifiedPackage = verified;
      total = verified.transferSize;
      _emit();

      var lastEmitMs = 0;
      final path = await host.download(verified, cancellation, (got, expected) {
        received = got;
        if (expected > 0) total = expected;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastEmitMs >= 120 || got >= total) {
          lastEmitMs = now;
          _emit();
        }
      });
      if (_disposed) return;
      cancellation.check();

      downloadedPath = path;
      phase = UpdatePhase.ready;
      _emit();

      if (autoOpen) {
        await open();
      }
    } on UpdateException catch (e) {
      if (_disposed) return;
      if (e.problem == UpdateProblem.cancelled) {
        phase = UpdatePhase.available;
        problem = UpdateProblem.cancelled;
      } else {
        phase = UpdatePhase.failed;
        problem = e.problem;
      }
      _emit();
    } catch (_) {
      if (_disposed) return;
      phase = UpdatePhase.failed;
      problem = UpdateProblem.network;
      _emit();
    } finally {
      if (_cancellation == cancellation) {
        _cancellation = null;
      }
    }
  }

  Future<void> open() async {
    final path = downloadedPath;
    if (opening || _disposed || path == null || path.isEmpty) return;
    opening = true;
    problem = null;
    _emit();
    try {
      await host.open(path, sha256: _verifiedPackage?.sha256);
    } on UpdateException catch (e) {
      if (e.problem == UpdateProblem.verification) {
        downloadedPath = null;
        _verifiedPackage = null;
        phase = UpdatePhase.failed;
      }
      if (e.problem != UpdateProblem.cancelled) {
        problem = e.problem;
      }
    } catch (_) {
      problem = UpdateProblem.openFailed;
    } finally {
      opening = false;
      _emit();
    }
  }

  void cancel() {
    _cancellation?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancellation?.cancel();
    super.dispose();
  }
}
