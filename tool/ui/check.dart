import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:yaml/yaml.dart';

/// Keep the boundary specific to visual components. Layout, scrolling, text,
/// icons, platform views and non-visual state continue to use Flutter directly.
const _replacements = <String, String>{
  'TextButton': 'NouveauButton(variant: .text, …)',
  'MaterialButton': 'NouveauButton',
  'RawMaterialButton': 'NouveauButton',
  'ToggleButtons': 'NouveauTabs.segmented',
  'OutlinedButtonTheme': 'NouveauButton',
  'FilledButton': 'NouveauButton',
  'ElevatedButton': 'NouveauButton',
  'OutlinedButton': 'NouveauButton(variant: .outlined, …)',
  'IconButton': 'NouveauIconButton',
  'FloatingActionButton': 'NouveauIconButton',
  'ButtonStyle': 'NouveauButtonVariant / NouveauControlSize',
  'ButtonBar': 'NouveauButton / Wrap',
  'FilledButtonTheme': 'NouveauButton',
  'IconButtonTheme': 'NouveauIconButton',
  'TextButtonTheme': 'NouveauButton',
  'CupertinoButton': 'NouveauButton',
  'CupertinoSwitch': 'NouveauSwitch',
  'CupertinoSlider': 'NouveauSlider',
  'CupertinoTextField': 'NouveauTextField',
  'CupertinoActionSheet': 'showNouveauGlassBottomSheet',
  'CupertinoAlertDialog': 'NouveauDialog',
  'showCupertinoDialog': 'showNouveauDialog',
  'showCupertinoModalPopup': 'showNouveauModalSheet',
  'CupertinoActivityIndicator': 'NouveauSpinner',
  'CupertinoPageScaffold': 'NouveauPage',
  'CupertinoNavigationBar': 'NouveauAppBar',
  'CupertinoSliverNavigationBar': 'extend NouveauAppBar in shiori-ui',
  'CupertinoTabScaffold': 'NouveauAdaptiveShell',
  'CupertinoTabBar': 'PrismGlassDock',
  'CupertinoListSection': 'PrismGroupedCard',
  'CupertinoListTile': 'NouveauListTile / PrismListRow',
  'CupertinoSearchTextField': 'NouveauSearchBar',
  'CupertinoTextFormFieldRow': 'NouveauTextField',
  'CupertinoSlidingSegmentedControl': 'PrismSegmentedPill / NouveauTabs',
  'CupertinoSegmentedControl': 'PrismSegmentedPill / NouveauTabs',
  'CupertinoCheckbox': 'NouveauCheckboxTile',
  'CupertinoRadio': 'NouveauChoiceCard',
  'CupertinoSliverRefreshControl': 'NouveauRefreshIndicator',
  'CupertinoPicker': 'NouveauDropdown / NouveauSelectPill',
  'CupertinoDatePicker': 'a calendar component in shiori-ui',
  'CupertinoTimerPicker': 'a time picker in shiori-ui',
  'Material': 'NouveauCard / NouveauContentPanel',
  'Ink': 'NouveauCard',
  'InkWell': 'PrismPress / NouveauButton',
  'InkResponse': 'PrismPress / NouveauButton',
  'Tooltip': 'NouveauTooltip',
  'SelectableText': 'NouveauSelectableText',
  'SelectableRegion': 'NouveauSelectionArea',
  'SelectionArea': 'NouveauSelectionArea',
  'SelectionContainer': 'NouveauSelectionArea',
  'Scaffold': 'NouveauPage',
  'RefreshIndicator': 'NouveauRefreshIndicator',
  'ReorderableList': 'NouveauReorderableList',
  'SliverReorderableList': 'NouveauReorderableList',
  'ReorderableListView': 'NouveauReorderableList',
  'ReorderableDragStartListener': 'NouveauReorderableRow',
  'ReorderableDelayedDragStartListener': 'NouveauReorderableRow',
  'showLicensePage': 'NouveauLicensePage',
  'LicensePage': 'NouveauLicensePage',
  'MaterialBanner': 'NouveauNoticeBanner',
  'NavigationBar': 'NouveauAdaptiveShell',
  'NavigationRail': 'NouveauAdaptiveShell',
  'NavigationDrawer': 'NouveauAdaptiveShell',
  'Drawer': 'NouveauAdaptiveShell',
  'BottomAppBar': 'PrismGlassDock',
  'BottomNavigationBar': 'PrismGlassDock',
  'SearchAnchor': 'NouveauSearchBar',
  'TextField': 'NouveauTextField',
  'TextFormField': 'NouveauTextField',
  'InputDecoration': 'NouveauTextField',
  'InputBorder': 'NouveauTextField',
  'OutlineInputBorder': 'NouveauTextField',
  'UnderlineInputBorder': 'NouveauTextField',
  'FormField': 'NouveauTextField / NouveauDropdown',
  'SearchBar': 'NouveauSearchBar',
  'SegmentedButton': 'PrismSegmentedPill / NouveauTabs',
  'TabBar': 'NouveauTabs',
  'DropdownButton': 'NouveauDropdown / NouveauSelectPill',
  'DropdownButtonFormField': 'NouveauDropdown',
  'DropdownButtonHideUnderline': 'NouveauDropdown',
  'DropdownMenu': 'NouveauDropdown',
  'DropdownMenuItem': 'NouveauDropdown',
  'DropdownMenuEntry': 'NouveauDropdown',
  'showMenu': 'NouveauMenu',
  'PopupMenuButton': 'NouveauMenu',
  'PopupMenuItem': 'NouveauMenuItem',
  'PopupMenuDivider': 'NouveauMenu',
  'MenuAnchor': 'NouveauMenu',
  'SubmenuButton': 'NouveauMenu',
  'MenuItemButton': 'NouveauMenuItem',
  'BackButton': 'NouveauIconButton / NouveauAppBar',
  'CloseButton': 'NouveauIconButton / NouveauAppBar',
  'SliverAppBar': 'extend NouveauAppBar in shiori-ui',
  'AppBar': 'NouveauAppBar',
  'ListTile': 'NouveauListTile / PrismListRow',
  'Switch': 'NouveauSwitch',
  'SwitchListTile': 'NouveauSwitchTile',
  'CheckboxListTile': 'NouveauCheckboxTile',
  'Checkbox': 'NouveauCheckboxTile / NouveauChoiceCard',
  'Radio': 'NouveauChoiceCard',
  'RadioListTile': 'NouveauChoiceCard',
  'Slider': 'NouveauSlider',
  'RangeSlider': 'extend NouveauSlider in shiori-ui',
  'showDatePicker': 'a date picker in shiori-ui',
  'showDateRangePicker': 'a date picker in shiori-ui',
  'CalendarDatePicker': 'a date picker in shiori-ui',
  'DatePickerDialog': 'a date picker in shiori-ui',
  'showTimePicker': 'a time picker in shiori-ui',
  'TimePickerDialog': 'a time picker in shiori-ui',
  'ExpansionTile': 'NouveauExpansionTile',
  'Chip': 'NouveauChip',
  'ActionChip': 'NouveauChip.action',
  'InputChip': 'NouveauChip.input',
  'FilterChip': 'NouveauChip.choice / NouveauSelectablePill',
  'ChoiceChip': 'NouveauChip.choice / NouveauSelectablePill',
  'RawChip': 'NouveauChip',
  'CircleAvatar': 'NouveauAvatar',
  'LinearProgressIndicator': 'NouveauProgressBar',
  'CircularProgressIndicator': 'NouveauSpinner',
  'Card': 'NouveauCard / PrismGroupedCard',
  'Divider': 'NouveauDivider',
  'VerticalDivider': 'NouveauDivider / NouveauTabs',
  'Badge': 'NouveauBadge',
  'SnackBar': 'showToast / showNouveauToast',
  'SnackBarAction': 'showToast / showNouveauToast',
  'showSnackBar': 'showToast / showNouveauToast',
  'showDialog': 'showNouveauDialog / showNouveauConfirmation',
  'showGeneralDialog': 'showNouveauDialog',
  'showAdaptiveDialog': 'showNouveauDialog',
  'AlertDialog': 'NouveauDialog',
  'SimpleDialog': 'NouveauDialog',
  'Dialog': 'NouveauDialog',
  'showModalBottomSheet': 'showNouveauModalSheet',
  'showBottomSheet': 'showNouveauModalSheet',
  'BottomSheet': 'NouveauGlassBottomSheet',
  'BoxDecoration': 'NouveauContentPanel or a shiori-ui component',
  'ShapeDecoration': 'NouveauContentPanel or a shiori-ui component',
  'DecoratedBox': 'NouveauContentPanel or a shiori-ui component',
  'LinearGradient': 'a surface in shiori-ui',
  'RadialGradient': 'a surface in shiori-ui',
  'BorderRadius': 'NouveauMetrics or a surface in shiori-ui',
  'RoundedRectangleBorder': 'a surface in shiori-ui',
  'BoxShadow': 'a surface in shiori-ui',
  'CustomPaint': 'a painter in shiori-ui',
  'CustomPainter': 'a painter in shiori-ui',
  'FontWeight': 'NouveauTypography on Theme.of(context).textTheme',
  'Colors': 'context.nouveau / NouveauColors',
  'CupertinoColors': 'context.nouveau / NouveauColors',
  'MaterialSeekBar': 'NouveauCinemaSeekBar',
  'MaterialDesktopSeekBar': 'NouveauCinemaSeekBar',
  'MaterialPlayOrPauseButton': 'NouveauCinemaPlayPauseButton',
  'MaterialDesktopPlayOrPauseButton': 'NouveauCinemaPlayPauseButton',
  'MaterialFullscreenButton': 'NouveauCinemaFullscreenButton',
  'MaterialDesktopFullscreenButton': 'NouveauCinemaFullscreenButton',
  'MaterialPositionIndicator': 'NouveauCinemaPositionIndicator',
  'MaterialDesktopPositionIndicator': 'NouveauCinemaPositionIndicator',
  'MaterialVideoControls': 'CinemaControls / NouveauCinemaTransport',
  'MaterialDesktopVideoControls': 'CinemaControls / NouveauCinemaTransport',
  'CupertinoVideoControls': 'CinemaControls / NouveauCinemaTransport',
};

