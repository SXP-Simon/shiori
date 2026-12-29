/// EPUB positions refer to a section and a paragraph. CBZ uses a page
/// index and an optional vertical offset in millionths of the page height.
/// Both values are zero-based and local to one file.
class LocalReadingPosition {
  const LocalReadingPosition({required this.section, this.offset = 0});

  final int section;
  final int offset;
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
