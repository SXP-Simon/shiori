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
    "import 'package:flutter/material.dart' hide Card, Badge;",
    reject: false,
  );
  verify(
    "export 'package:flutter/material.dart' hide IconButton;",
    reject: false,
  );
  verify(
    "import 'package:flutter/material.dart' hide Card; final v = m.Card();",
  );
  verify("import 'package:flutter/material.dart' show IconButton;");
  verify('final c = Color.lerp(a, b, 0.5);', reject: false);
  verify('final c = ui.Color.lerp(a, b, 0.5);', reject: false);
  verify('final c = Color.lerp(a, const Color(0xFFFFFFFF), 0.5);');
  verify(
    'final text = Theme.of(c).textTheme.bodySmall?.copyWith(fontSize: 11);',
  );
  verify("final text = style.copyWith(fontFamily: 'Fixed');");
  verify("final text = style.apply(fontFamilyFallback: const ['Fixed']);");
  verify(
    'final text = style.copyWith(fontSize: entry.fontSize);',
    reject: false,
  );
  verify('final text = style.copyWith(color: scheme.primary);', reject: false);
  verify('final area = SelectionArea(child: page);');
  verify('final area = const m.SelectionContainer.disabled(child: page);');
  verify('final area = NouveauSelectionArea(child: page);', reject: false);
  verify('final control = const ui.CupertinoListTile();');
  verify('final control = const SliverAppBar();');
  verify('final control = RangeSlider();');
  verify('void example() => showTimePicker(context: context);');
  verify('final picker = showDatePicker;');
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
  verify('final label = title.copyWith(fontWeight: FontWeight.w600);');
  verify('final label = theme.textTheme.sectionHeading;', reject: false);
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

  verify(
    "import 'package:shiori_recommend/shiori_recommend.dart';",
    reject: false,
  );
  verify("import 'package:shiori_recommend/src/engine.dart';");
  verify("export 'package:shiori_recommend/src/models.dart';");
  verify(
    "import 'dart:io' if (dart.library.html) 'package:shiori_recommend/src/internal.dart';",
  );

  const sha = '1234567890123456789012345678901234567890';
  const recSha = 'abcdef0123456789abcdef0123456789abcdef01';
  const url = 'https://github.com/umbrae-lab/shiori-ui.git';
  const recUrl = 'https://github.com/umbrae-lab/shiori-recommend.git';
  const spec =
      'dependencies: {shiori_ui: {git: {url: "$url", ref: "$sha"}}, shiori_recommend: {git: {url: "$recUrl", ref: "$recSha"}}}';
  const lock =
      'packages: {shiori_ui: {source: git, description: {url: "$url", ref: "$sha", resolved-ref: "$sha"}}, shiori_recommend: {source: git, description: {url: "$recUrl", ref: "$recSha", resolved-ref: "$recSha"}}}';
  if (check.checkDependency(spec, lock).isNotEmpty) {
    throw StateError('Matching remote commits should pass');
  }
  for (final (manifest, pinned) in [
    (spec.replaceAll(sha, 'main'), lock),
    (spec.replaceAll(recSha, 'main'), lock),
    (spec.replaceAll(url, 'https://example.org/shiori-ui.git'), lock),
    (spec.replaceAll(recUrl, 'https://example.org/shiori-recommend.git'), lock),
    (spec, lock.replaceAll(url, 'https://example.org/shiori-ui.git')),
    (spec, lock.replaceAll(recUrl, 'https://example.org/shiori-recommend.git')),
    (spec, lock.replaceFirst('url:', 'path: subdir, url:')),
    (spec.replaceFirst('url:', 'path: subdir, url:'), lock),
    (spec, lock.replaceFirst(sha, 'bad')),
    (spec, lock.replaceFirst(recSha, 'bad')),
    (
      spec,
      'packages: {shiori_ui: {source: path}, shiori_recommend: {source: git, description: {url: "$recUrl", ref: "$recSha", resolved-ref: "$recSha"}}}',
    ),
    (
      spec,
      'packages: {shiori_ui: {source: git, description: {url: "$url", ref: "$sha", resolved-ref: "$sha"}}, shiori_recommend: {source: path}}',
    ),
    ('dependencies: {shiori_ui: any}', lock),
    ('$spec\ndependency_overrides: {shiori_ui: {path: ../shiori-ui}}', lock),
    (
      '$spec\ndependency_overrides: {shiori_recommend: {path: ../shiori-recommend}}',
      lock,
    ),
  ]) {
    if (check.checkDependency(manifest, pinned).isEmpty) {
      throw StateError('Accepted a non-reproducible pin');
    }
  }
}