class _UiVisitor extends RecursiveAstVisitor<void> {
  _UiVisitor(this.path, this.unit);
  final String path;
  final CompilationUnit unit;
  final findings = <String>[];

  void report(int offset, String problem, String replacement) {
    final here = unit.lineInfo.getLocation(offset);
    findings.add(
      '$path:${here.lineNumber}:${here.columnNumber}  $problem → $replacement',
    );
  }

  void _check(String name, int offset) {
    final target = _replacements[name];
    if (target != null) report(offset, name, target);
  }

  void _uri(StringLiteral uri) {
    final value = uri.stringValue ?? '';
    if ((value.startsWith('package:shiori_ui/') &&
            value != 'package:shiori_ui/shiori_ui.dart') ||
        value.contains('shiori-ui/lib/')) {
      report(uri.offset, value, 'package:shiori_ui/shiori_ui.dart');
    }
    if ((value.startsWith('package:shiori_recommend/') &&
            value != 'package:shiori_recommend/shiori_recommend.dart') ||
        value.contains('shiori-recommend/lib/')) {
      report(
        uri.offset,
        value,
        'package:shiori_recommend/shiori_recommend.dart',
      );
    }
  }

  @override
  void visitImportDirective(ImportDirective node) {
    _uri(node.uri);
    for (final alternate in node.configurations) {
      _uri(alternate.uri);
    }
    super.visitImportDirective(node);
  }

