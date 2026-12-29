/// EPUB positions refer to a spine section and a paragraph. For CBZ the
/// section is a page index. Both values are zero-based and local to one file.
class LocalReadingPosition {
  const LocalReadingPosition({
    required this.section,
    this.offset = 0,
    this.character = 0,
  });

  final int section;
  final int offset;

  /// A UTF-16 offset within an EPUB paragraph taller than the viewport.
  final int character;
}

/// Readers never need the original file path or the account's remote IDs.
class LocalReadingSession {
  const LocalReadingSession({
    this.initial,
    required this.save,
    required this.forget,
  });

  final LocalReadingPosition? initial;
  final Future<bool> Function(LocalReadingPosition position) save;
  final Future<bool> Function() forget;
}
