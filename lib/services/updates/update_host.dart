import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shiori/services/updates/update_model.dart';

class NativeUpdateHost implements UpdateHost {
  static const MethodChannel _channel = MethodChannel(
    'io.shiori.nouveau.shiori/updates',
  );

  final Map<String, String?> _verifiedHashes = <String, String?>{};

  @override
  Future<InstalledApp> installed() async {
    final info = await PackageInfo.fromPlatform();
    final buildNum = int.tryParse(info.buildNumber) ?? 0;

    if (Platform.isAndroid) {
      List<String> abis = const [];
      try {
        abis =
            await _channel.invokeListMethod<String>('supportedAbis') ??
            const [];
      } catch (_) {}
      return InstalledApp(
        info.version,
        androidUpdateTarget(abis),
        buildNumber: buildNum,
      );
    }

    final arch = switch (Abi.current()) {
      Abi.windowsX64 || Abi.linuxX64 || Abi.macosX64 => 'x64',
      Abi.windowsArm64 || Abi.linuxArm64 || Abi.macosArm64 => 'arm64',
      _ => 'unknown',
    };
    return InstalledApp(
      info.version,
      UpdateTarget(Platform.operatingSystem, arch),
      buildNumber: buildNum,
    );
  }

  Future<Directory> _cacheRoot() async {
    Directory root;
    if (Platform.isAndroid) {
      final path = await _channel.invokeMethod<String>('cacheDirectory');
      if (path == null || path.isEmpty) {
        final temp = await getTemporaryDirectory();
        root = Directory('${temp.path}${Platform.pathSeparator}updates');
      } else {
        root = Directory(path);
      }
    } else {
      final support = await getApplicationSupportDirectory();
      root = Directory('${support.path}${Platform.pathSeparator}updates');
    }
    await root.create(recursive: true);

    // Prune stale download directories older than 7 days.
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    try {
      await for (final entity in root.list(followLinks: false)) {
        if (entity is Directory) {
          final name =
              entity.uri.pathSegments.where((p) => p.isNotEmpty).lastOrNull ??
              '';
          if (name.startsWith('download-')) {
            try {
              if ((await entity.stat()).modified.isBefore(cutoff)) {
                await entity.delete(recursive: true);
              }
            } on FileSystemException {
              // Best-effort cache pruning.
            }
          }
        }
      }
    } catch (_) {}

    return root;
  }

  @override
  Future<String> download(
    VerifiedPackage package,
    DownloadCancellation cancellation,
    void Function(int received, int total) onProgress,
  ) async {
    final asset = package.asset;
    if (!isReleaseAssetUrl(asset.url) ||
        !RegExp(r'^Shiori-[\w.\-]+$').hasMatch(asset.name) ||
        asset.size <= 0 ||
        asset.size > 1024 * 1024 * 1024) {
      throw const UpdateException(UpdateProblem.verification);
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    client.findProxy = HttpClient.findProxyFromEnvironment;
    cancellation.abort = () => client.close(force: true);

    Directory? runDir;
    try {
      var uri = asset.url;
      HttpClientResponse? response;
      for (var redirects = 0; redirects <= 5; redirects++) {
        cancellation.check();
        final req = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 20));
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'Shiori-Updater/1.0');
        response = await req.close().timeout(const Duration(seconds: 20));
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final loc = response.headers.value(HttpHeaders.locationHeader);
          await response.drain<void>();
          if (loc == null || redirects == 5) {
            throw const UpdateException(UpdateProblem.verification);
          }
          final target = uri.resolve(loc);
          if (target.scheme != 'https' ||
              target.hasPort ||
              target.userInfo.isNotEmpty ||
              !const {
                'github.com',
                'release-assets.githubusercontent.com',
                'objects.githubusercontent.com',
              }.contains(target.host)) {
            throw const UpdateException(UpdateProblem.verification);
          }
          uri = target;
          continue;
        }
        break;
      }

      if (response == null || response.statusCode != 200) {
        throw const UpdateException(UpdateProblem.network);
      }

      final root = await _cacheRoot();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      runDir = Directory(
        '${root.path}${Platform.pathSeparator}download-$stamp',
      );
      await runDir.create(recursive: true);

      final tmpFile = File(
        '${runDir.path}${Platform.pathSeparator}${asset.name}.part',
      );
      final finalFile = File(
        '${runDir.path}${Platform.pathSeparator}${asset.name}',
      );

      final expectedTotal = response.contentLength > 0
          ? response.contentLength
          : asset.size;

      var received = 0;
      Digest? computedDigest;
      final digestSink = _DigestSink((d) => computedDigest = d);
      final hashConversion = sha256.startChunkedConversion(digestSink);
      final fileSink = tmpFile.openWrite();

      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          cancellation.check();
          fileSink.add(chunk);
          hashConversion.add(chunk);
          received += chunk.length;
          onProgress(received, expectedTotal);
        }
        await fileSink.flush();
      } finally {
        await fileSink.close();
      }
      hashConversion.close();
      cancellation.check();

      final actualHash = computedDigest?.toString() ?? '';
      if (package.sha256 != null &&
          package.sha256!.isNotEmpty &&
          actualHash != package.sha256) {
        throw const UpdateException(UpdateProblem.verification);
      }

      await tmpFile.rename(finalFile.path);
      _verifiedHashes[finalFile.path] = package.sha256 ?? actualHash;
      return finalFile.path;
    } on UpdateException {
      await _cleanupDir(runDir);
      rethrow;
    } on FileSystemException {
      await _cleanupDir(runDir);
      throw const UpdateException(UpdateProblem.storage);
    } catch (_) {
      await _cleanupDir(runDir);
      cancellation.check();
      throw const UpdateException(UpdateProblem.network);
    } finally {
      client.close(force: true);
      cancellation.abort = null;
    }
  }

  @override
  Future<void> open(String path, {String? sha256}) async {
    try {
      final file = File(path);
      if (!file.existsSync()) {
        throw const UpdateException(UpdateProblem.storage);
      }
      final expected = sha256 ?? _verifiedHashes[path];
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('install', <String, dynamic>{
          'path': path,
          'sha256': expected,
        });
      } else {
        final opened = await launchUrl(
          Uri.file(path),
          mode: LaunchMode.externalApplication,
        );
        if (!opened) {
          throw const UpdateException(UpdateProblem.openFailed);
        }
      }
    } on UpdateException {
      rethrow;
    } catch (_) {
      throw const UpdateException(UpdateProblem.openFailed);
    }
  }

  Future<void> _cleanupDir(Directory? dir) async {
    if (dir == null) return;
    try {
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}

class _DigestSink implements Sink<Digest> {
  _DigestSink(this.onDigest);

  final void Function(Digest) onDigest;

  @override
  void add(Digest data) => onDigest(data);

  @override
  void close() {}
}