  @override
  void visitExportDirective(ExportDirective node) {
    _uri(node.uri);
    for (final alternate in node.configurations) {
      _uri(alternate.uri);
    }
    super.visitExportDirective(node);
  }

  // 'hide' removes identifiers from scope. Keep checking every actual use.
  @override
  void visitHideCombinator(HideCombinator node) {}

  // An unresolved Dart parse represents many constructor calls as method
  // invocations. Cover identifiers as well as explicit const/new and types.
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _check(node.name, node.offset);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    // Before resolution, a named constructor such as const Button.filled()
    // can be parsed as a type called 'filled' with a prefix called 'Button'.
    final prefix = node.importPrefix?.name;
    if (prefix != null) _check(prefix.lexeme, prefix.offset);
    _check(node.name.lexeme, node.name.offset);
    super.visitNamedType(node);
  }

  void _constructor(String type, ArgumentList args, int offset) {
    if (type == 'TextStyle' || type == 'TextTheme') {
      report(offset, type, 'Theme.of(context).textTheme / NouveauFormMessage');
    }
    if (type == 'ThemeData' || type == 'ColorScheme') {
      report(offset, type, 'buildNouveauTheme');
    }
    // A BBCode named color is input data from the service. Dynamic decoding
    // (e.g. Color(int.parse(profileHex))) is also a legitimate data conversion.
    if (path == 'lib/data/bangumi/bangumi_bbcode.dart') return;
    if (type != 'Color' && type != 'MaterialColor') return;
    if (args.arguments.any((arg) {
      final value = arg is NamedExpression ? arg.expression : arg;
      return value is IntegerLiteral || value is DoubleLiteral;
    })) {
      report(offset, type, 'context.nouveau / NouveauColors');
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    final prefix = type.importPrefix?.name;
    if (prefix != null) {
      _constructor(prefix.lexeme, node.argumentList, prefix.offset);
    }
    _constructor(type.name.lexeme, node.argumentList, type.name.offset);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName;
    _constructor(name.name, node.argumentList, name.offset);
    if (name.name == 'copyWith' || name.name == 'apply') {
      for (final arg
          in node.argumentList.arguments.whereType<NamedExpression>()) {
        final key = arg.name.label.name;
        final value = arg.expression;
        if (key == 'fontSize' &&
                (value is IntegerLiteral || value is DoubleLiteral) ||
            key == 'fontFamily' &&
                value is StringLiteral &&
                value.stringValue != null ||
            key == 'fontFamilyFallback' && value is ListLiteral) {
          report(
            arg.offset,
            key,
            'Theme.of(context).textTheme or a role in shiori-ui',
          );
        }
      }
    }
    // The numeric fraction in Color.lerp is an interpolation parameter.
    // Recurse into arguments so any literal endpoint is still checked.
    if (name.name == 'lerp' || name.name == 'estimateBrightnessForColor') {
      super.visitMethodInvocation(node);
      return;
    }
    final target = node.target;
    if (target is SimpleIdentifier) {
      _constructor(target.name, node.argumentList, target.offset);
    } else if (target is PrefixedIdentifier) {
      _constructor(
        target.identifier.name,
        node.argumentList,
        target.identifier.offset,
      );
    }
    super.visitMethodInvocation(node);
  }
}

