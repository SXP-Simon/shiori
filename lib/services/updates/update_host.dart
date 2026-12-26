import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' show min;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shiori/services/updates/update_model.dart';

class NativeUpdateHost implements UpdateHost {
  NativeUpdateHost({
    HttpClient Function()? clientFactory,
    Future<Directory> Function()? cacheRoot,
    String? operatingSystem,
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _cacheRoot = cacheRoot ?? _defaultCacheRoot,
       _operatingSystem = operatingSystem ?? Platform.operatingSystem;

  final HttpClient Function() _clientFactory;
  final Future<Directory> Function() _cacheRoot;
  final String _operatingSystem;

  static const MethodChannel _channel = MethodChannel(
    'io.shiori.nouveau.shiori/updates',
  );

  final _verifiedHashes = <String, String>{};

  @override
  Future<InstalledApp> installed() async {
    final info = await PackageInfo.fromPlatform();
    final buildNum = int.tryParse(info.buildNumber) ?? 0;

    if (_operatingSystem == 'android') {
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
      Abi.windowsArm64 ||
      Abi.linuxArm64 ||
      Abi.macosArm64 ||
      Abi.iosArm64 => 'arm64',
      _ => 'unknown',
    };
    // Apple's bundle short version is numeric. Keep the pre-release suffix
    // for semantic ordering so an eventual stable build is still offered.
    const releaseVersion = String.fromEnvironment('SHIORI_VERSION');
    return InstalledApp(
      (_operatingSystem == 'ios' || _operatingSystem == 'macos') &&
              releaseVersion.isNotEmpty
          ? releaseVersion
          : info.version,
      UpdateTarget(_operatingSystem, arch),
      buildNumber: buildNum,
    );
  }

  static Future<Directory> _defaultCacheRoot() async {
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
    final compressed = package.gzipAsset;
    final digest = RegExp(r'^[0-9a-f]{64}$');
    if (!asset.isDownloadable ||
        (compressed != null &&
            (!asset.acceptsGzip(compressed) ||
                !digest.hasMatch(package.sha256 ?? '') ||
                !digest.hasMatch(package.gzipSha256 ?? '')))) {
      throw const UpdateException(UpdateProblem.verification);
    }

    final client = _clientFactory()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20);
    client.findProxy = HttpClient.findProxyFromEnvironment;
    cancellation.abort = () => client.close(force: true);

    Directory? runDir;
    try {
      var uri = package.transferAsset.url;
      HttpClientResponse? response;
      for (var redirects = 0; redirects <= 5; redirects++) {
        cancellation.check();
        final req = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 20));
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'Shiori-Updater/1.0');
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        response = await req.close().timeout(const Duration(seconds: 20));
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final loc = response.headers.value(HttpHeaders.locationHeader);
          await response.listen(null).cancel();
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
      if (response.contentLength >= 0 &&
          response.contentLength != package.transferSize) {
        throw const UpdateException(UpdateProblem.verification);
      }

      final root = await _cacheRoot();
      runDir = await root.createTemp('download-');

      final tmpFile = File(
        '${runDir.path}${Platform.pathSeparator}${asset.name}.part',
      );
      final finalFile = File(
        '${runDir.path}${Platform.pathSeparator}${asset.name}',
      );

      final actualHash = await _savePackage(
        response.timeout(const Duration(seconds: 30)),
        tmpFile,
        package,
        cancellation,
        onProgress,
      );
      cancellation.check();
      await tmpFile.rename(finalFile.path);
      cancellation.check();
      _verifiedHashes[finalFile.path] = actualHash;
      return finalFile.path;
    } on UpdateException {
      await _cleanupDir(runDir);
      cancellation.check();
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
      if (!await file.exists()) {
        throw const UpdateException(UpdateProblem.storage);
      }
      final expected = sha256 ?? _verifiedHashes[path];
      if (_operatingSystem == 'android') {
        await _channel.invokeMethod<void>('install', <String, dynamic>{
          'path': path,
          'sha256': expected,
        });
        return;
      }

      // A package may have changed after download or between open attempts.
      if (expected == null ||
          (await crypto.sha256.bind(file.openRead()).first).toString() !=
              expected) {
        throw const UpdateException(UpdateProblem.verification);
      }

      if (_operatingSystem == 'ios') {
        final exported = await _channel.invokeMethod<bool>('export', {
          'path': path,
        });
        if (exported == false) {
          throw const UpdateException(UpdateProblem.cancelled);
        }
        if (exported == null) {
          throw const UpdateException(UpdateProblem.openFailed);
        }
        return;
      }

      final opened = await launchUrl(
        Uri.file(path),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        throw const UpdateException(UpdateProblem.openFailed);
      }
    } on UpdateException {
      rethrow;
    } on FileSystemException {
      throw const UpdateException(UpdateProblem.storage);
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

/// Hash the bytes on the wire separately from the signed file. Feed the
/// inflater in bounded slices and await each write before requesting more
/// output, even when a small compressed block expands into many megabytes.
Future<String> _savePackage(
  Stream<List<int>> response,
  File target,
  VerifiedPackage package,
  DownloadCancellation cancellation,
  void Function(int received, int total) onProgress,
) async {
  final fileHash = _Checksum();
  final transferHash = package.gzipAsset == null ? null : _Checksum();
  final inflater = transferHash == null
      ? null
      : RawZLibFilter.inflateFilter(gzip: true);
  var received = 0;
  var written = 0;
  final file = await target.open(mode: FileMode.write);

  Future<void> write(List<int> bytes) async {
    cancellation.check();
    written += bytes.length;
    if (written > package.asset.size) {
      throw const UpdateException(UpdateProblem.verification);
    }
    fileHash.bytes.add(bytes);
    await file.writeFrom(bytes);
  }

  try {
    const blockSize = 32 * 1024;
    await for (final chunk in response) {
      cancellation.check();
      if (received + chunk.length > package.transferSize) {
        throw const UpdateException(UpdateProblem.verification);
      }
      for (var start = 0; start < chunk.length; start += blockSize) {
        cancellation.check();
        final end = min(start + blockSize, chunk.length);
        final block = chunk is Uint8List
            ? Uint8List.sublistView(chunk, start, end)
            : Uint8List.fromList(chunk.sublist(start, end));
        if (inflater == null) {
          await write(block);
        } else {
          _checkGzipFrame(block, received, package);
          transferHash!.bytes.add(block);
          for (final bytes in _inflate(inflater, block)) {
            await write(bytes);
          }
        }
        received += block.length;
        onProgress(received, package.transferSize);
      }
    }
    cancellation.check();
    if (received != package.transferSize ||
        transferHash?.finish() != package.gzipSha256) {
      throw const UpdateException(UpdateProblem.verification);
    }
    if (inflater != null) {
      for (final bytes in _inflate(inflater, null)) {
        await write(bytes);
      }
    }
    final hash = fileHash.finish();
    if (written != package.asset.size ||
        (package.sha256 != null && hash != package.sha256) ||
        await file.length() != written) {
      throw const UpdateException(UpdateProblem.verification);
    }
    return hash;
  } finally {
    await file.close();
  }
}

// The platform inflater can also accept zlib data or a missing gzip trailer
// after producing all output. Require gzip magic, DEFLATE and the final ISIZE
// (little endian), even if the network splits those fields across blocks.
void _checkGzipFrame(Uint8List block, int offset, VerifiedPackage package) {
  void check(int position, int expected) {
    final index = position - offset;
    if (index >= 0 && index < block.length && block[index] != expected) {
      throw const UpdateException(UpdateProblem.verification);
    }
  }

  if (offset < 3) {
    check(0, 0x1f);
    check(1, 0x8b);
    check(2, 8);
  }
  final sizeOffset = package.transferSize - 4;
  if (offset + block.length > sizeOffset) {
    for (var i = 0; i < 4; i++) {
      check(sizeOffset + i, (package.asset.size >> (8 * i)) & 0xff);
    }
  }
}

Iterable<List<int>> _inflate(RawZLibFilter inflater, Uint8List? input) sync* {
  try {
    if (input != null) inflater.process(input, 0, input.length);
    while (true) {
      final block = inflater.processed(
        flush: input == null,
        end: input == null,
      );
      if (block == null) return;
      yield block;
    }
  } catch (_) {
    throw const UpdateException(UpdateProblem.verification);
  }
}

class _Checksum implements Sink<crypto.Digest> {
  late final bytes = crypto.sha256.startChunkedConversion(this);
  late final String _value;

  String finish() {
    bytes.close();
    return _value;
  }

  @override
  void add(crypto.Digest data) => _value = data.toString();

  @override
  void close() {}
}
