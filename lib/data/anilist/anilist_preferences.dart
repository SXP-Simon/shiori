part of 'anilist_models.dart';

/// Only these fields can appear in UpdateUser. A web-only account setting
/// cannot be smuggled in through a text field or an unrecognized option.
enum AniListPreference {
  about('String'),
  profileColor('String'),
  donatorBadge('String'),
  titleLanguage('UserTitleLanguage'),
  staffNameLanguage('UserStaffNameLanguage'),
  airingNotifications('Boolean'),
  restrictMessagesToFollowing('Boolean'),
  activityMergeTime('Int'),
  notificationOptions('[NotificationOptionInput]'),
  disabledListActivity('[ListActivityOptionInput]');

  const AniListPreference(this.inputType);
  final String inputType;

  String? get flagKey => switch (this) {
    notificationOptions => 'enabled',
    disabledListActivity => 'disabled',
    _ => null,
  };
}

/// A short-lived, viewer-only snapshot. The raw About Markdown and privacy
/// settings never go into the public profile cache or shared preferences.
class AniListPreferences {
  const AniListPreferences._({
    required this.viewer,
    required this.values,
    required this.supporter,
    required this.privacy,
    required this.timezone,
  });

  final AniListUser viewer;
  final Map<AniListPreference, Object> values;
  final bool supporter;
  final String privacy;
  final String timezone;

  factory AniListPreferences.fromGraphQl(AniListJson node) {
    final options = _object(node['options']);
    final fields = <AniListPreference, Object>{};
    final supporter = _asInt(node['donatorTier']) > 0;
    for (final key in AniListPreference.values) {
      if (key == AniListPreference.about ||
          key == AniListPreference.donatorBadge && supporter) {
        // Do not trim a Markdown hard break or leading code indentation.
        if (node.containsKey(key.name)) {
          fields[key] = node[key.name]?.toString() ?? '';
        }
        continue;
      }
      final value = options[key.name];
      final flag = key.flagKey;
      if (flag != null && value is List) {
        final flags = <String, bool>{};
        var valid = true;
        for (final row in value) {
          if (row is! Map ||
              row['type'] is! String ||
              row[flag] is! bool ||
              flags.containsKey(row['type'])) {
            valid = false;
            break;
          }
          flags[row['type'] as String] = row[flag] as bool;
        }
        // The API accepts a replacement array. Never rebuild a partial one
        // from a malformed response, as that could enable muted categories.
        if (valid) fields[key] = Map<String, bool>.unmodifiable(flags);
      } else if (flag == null &&
          (value is String || value is bool || value is int)) {
        fields[key] = value;
      }
    }
    return AniListPreferences._(
      viewer: AniListUser.fromGraphQl(node),
      values: Map.unmodifiable(fields),
      supporter: supporter,
      privacy: _string(node['privacy']),
      timezone: _string(options['timezoneName'] ?? options['timezone']),
    );
  }
}

class AniListPreferenceConflict implements Exception {
  const AniListPreferenceConflict(this.current, this.fields);
  final AniListPreferences current;
  final Set<AniListPreference> fields;
}

/// Scalar changes are sparse. Grouped switches are tracked individually so
/// changing one notification cannot reset an unrelated change on the website.
class AniListPreferenceDraft {
  AniListPreferenceDraft(this.base);

  final AniListPreferences base;
  final _changes = <AniListPreference, Object>{};
  final _flags = <AniListPreference, Map<String, bool>>{};
  bool get changed => _changes.isNotEmpty || _flags.isNotEmpty;
  Object? operator [](AniListPreference field) =>
      _changes[field] ?? base.values[field];

  void set(AniListPreference field, Object value) {
    if (field.flagKey != null || !base.values.containsKey(field)) {
      throw ArgumentError('This preference cannot be edited');
    }
    if (base.values[field] == value) {
      _changes.remove(field);
    } else {
      _changes[field] = value;
    }
  }

  Map<String, bool> flags(AniListPreference field) => {
    ...?_options(base, field),
    ...?_flags[field],
  };

  Map<String, bool>? _options(
    AniListPreferences prefs,
    AniListPreference field,
  ) => prefs.values[field] as Map<String, bool>?;

  void setFlag(AniListPreference field, String name, bool value) {
    final initial = _options(base, field)?[name];
    if (initial == null) throw ArgumentError('Unknown setting');
    if (initial == value) {
      _flags[field]?.remove(name);
      if (_flags[field]?.isEmpty == true) _flags.remove(field);
    } else {
      (_flags[field] ??= {})[name] = value;
    }
  }

  AniListJson variablesFor(AniListPreferences current) {
    if (base.viewer.id != current.viewer.id || base.viewer.id <= 0) {
      throw StateError('Account changed');
    }
    final result = <String, Object>{};
    final conflicts = <AniListPreference>{};
    for (final MapEntry(:key, :value) in _changes.entries) {
      final latest = current.values[key];
      if (value == latest) continue;
      if (latest != base.values[key]) conflicts.add(key);
      result[key.name] = value;
    }
    for (final MapEntry(:key, value: changes) in _flags.entries) {
      final latest = _options(current, key);
      if (latest == null ||
          !_options(base, key)!.keys.every(latest.containsKey)) {
        conflicts.add(key);
        continue;
      }
      if (changes.entries.every((e) => e.value == latest[e.key])) continue;
      result[key.name] = [
        for (final option in latest.entries)
          {
            'type': option.key,
            key.flagKey!: changes[option.key] ?? option.value,
          },
      ];
    }
    if (conflicts.isNotEmpty) {
      throw AniListPreferenceConflict(current, conflicts);
    }
    return result;
  }

  /// A missing key cannot count as success, even if other switches in
  /// the same array were returned by the server.
  bool appliedTo(AniListPreferences current) =>
      current.viewer.id == base.viewer.id &&
      _changes.entries.every((e) => current.values[e.key] == e.value) &&
      _flags.entries.every((e) {
        final values = _options(current, e.key);
        return e.value.entries.every((flag) => values?[flag.key] == flag.value);
      });

  /// Do not silently discard a draft if the server no longer returns an
  /// edited field, e.g. a badge after the supporter tier changes.
  bool canRebaseOn(AniListPreferences current) =>
      current.viewer.id == base.viewer.id &&
      _changes.keys.every(current.values.containsKey) &&
      _flags.entries.every((e) {
        final options = _options(current, e.key);
        return options != null &&
            _options(base, e.key)!.keys.every(options.containsKey);
      });

  /// Called only after the user has reviewed the other device's changes.
  AniListPreferenceDraft rebase(AniListPreferences current) {
    if (!canRebaseOn(current)) throw StateError('Profile options changed');
    final next = AniListPreferenceDraft(current);
    _changes.forEach(next.set);
    for (final MapEntry(:key, value: changes) in _flags.entries) {
      for (final MapEntry(key: name, :value) in changes.entries) {
        next.setFlag(key, name, value);
      }
    }
    return next;
  }
}