List<String> checkSource(String path, String source) {
  final parsed = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  );
  final visitor = _UiVisitor(path, parsed.unit);
  for (final error in parsed.errors) {
    visitor.report(error.offset, error.message, 'Fix the Dart syntax first');
  }
  parsed.unit.accept(visitor);
  return visitor.findings;
}

List<String> checkDependency(String manifest, String lockfile) {
  final spec = loadYaml(manifest);
  final lock = loadYaml(lockfile);
  final findings = <String>[];
  const pinnedPackages = [
    ('shiori_ui', 'https://github.com/umbrae-lab/shiori-ui.git'),
    ('shiori_recommend', 'https://github.com/umbrae-lab/shiori-recommend.git'),
  ];
  for (final (name, repo) in pinnedPackages) {
    final dependency = spec['dependencies']?[name];
    final git = dependency is Map ? dependency['git'] : null;
    final pin = lock['packages']?[name];
    final resolved = pin?['description'];
    if (dependency is! Map ||
        dependency.containsKey('path') ||
        git is! Map ||
        (git['path'] ?? '.') != '.' ||
        git['url'] != repo ||
        !RegExp(r'^[0-9a-f]{40}$').hasMatch('${git['ref']}') ||
        spec['dependency_overrides']?[name] != null ||
        pin?['source'] != 'git' ||
        resolved is! Map ||
        (resolved['path'] ?? '.') != '.' ||
        resolved['url'] != repo ||
        resolved['ref'] != git['ref'] ||
        resolved['resolved-ref'] != git['ref']) {
      findings.add(
        'pubspec.yaml / pubspec.lock  $name → pin the same full Git commit in both files',
      );
    }
  }
  return findings;
}

void main() {
  final root = Platform.script.resolve('../../');
  final files =
      Directory.fromUri(root.resolve('lib/'))
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final findings = checkDependency(
    File.fromUri(root.resolve('pubspec.yaml')).readAsStringSync(),
    File.fromUri(root.resolve('pubspec.lock')).readAsStringSync(),
  );
  for (final file in files) {
    final relative = file.uri.toString().substring(root.toString().length);
    findings.addAll(checkSource(relative, file.readAsStringSync()));
  }
  if (files.isEmpty) {
    throw StateError('No application sources in ${root.path}lib');
  }
  if (findings.isEmpty) {
    stdout.writeln(
      'Shiori UI boundary passed for ${files.length} Dart files and the dependency lock.',
    );
  } else {
    for (final finding in findings) {
      stderr.writeln(finding);
    }
    stderr.writeln(
      '${findings.length} UI issues. See AGENTS.md and docs/ui.zh-CN.md.',
    );
    exitCode = 1;
  }
}
