import 'check.dart' as check;

void main() {
  const path = 'lib/ui/page.dart';

  void verify(String source, {bool reject = true}) {
    final errors = check.checkSource(path, source);
    if (errors.isNotEmpty != reject ||
        errors.any((e) => e.contains('syntax'))) {
      throw StateError('Unexpected result for $source\n$errors');
    }
  }

  verify('''
// A comment mentioning FilledButton and showDialog is harmless.
import 'package:shiori_ui/shiori_ui.dart';
Widget example() => const Column(children: [
  Text('TextButton('),
  NouveauButton(label: Text('Save'), onPressed: null),
]);
''', reject: false);
  verify('final c = context.nouveau.scheme.primary;', reject: false);
  verify(
    'Color fromHex(String value) => Color(int.parse(value));',
    reject: false,
  );
  verify("import 'package:shiori_ui/src/cards/private.dart';");
  verify("export 'package:shiori_ui/src/cards/private.dart';");
  verify(
    "import 'dart:io' if (dart.library.html) 'package:shiori_ui/src/internal.dart';",
  );
  verify(
    "import 'package:flutter/material.dart' as m; final save = m.FilledButton.icon(icon: icon, label: text, onPressed: null);",
  );
  verify('const save = TextButton(onPressed: null, child: Text("Save"));');
  verify('final action = IconButton.new;');
  verify(
    'void act() => showModalBottomSheet<bool>(context: context, builder: build);',
  );
  verify('final color = Colors.white;');
  verify('final color = const Color(0xFFFFFFFF);');
  verify('final color = Color.fromARGB(255,0,0,0);');
  verify('const color = const Color.fromARGB(255,0,0,0);');
  verify('const color = const ui.Color.fromARGB(255,0,0,0);');
  verify(
    'final action = const m.FilledButton.tonal(onPressed: null, child: Text("Save"));',
  );
  verify('final color = ui.Color.fromRGBO(13, 24, 36, 1);');
  verify('final label = TextStyle(fontSize: 11);');
  verify(
    'TextStyle? style(BuildContext c) => Theme.of(c).textTheme.bodySmall;',
    reject: false,
  );
  verify('final a = sdk.MaterialDesktopFullscreenButton();');
  verify(
    'Widget build() => const CupertinoButton.filled(onPressed: null, child: Text("Go"));',
  );
  verify('final menu = DropdownButtonFormField<int>();');
  verify('typedef WrapButton = OutlinedButton;');
  verify('class MyInput extends lib.TextField {}');
  verify('final a = const Scaffold(body: SizedBox());');
  verify(
    'final a = NouveauPage(body: NouveauRefreshIndicator(onRefresh: reload, child: list));',
    reject: false,
  );
  verify('final a = NouveauSelectableText("CupertinoButton");', reject: false);
  verify(
    'final a = RefreshIndicator.adaptive(onRefresh: reload, child: list);',
  );
  verify('final a = const MaterialButton();');
  verify('final x = const BoxDecoration();');
  verify('class Mark extends CustomPainter {}');

  const sha = '1234567890123456789012345678901234567890';
  const url = 'https://github.com/SXP-Simon/shiori-ui.git';
  const spec = 'dependencies: {shiori_ui: {git: {url: "$url", ref: "$sha"}}}';
  const lock =
      'packages: {shiori_ui: {source: git, description: {url: "$url", ref: "$sha", resolved-ref: "$sha"}}}';
  if (check.checkDependency(spec, lock).isNotEmpty) {
    throw StateError('A matching remote commit should pass');
  }
  for (final (manifest, pinned) in [
    (spec.replaceAll(sha, 'main'), lock),
    (spec.replaceAll(url, 'https://example.org/shiori-ui.git'), lock),
    (spec, lock.replaceAll(url, 'https://example.org/shiori-ui.git')),
    (spec, lock.replaceFirst('url:', 'path: subdir, url:')),
    (spec.replaceFirst('url:', 'path: subdir, url:'), lock),
    (spec, lock.replaceFirst(sha, 'bad')),
    (spec, 'packages: {shiori_ui: {source: path}}'),
    ('dependencies: {shiori_ui: any}', lock),
    ('$spec\ndependency_overrides: {shiori_ui: {path: ../shiori-ui}}', lock),
  ]) {
    if (check.checkDependency(manifest, pinned).isEmpty) {
      throw StateError('Accepted a non-reproducible pin');
    }
  }
}
