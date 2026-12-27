import 'dart:io';

/// Passive check at episode boundaries. No web requests, connection polling,
/// location access or persisted network identifiers. A disappearing interface
/// alone isn't evidence of a switch; wait for a stable replacement.
class PlaybackEnvironment {
  PlaybackEnvironment({Future<String?> Function()? sample})
    : _sample = sample ?? _interfaceNames;

  final Future<String?> Function() _sample;
  String? _previous;
  int _generation = 0;

  static Future<String?> _interfaceNames() async {
    final interfaces = await NetworkInterface.list();
    final names = interfaces.map((item) => item.name).toSet().toList()..sort();
    return names.isEmpty ? null : names.join('\n');
  }

  Future<bool> changed() async {
    final generation = ++_generation;
    try {
      final current = await _sample().timeout(
        const Duration(milliseconds: 180),
      );
      if (generation != _generation || current == null) return false;
      final previous = _previous;
      if (previous == null) _previous = current;
      if (previous == null || current == previous) return false;
      // Debounce an apparent change before releasing failed lines.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (generation != _generation) return false;
      final confirmed = await _sample().timeout(
        const Duration(milliseconds: 180),
      );
      if (generation != _generation || confirmed != current) return false;
      _previous = current;
      return true;
    } catch (_) {
      // Platforms can restrict network interface enumeration. Explicit
      // recheck in the picker also covers changes invisible to the OS.
      return false;
    }
  }
}
