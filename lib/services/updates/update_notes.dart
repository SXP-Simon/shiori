/// Compact user-facing changelog highlights; installation guides & checksum
/// tables remain on the GitHub release page (inspired by Panache's update_notes).
List<String> summarizeReleaseNotes(String source, {int maxItems = 6}) {
  final result = <String>[];
  for (final rawLine in source.split('\n')) {
    final trimmed = rawLine.trim();
    if (_isBoilerplateHeading(trimmed)) {
      break;
    }
    final match = RegExp(r'^\s*[-*+]\s+(.+)').firstMatch(rawLine);
    if (match == null) continue;
    final cleaned = _cleanMarkdownLine(match.group(1)!);
    if (cleaned.isEmpty || cleaned.contains('https://')) continue;
    final clipped =
        cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned;
    if (!result.contains(clipped)) {
      result.add(clipped);
    }
    if (result.length >= maxItems) break;
  }
  return result;
}

/// Cleans full GitHub release notes into readable plain sections for the
/// expandable "完整更新日志" view without raw HTML/image/table clutter.
String formatFullReleaseNotes(String source) {
  final lines = <String>[];
  var skippingSection = false;
  for (final raw in source.split('\n')) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('#')) {
      skippingSection = _isBoilerplateHeading(trimmed);
      if (skippingSection) continue;
      final heading = trimmed.replaceFirst(RegExp(r'^#{1,6}\s*'), '').trim();
      if (heading.isNotEmpty) {
        if (lines.isNotEmpty) lines.add('');
        lines.add(heading);
      }
      continue;
    }
    if (skippingSection) continue;
    if (trimmed.startsWith('![') || trimmed.startsWith('|')) continue;
    if (trimmed.startsWith('> [!')) continue;
    final clean = _cleanMarkdownLine(
      trimmed.replaceFirst(RegExp(r'^>\s*'), ''),
    );
    if (clean.isEmpty) {
      if (lines.isNotEmpty && lines.last.isNotEmpty) lines.add('');
      continue;
    }
    lines.add(clean);
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

bool _isBoilerplateHeading(String trimmed) => RegExp(
      r'^#{1,6}\s*(?:下载|选择安装包|安装|校验|界面预览|Download|Install|Assets|Checksums|Preview)',
      caseSensitive: false,
    ).hasMatch(trimmed);

String _cleanMarkdownLine(String input) {
  return input
      .replaceAll(RegExp(r'\s*\(?\[[a-f0-9]{7,40}\]\([^)]*\)\)?'), '')
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]*\)'),
        (m) => m.group(1)!,
      )
      .replaceAllMapped(
        RegExp(r'^\*\*([^*]+)\*\*\s*[:：]?\s*'),
        (m) => '${m.group(1)!}：',
      )
      .replaceAll(RegExp(r'[`*_]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
