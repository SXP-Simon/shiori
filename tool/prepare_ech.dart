// Keep the deployment target of the macOS bridge consistent with Shiori.
// Flutter 3.44.8 passes a fixed 13.0 to native build hooks on both Mac CPUs.
// MSVC C2026 rejects ech_http 0.2.4's 200 KB raw string. In a project-local
// build copy, express exactly the same CA bytes as an array. Keep the Pub
// cache, project manifest, dependency checksums and trust configuration intact.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const _pemHash =
    '796f1389bfea13c0ed78f663b765baaff54a508e5483786bd6ece73c5e3e3cbe';
const _hookHash =
    '73966df0b377a649ece7ce27f6c297f479e0dcf3cee1b88c40fddcd0a15b19b7';
const _templateHash =
    'bb96f08e6c6db49de20d0cac1508e0a169af35e5db2f00b98b0af7b01f9b08f5';

String _header(List<int> pem) {
  if (sha256.convert(pem).toString() != _pemHash) {
    throw StateError('Check the new ech_http CA bundle before updating.');
  }
  final out = StringBuffer('''
#pragma once
#include <string>
inline const std::string &eh_ca_bundle() {
  static constexpr unsigned char pem[] = {
''');
  for (var i = 0; i < pem.length; i++) {
    out.write('${pem[i]},');
    if (i % 32 == 31) out.writeln();
  }
  return (out..write('''
  };
  static const std::string roots(reinterpret_cast<const char *>(pem), sizeof(pem));
  return roots;
}
'''))
      .toString();
}

String _macHook(String hook) {
  const standard =
      'final version = math.max(minimum, code.macOS.targetVersion);';
  const local = 'final version = minimum;';
  final result = hook.replaceFirst(standard, local);
  final restored = result.replaceFirst(local, standard);
  if (!result.contains(local) ||
      sha256.convert(utf8.encode(restored)).toString() != _hookHash) {
    throw StateError('Unexpected macOS build hook.');
  }
  return result;
}

void main() {
  if (Platform.isWindows || Platform.isMacOS) {
    prepareEch(Directory.current, windows: Platform.isWindows);
  }
}

void prepareEch(Directory project, {required bool windows}) {
  final config = File.fromUri(
    project.absolute.uri.resolve('.dart_tool/package_config.json'),
  );
  final data = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  final package = (data['packages'] as List).singleWhere(
    (p) => p['name'] == 'ech_http',
  );
  final source = Directory.fromUri(config.uri.resolve(package['rootUri']));
  final root = config.parent.uri.resolve('shiori/ech_http-0.2.4/');
  final template = source.uri.resolve(
    windows ? 'src/ca_bundle.h.in' : 'hook/build.dart',
  );
  final original = File.fromUri(template).readAsBytesSync();
  final existing = source.uri == root;
  if (windows &&
      !existing &&
      sha256.convert(original).toString() != _templateHash) {
    throw StateError('Review the CA header for this ech_http release.');
  }
  final replacement = windows
      ? _header(
          File.fromUri(source.uri.resolve('src/cacert.pem')).readAsBytesSync(),
        )
      : _macHook(utf8.decode(original));
  if (existing) {
    if (utf8.decode(original) != replacement) {
      throw StateError('Run flutter pub get again to refresh ech_http.');
    }
    return;
  }
  for (final entry
      in source
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()) {
    final path = entry.uri.path.substring(source.uri.path.length);
    if (path != 'pubspec.yaml' &&
        path != 'LICENSE' &&
        !const ['lib/', 'src/', 'hook/'].any(path.startsWith)) {
      continue;
    }
    final dest = File.fromUri(root.resolve(path));
    dest.parent.createSync(recursive: true);
    if (entry.uri == template) {
      dest.writeAsStringSync(replacement);
    } else {
      entry.copySync(dest.path);
    }
  }
  // Only the generated package map for this build changes. A fresh pub get
  // restores the original root from the lockfile. No global overrides.
  package['rootUri'] = root.toString();
  final next = File('${config.path}.tmp');
  next.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(data)}\n',
  );
  next.renameSync(config.path);
}
