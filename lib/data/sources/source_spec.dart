import 'dart:convert';

import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/core/xpath/tiny_xpath.dart';

import 'source_directories.dart';
import 'source_http.dart';
import 'source_models.dart';
import 'source_tiers.dart';

export 'source_directories.dart'
    show
        kazumiDirectory,
        kazumiCdnDirectory,
        kazumiFastlyDirectory,
        animekoSubsDirectory;
export 'source_tiers.dart'
    show
        defaultFallbackTier,
        demotedChannelTier,
        formatSourceTier,
        recommendedSourceTier;

typedef JsonMap = Map<String, dynamic>;

const badRule = SourceFailure(SourceIssue.invalid);
const unsupportedRule = SourceFailure(SourceIssue.unsupported);

JsonMap asMap(Object? value) {
  if (value == null) return const {};
  if (value is! JsonMap) throw badRule;
  return value;
}

String field(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is! String && value is! num) throw badRule;
  return value.toString().trim();
}

String cleanSourceLabel(String value) {
  final clean = value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();
  return clean.length > 180 ? '' : clean;
}

int? _parseTier(Object? raw) {
  if (raw == null) return null;
  final parsed = raw is int ? raw : int.tryParse(raw.toString().trim());
  if (parsed == null || parsed < 0 || parsed > 6) return null;
  return parsed;
}

Map<String, int> _parseChannelTiers(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, int>{};
  for (final entry in raw.entries.take(64)) {
    final key = cleanSourceLabel(entry.key.toString());
    final tier = _parseTier(entry.value);
    if (key.isEmpty || key.length > 80 || tier == null) continue;
    out[key] = tier;
  }
  return out;
}

enum SourceFormat { xpath, api, animeko, jsonApi }

/// Controls which `User-Agent` header a source sends. [auto] uses the rule's
/// own `userAgent` when present and falls back to [XPathRuleEngine.defaultUserAgent]
/// (Desktop Chrome). Users can override a single site without altering its ID.
enum SourceUserAgentMode { auto, desktop, mobile }

SourceUserAgentMode _parseUserAgentMode(Object? raw) => switch (raw) {
  'desktop' => SourceUserAgentMode.desktop,
  'mobile' => SourceUserAgentMode.mobile,
  _ => SourceUserAgentMode.auto,
};

/// A reviewed, data-only rule. The local slot survives an in-place update.
/// The playback identity is more specific and changes with the configuration.
class SourceEntry {
  SourceEntry._({
    required this.slot,
    required this.id,
    String? revision,
    required this.name,
    required this.version,
    required this.base,
    required this.domains,
    required this.data,
    required this.format,
    required this.directory,
    required this.enabled,
    this.userAgentMode = SourceUserAgentMode.auto,
  }) : revision = revision ?? id;

  final String slot;
  final String id;

  /// Canonical digest for comparing imports, even when an old match uses a
  /// pre-normalization ID for the same rule.
  final String revision;
  final String name;
  final String version;
  final Uri base;
  final Set<String> domains;
  final JsonMap data;
  final SourceFormat format;
  final Uri? directory;
  final bool enabled;
  final SourceUserAgentMode userAgentMode;
  String get agent => switch (userAgentMode) {
    SourceUserAgentMode.desktop => XPathRuleEngine.desktopUserAgent,
    SourceUserAgentMode.mobile => XPathRuleEngine.mobileUserAgent,
    SourceUserAgentMode.auto =>
      field(data['userAgent']).isEmpty
          ? XPathRuleEngine.defaultUserAgent
          : field(data['userAgent']),
  };
  String get referer => field(data['referer']);
  bool get apiSearch => data['searchMode'] == 'api';
  bool get apiChapters => data['chapterMode'] == 'api';
  bool get isWebPage => data['useWebview'] != false;

  /// Explicit upstream tier (`0..6`) declared by the rule, if any.
  int? get upstreamTier => _parseTier(data['tier']);

  /// Explicit per-channel tiers (`0..6`) declared by the rule (e.g. Animeko
  /// `arguments.channelTiers`), where `5` and `6` denote demoted channels.
  Map<String, int> get channelTiers {
    final raw = data['channelTiers'];
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.value is int) e.key.toString(): e.value as int,
    };
  }

  /// Unified reference tier (`0..6`) aligning Animeko and Kazumi catalogs.
  int? get recommendedTier => recommendedSourceTier(
    ruleId: field(data['id']),
    name: name,
    host: base.host,
    upstreamTier: upstreamTier,
  );

  /// Effective ranking tier (`0..6`) used for sorting and badges.
  int get effectiveTier =>
      recommendedTier ?? upstreamTier ?? defaultFallbackTier;

  /// Resolves a channel's explicit tier (`0..6`) from [channelTiers], if set.
  int? channelTierFor(String channelName) {
    final tiers = channelTiers;
    if (tiers.isEmpty) return null;
    final clean = cleanSourceLabel(channelName);
    if (clean.isEmpty) return null;
    final exact = tiers[clean];
    if (exact != null) return exact;
    final lower = clean.toLowerCase();
    for (final e in tiers.entries) {
      if (e.key.toLowerCase() == lower) return e.value;
    }
    return null;
  }

  SourceEntry withEnabled(bool next) => _copy(id, next, userAgentMode);

  SourceEntry withUserAgentMode(SourceUserAgentMode next) =>
      _copy(id, enabled, next);

  SourceEntry _copy(String id, bool enabled, [SourceUserAgentMode? uaMode]) =>
      SourceEntry._(
        slot: slot,
        id: id,
        revision: revision,
        name: name,
        version: version,
        base: base,
        domains: domains,
        data: data,
        format: format,
        directory: directory,
        enabled: enabled,
        userAgentMode: uaMode ?? userAgentMode,
      );

  JsonMap toStorage() => {
    if (id != revision) 'legacyId': id,
    'rule': switch (format) {
      SourceFormat.animeko => {
        'factoryId': 'web-selector',
        'id': data['id'],
        'version': version,
        'arguments': {
          'name': name,
          if (upstreamTier != null) 'tier': upstreamTier,
          if (channelTiers.isNotEmpty) 'channelTiers': channelTiers,
          'searchConfig': {
            'searchUrl': data['searchURL'],
            'rawBaseUrl': base.toString(),
            'requestInterval': data['interval'],
            'userAgent': data['userAgent'],
            'subjectFormatId': data['subjectFormatId'],
            'channelFormatId': data['channelFormatId'],
            'matchVideo': {
              'addHeadersToVideo': {'referer': referer},
            },
            field(data['subjectKey']): {
              'linkTemplate': data['linkTemplate'],
              for (final k in ['selectNames', 'selectLinks', 'selectLists'])
                if (data.containsKey(k)) k: data[k],
            },
            field(data['channelKey']): {
              for (final k in data.keys)
                if (k.startsWith('selectEpisode') || k == 'selectChannelNames')
                  k: data[k],
            },
          },
        },
      },
      SourceFormat.jsonApi => data['rawRule'] as JsonMap,
      _ => data,
    },
    if (directory != null) 'directory': directory.toString(),
    'enabled': enabled,
    if (userAgentMode != SourceUserAgentMode.auto)
      'userAgentMode': userAgentMode.name,
  };

  factory SourceEntry.parse(
    JsonMap input, {
    Uri? directory,
    bool enabled = false,
  }) {
    if (jsonEncode(input).length > 32768) throw badRule;
    final factoryId = input['factoryId'];
    final isJsonApi = factoryId == 'json-api';
    final isAnimeko = factoryId != null && !isJsonApi;
    final data = isJsonApi
        ? _jsonApi(input)
        : isAnimeko
        ? _selector(input)
        : _kazumi(input);
    final version = field(data['version'], '1');
    final name = cleanSourceLabel(field(data['name']));
    if (name.isEmpty ||
        name.length > 70 ||
        version.length > 32 ||
        cleanSourceLabel(version) != version) {
      throw badRule;
    }
    final base = publicSourceUri(field(data['baseURL']));
    _publicFields(base.queryParameters);
    final domains = <String>{base.host};
    for (final candidate in [
      data['searchURL'],
      data['referer'],
      data['origin'],
      if (isJsonApi) ...[
        asMap(asMap(data['search'])['request'])['url'],
        asMap(data['search'])['subjectUrlTemplate'],
        asMap(asMap(data['subject'])['request'])['url'],
        asMap(asMap(data['subject'])['episodes'])['episodeUrlTemplate'],
        asMap(asMap(data['play'])['request'])['url'],
        asMap(data['play'])['referer'],
      ],
      for (final key in ['searchApiConfig', 'chapterApiConfig']) ...[
        asMap(asMap(data[key])['request'])['url'],
        asMap(data[key])['sourceTemplate'],
        asMap(asMap(data[key])['episodePage'])['url'],
      ],
    ]) {
      final pattern = field(candidate);
      if (pattern.isEmpty) continue;
      // A variable is a path segment or query value, never an authority.
      final normalized = isJsonApi
          ? pattern.replaceAll(_braceVariable, 'a')
          : pattern.replaceAll(_variable, 'a');
      final otherNormalized = isJsonApi
          ? pattern.replaceAll(_braceVariable, 'b')
          : pattern.replaceAll(_variable, 'b');
      final test = publicSourceUri(normalized, base: base);
      final other = publicSourceUri(otherNormalized, base: base);
      if (test.host != other.host) throw badRule;
      _publicFields(test.queryParameters);
      domains.add(test.host);
    }
    final agent = field(data['userAgent']);
    if (!validSourceHeader(agent)) throw badRule;
    if (field(data['referer']).isNotEmpty) {
      _headerUrl(field(data['referer']));
    }
    final origin = directory?.toString() ?? base.host;
    final slot = sourceDigest([
      origin == kazumiCdnDirectory || origin == kazumiFastlyDirectory
          ? kazumiDirectory
          : origin,
      field(data['id'], name).toLowerCase(),
    ]);
    return SourceEntry._(
      slot: slot,
      id: sourceDigest([slot, data]),
      name: name,
      version: version,
      base: base,
      domains: Set.unmodifiable(domains),
      data: _freeze(data) as JsonMap,
      format: isJsonApi
          ? SourceFormat.jsonApi
          : isAnimeko
          ? SourceFormat.animeko
          : data['searchMode'] == 'api' || data['chapterMode'] == 'api'
          ? SourceFormat.api
          : SourceFormat.xpath,
      directory: directory,
      enabled: enabled,
    );
  }

  factory SourceEntry.restore(JsonMap json, {Set<String> boundIds = const {}}) {
    final location = json['directory'];
    final rule = asMap(json['rule']);
    final uaMode = _parseUserAgentMode(json['userAgentMode']);
    final entry = SourceEntry.parse(
      rule,
      directory: location == null ? null : publicSourceUri(field(location)),
      enabled: json['enabled'] == true,
    ).withUserAgentMode(uaMode);
    // Older imports used the API Referer for the ID until the first reload.
    // Accept that ID only if re-computing it from this exact rule agrees.
    final saved = json['legacyId'];
    if (entry.format != SourceFormat.jsonApi ||
        entry.referer.isNotEmpty ||
        saved == null && (boundIds.isEmpty || boundIds.contains(entry.id))) {
      return entry;
    }
    final config = asMap(asMap(rule['arguments'])['searchConfig']);
    final header = _parseHeaderLines(config['headers'])['referer'];
    if (header == null) return entry;
    final oldId = sourceDigest([
      entry.slot,
      {...entry.data, 'referer': header},
    ]);
    final retain = saved == null ? boundIds.contains(oldId) : saved == oldId;
    return retain ? entry._copy(oldId, entry.enabled, uaMode) : entry;
  }
}

Object? _freeze(Object? value) {
  if (value is JsonMap) {
    return Map<String, dynamic>.unmodifiable({
      for (final e in value.entries) e.key: _freeze(e.value),
    });
  }
  if (value is List) return List.unmodifiable(value.map(_freeze));
  return value;
}

final _variable = RegExp(r'@([A-Za-z][A-Za-z0-9_]*)');
final _braceVariable = RegExp(r'\{([A-Za-z][A-Za-z0-9_]*)\}');

// A subscription describes a public search endpoint. Authentication data
// must not be saved to preferences or replayed when another user opens it.
final _credential = RegExp(
  r'^(?:authorization|cookie|password|passwd|api[-_]?key|x-api-key|secret|(?:access[-_]?|refresh[-_]?)?token|session(?:id)?)$',
  caseSensitive: false,
);
void _publicFields(Object? value, [int depth = 0]) {
  if (depth > 16) throw badRule;
  if (value is JsonMap) {
    for (final entry in value.entries) {
      if (_credential.hasMatch(entry.key)) throw unsupportedRule;
      _publicFields(entry.value, depth + 1);
    }
  } else if (value is List) {
    for (final item in value) {
      _publicFields(item, depth + 1);
    }
  }
}

void _headerUrl(String value) {
  // A URL fragment is never part of an HTTP request target. Keeping it in
  // an explicit Origin or Referer header can send private client-side data.
  if (value.contains('#')) throw unsupportedRule;
  _publicFields(publicSourceUri(value).queryParameters);
}

JsonMap _kazumi(JsonMap raw) {
  final api = int.tryParse(field(raw['api'], '5')) ?? 0;
  if (api < 1 ||
      api > 10 ||
      raw['deprecated'] == true ||
      field(raw['type'], 'anime') != 'anime') {
    throw unsupportedRule;
  }
  final anti = asMap(raw['antiCrawlerConfig']);
  final search = field(raw['searchMode'], 'xpath');
  final chapters = field(raw['chapterMode'], 'xpath');
  if (!{'xpath', 'api'}.contains(search) ||
      !{'xpath', 'api'}.contains(chapters)) {
    throw unsupportedRule;
  }
  final data = <String, dynamic>{
    'name': field(raw['name']),
    'version': field(raw['version'], '1'),
    'api': api,
    'baseURL': field(raw['baseURL']),
    'usePost': raw['usePost'] == true,
    'useWebview': raw['useWebview'] != false,
    'useNativePlayer': raw['useNativePlayer'] != false,
    'userAgent': field(raw['userAgent']),
    'referer': field(raw['referer']),
    'searchMode': search,
    'chapterMode': chapters,
  };
  if (anti['enabled'] == true) {
    // Only read the challenge signal. Never import form actions, scripts,
    // challenge answers, arbitrary expressions or session cookies.
    final mode = anti['captchaDetectType'];
    final value = field(anti['captchaDetectValue']);
    if (value.isEmpty ||
        value.length > 256 ||
        !(mode == 2 || mode == 1 && TinyXPath.supports(value))) {
      throw const SourceFailure(SourceIssue.verification);
    }
    data['antiCrawlerConfig'] = <String, dynamic>{
      'enabled': true,
      'captchaDetectType': mode,
      'captchaDetectValue': value,
    };
  }
  if (search == 'api') {
    final config = _api(asMap(raw['searchApiConfig']), search: true);
    if (!jsonEncode(config['request']).contains('@keyword')) throw badRule;
    data['searchApiConfig'] = config;
  } else {
    final url = field(raw['searchURL']);
    if (!url.contains('@keyword')) throw badRule;
    data['searchURL'] = url;
    for (final key in ['searchList', 'searchName', 'searchResult']) {
      data[key] = _xpath(raw[key]);
    }
  }
  if (chapters == 'api') {
    final config = _api(asMap(raw['chapterApiConfig']), search: false);
    if (!jsonEncode(config['request']).contains('@source')) throw badRule;
    data['chapterApiConfig'] = config;
  } else {
    for (final key in ['chapterRoads', 'chapterResult']) {
      data[key] = _xpath(raw[key]);
    }
  }
  return data;
}

String _xpath(Object? raw) {
  final value = field(raw);
  if (value.length > 600) throw badRule;
  // Complex XPath engines are not bundled. A union is usable when it
  // contains an independent supported branch (e.g. a plain "//li/a").
  final branches = value
      .split('|')
      .map((e) => e.trim())
      .where(TinyXPath.supports)
      .toList();
  if (branches.isEmpty || branches.length > 4) throw unsupportedRule;
  return branches.join(' | ');
}

JsonMap _api(JsonMap raw, {required bool search}) {
  final request = asMap(raw['request']);
  final method = field(request['method'], 'GET').toUpperCase();
  final bodyType = field(request['bodyType'], 'none');
  final url = field(request['url']);
  if (!['GET', 'POST'].contains(method) ||
      !['none', 'json', 'form'].contains(bodyType) ||
      !url.startsWith('https://')) {
    throw badRule;
  }
  final headers = <String, String>{};
  for (final entry in asMap(request['headers']).entries) {
    final name = entry.key.toLowerCase();
    final value = field(entry.value);
    if (!validSourceHeader(value) || _variable.hasMatch(value)) throw badRule;
    if (!sourceHeaderNames.contains(name)) {
      throw unsupportedRule;
    }
    if (name == 'referer' || name == 'origin') {
      _headerUrl(value);
    }
    if (name != 'content-type') headers[name] = value;
  }
  _publicFields(request['query']);
  _publicFields(request['body']);
  if (bodyType != 'none' && request['body'] is! JsonMap) throw unsupportedRule;
  final data = <String, dynamic>{
    'request': <String, dynamic>{
      'url': url,
      'method': method,
      'headers': headers,
      'query': asMap(request['query']),
      if (method == 'POST') ...{
        'bodyType': bodyType,
        if (bodyType != 'none') 'body': request['body'],
      },
    },
  };
  void path(String key, [String fallback = '']) {
    final value = field(raw[key], fallback);
    if (value.isNotEmpty) validatePath(value);
    data[key] = value;
  }

  if (search) {
    path('listPath', r'$.data[*]');
    path('namePath', r'$.name');
    path('sourcePath', r'$.url');
    final template = field(raw['sourceTemplate']);
    if (template.isNotEmpty && !template.contains('@source')) throw badRule;
    data['sourceTemplate'] = template;
    return data;
  }
  final format = field(raw['format'], 'nested');
  data['format'] = format;
  if (format == 'delimited') {
    path('roadNamesPath');
    path('roadEpisodesPath');
    if (field(data['roadEpisodesPath']).isEmpty) throw badRule;
    for (final entry in const {
      'roadSeparator': r'$$$',
      'episodeSeparator': '#',
      'fieldSeparator': r'$',
    }.entries) {
      final separator = field(raw[entry.key], entry.value);
      if (separator.isEmpty || separator.length > 20) throw badRule;
      data[entry.key] = separator;
    }
  } else if (format == 'nested') {
    path('roadsPath', r'$.data.roads[*]');
    path('roadNamePath', r'$.name');
    path('episodesPath', r'$.episodes[*]');
    path('episodeNamePath', r'$.name');
    path('episodeUrlPath', r'$.url');
  } else {
    throw unsupportedRule;
  }
  final variables = asMap(raw['variables']);
  for (final entry in variables.entries) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,31}$').hasMatch(entry.key) ||
        entry.key == 'source') {
      throw badRule;
    }
    validatePath(field(entry.value));
  }
  data['variables'] = variables;
  final page = asMap(raw['episodePage']);
  if (page.isNotEmpty) {
    final url = field(page['url']);
    if (url.isEmpty) throw badRule;
    _publicFields(page['query']);
    data['episodePage'] = <String, dynamic>{
      'url': url,
      'query': asMap(page['query']),
    };
  }
  return data;
}

final _step = RegExp(
  r'''\.([\w$-]+)|\[(\*|\d{1,7})\]|\[['"]([^'"\[\]]{1,64})['"]\]''',
);

void validatePath(String path) {
  if (!path.startsWith(r'$') || path.length > 256) throw unsupportedRule;
  int i = 1;
  while (i < path.length) {
    final match = _step.matchAsPrefix(path, i);
    if (match == null) throw unsupportedRule;
    i = match.end;
  }
}

List<Object?> valuesAt(Object? raw, Object? expression) {
  final path = field(expression);
  if (path.isEmpty) return const [];
  var selected = <Object?>[raw];
  for (final part in _step.allMatches(path, 1)) {
    final next = <Object?>[];
    final key = part[1] ?? part[3];
    for (final parent in selected) {
      if (key != null && parent is JsonMap) {
        if (parent.containsKey(key)) next.add(parent[key]);
      } else if (parent is List && part[2] == '*') {
        next.addAll(parent);
      } else if (parent is List && part[2] != null) {
        final index = int.parse(part[2]!);
        if (index < parent.length) next.add(parent[index]);
      }
      if (next.length > 5000) throw badRule;
    }
    selected = next;
  }
  return selected;
}

// A malformed response row must not discard the other search results,
// episodes or media candidates. Rule inputs themselves stay strict.
String valueAt(Object? raw, Object? expression) {
  final value = valuesAt(raw, expression).firstOrNull;
  return value is String || value is num && value.isFinite ? field(value) : '';
}

// Animeko's JSON search defaults use two literal alternatives per row.
// Keep this separate from Kazumi paths. Never run a filter or expression.
final _columnPair = RegExp(
  r'''^\[\s*(['"])([\w$-]{1,64})\1\s*,\s*(['"])([\w$-]{1,64})\3\s*\]$''',
);

({String rows, List<String> keys}) selectorColumn(String path) {
  final split = path.lastIndexOf('[*]') + 3;
  if (path.length > 256 || split < 3 || split == path.length) {
    throw unsupportedRule;
  }
  final rows = path.substring(0, split);
  validatePath(rows);
  final column = path.substring(split);
  final pair = _columnPair.firstMatch(column);
  if (pair != null) {
    return (rows: rows, keys: [r'$.' + pair[2]!, r'$.' + pair[4]!]);
  }
  final key = r'$' + column;
  validatePath(key);
  return (rows: rows, keys: [key]);
}

/// Only the declarative CSS and JSONPath subset of Animeko's web-selector is
/// supported. Never evaluate a regex, custom code or cookies from a feed.
JsonMap _selector(JsonMap raw) {
  if (raw['factoryId'] != 'web-selector' ||
      (int.tryParse(field(raw['version'], '1')) ?? 99) > 2) {
    throw unsupportedRule;
  }
  final args = asMap(raw['arguments']);
  final config = asMap(args['searchConfig']);
  final search = field(config['searchUrl']).replaceAll('{keyword}', '@keyword');
  if (!search.contains('@keyword')) throw badRule;
  final base = field(config['rawBaseUrl']);
  final subject = field(config['subjectFormatId'], 'a');
  final channel = field(config['channelFormatId'], 'no-channel');
  if (!['indexed', 'a', 'json-path-indexed'].contains(subject) ||
      !['no-channel', 'index-grouped'].contains(channel)) {
    throw unsupportedRule;
  }
  final subjectKey = switch (subject) {
    'a' => 'selectorSubjectFormatA',
    'json-path-indexed' => 'selectorSubjectFormatJsonPathIndexed',
    _ => 'selectorSubjectFormatIndexed',
  };
  final channelKey = channel == 'no-channel'
      ? 'selectorChannelFormatNoChannel'
      : 'selectorChannelFormatFlattened';
  final title = asMap(config[subjectKey]);
  final episodes = asMap(config[channelKey]);
  final mediaHeaders = asMap(asMap(config['matchVideo'])['addHeadersToVideo']);
  final defaults = <String, String>{
    if (subject == 'a')
      'selectLists': 'div.video-info-header > a'
    else if (subject == 'indexed') ...{
      'selectNames': '.search-box .thumb-content > .thumb-txt',
      'selectLinks': '.search-box .thumb-menu > a',
    },
    if (channel == 'no-channel') ...{
      'selectEpisodes':
          '#glist-1 > div.module-blocklist.scroll-box.scroll-box-y > div > a',
      'selectEpisodeLinks': '',
    } else ...{
      'selectChannelNames': '.anthology-tab > .swiper-wrapper a',
      'selectEpisodeLists': '.anthology-list-box',
      'selectEpisodesFromList': 'a',
      'selectEpisodeLinksFromList': '',
    },
  };
  final selectors = <String, String>{};
  if (subject == 'json-path-indexed') {
    // Select one collection first, then read both columns from each row.
    // An absent field must never shift all subsequent names by one record.
    String? rows;
    for (final item in const {
      'selectNames': r"$[*]['title','name']",
      'selectLinks': r"$[*]['url', 'link']",
    }.entries) {
      final path = field(title[item.key], item.value);
      final column = selectorColumn(path);
      rows ??= column.rows;
      if (rows != column.rows) throw unsupportedRule;
      selectors[item.key] = path;
    }
  }
  for (final e in defaults.entries) {
    final text = field(title[e.key] ?? episodes[e.key], e.value);
    if (text.length > 200 ||
        text
            .replaceAll(RegExp(r':nth-child\(\d{1,3}\)'), '')
            .contains(RegExp(r'[(){};]')) ||
        text.split(RegExp(r'[\s>]+')).length > 24) {
      throw unsupportedRule;
    }
    selectors[e.key] = text;
  }
  final template = field(title['linkTemplate']);
  if (template.isNotEmpty && !template.contains('{value}')) throw badRule;
  final interval = int.tryParse(field(config['requestInterval'], '3000'));
  if (interval == null || interval > 600000 || interval < 0) throw badRule;
  final tier = _parseTier(args['tier']);
  final channelTiers = _parseChannelTiers(args['channelTiers']);
  final result = <String, dynamic>{
    'factoryId': 'web-selector',
    'id': field(raw['id'], field(args['name'])),
    'name': field(args['name']),
    'version': field(raw['version'], '1'),
    'baseURL': base.isEmpty ? publicSourceUri(search).origin : base,
    'searchURL': search,
    'userAgent': field(config['userAgent'], field(mediaHeaders['userAgent'])),
    'referer': field(mediaHeaders['referer']),
    'linkTemplate': template,
    'interval': interval,
    'subjectFormatId': subject,
    'channelFormatId': channel,
    'subjectKey': subjectKey,
    'channelKey': channelKey,
    'tier': ?tier,
    if (channelTiers.isNotEmpty) 'channelTiers': channelTiers,
    ...selectors,
  };
  return result;
}

Map<String, String> _parseHeaderLines(Object? raw) {
  final text = field(raw);
  if (text.isEmpty) return const {};
  final out = <String, String>{};
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final colon = trimmed.indexOf(':');
    if (colon <= 0) throw badRule;
    final name = trimmed.substring(0, colon).trim().toLowerCase();
    final value = trimmed.substring(colon + 1).trim();
    if (!validSourceHeader(value)) throw badRule;
    if (name == 'cookie') throw unsupportedRule;
    if (name == 'authorization') {
      final bearer = RegExp(
        r'^bearer\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(value);
      if (bearer != null && isPublicPublishableKey(bearer[1]!.trim())) {
        continue;
      }
      throw unsupportedRule;
    }
    if (name == 'apikey') {
      if (!isPublicPublishableKey(value)) throw unsupportedRule;
      out['apikey'] = value;
      continue;
    }
    if (!sourceHeaderNames.contains(name)) throw unsupportedRule;
    if (name == 'referer' || name == 'origin') {
      _headerUrl(value);
    }
    if (name != 'content-type') out[name] = value;
  }
  return out;
}

String _encodeHeaderLines(Map<String, String> headers) =>
    headers.entries.map((e) => '${e.key}: ${e.value}').join('\n');

bool isJsonEpisodeId(String value) =>
    value != '.' &&
    value != '..' &&
    RegExp(r'^[a-zA-Z0-9_.-]{1,120}$').hasMatch(value);

final _jsonPart = RegExp(r'"(?:[^"\\]|\\.)*"|\{([A-Za-z][A-Za-z0-9_]*)\}');
final _jsonNumber = RegExp(r'^(?:0|[1-9][0-9]{0,17})$');

/// Substitute the original tokens only. A title can contain literal braces,
/// quotes, or another token's spelling without changing the rest of the body.
String fillJsonApiBody(String template, Map<String, String> values) {
  String value(Match token) => values[token[1]] ?? (throw badRule);
  final body = template.replaceAllMapped(_jsonPart, (part) {
    if (part[1] != null) {
      final raw = value(part);
      return _jsonNumber.hasMatch(raw) ? raw : jsonEncode(raw);
    }
    final literal = part[0]!;
    if (!literal.contains('{')) return literal;
    final text = jsonDecode(literal) as String;
    return jsonEncode(text.replaceAllMapped(_braceVariable, value));
  });
  if (body.length > 32768) throw badRule;
  _publicFields(jsonDecode(body));
  return body;
}

JsonMap _jsonApiRequest(
  JsonMap request, {
  required Map<String, String> baseHeaders,
  required String variable,
}) {
  final url = field(request['url']);
  final method = field(request['method'], 'GET').toUpperCase();
  if (!url.startsWith('https://') || !['GET', 'POST'].contains(method)) {
    throw badRule;
  }
  final headers = {...baseHeaders, ..._parseHeaderLines(request['headers'])};
  final body = field(request['body']);
  if (body.length > 32768 ||
      !url.split('#').first.contains(variable) &&
          !(method == 'POST' && body.contains(variable))) {
    throw badRule;
  }
  if (body.isNotEmpty) {
    // Validate body template is JSON once placeholders are substituted.
    final probe = body.replaceAll(_braceVariable, '1');
    final decoded = jsonDecode(probe);
    _publicFields(decoded);
  }
  return <String, dynamic>{
    'url': url,
    'method': method,
    'headers': headers,
    'body': body,
  };
}

/// Supports Animeko's declarative `json-api` sources without cookies, private
/// authorization tokens, or executable scripts. Only Supabase public
/// publishable client keys (`sb_publishable_...`) are allowed as `apikey`.
JsonMap _jsonApi(JsonMap raw) {
  if (raw['factoryId'] != 'json-api' ||
      (int.tryParse(field(raw['version'], '1')) ?? 99) > 2) {
    throw unsupportedRule;
  }
  final args = asMap(raw['arguments']);
  final config = asMap(args['searchConfig']);
  final search = asMap(config['search']);
  final subject = asMap(config['subject']);
  final play = asMap(config['play']);
  if (search.isEmpty || subject.isEmpty || play.isEmpty) {
    throw badRule;
  }
  final baseHeaders = _parseHeaderLines(config['headers']);
  final searchRequest = _jsonApiRequest(
    asMap(search['request']),
    baseHeaders: baseHeaders,
    variable: '{keyword}',
  );
  final subjectRequest = _jsonApiRequest(
    asMap(subject['request']),
    baseHeaders: baseHeaders,
    variable: '{id}',
  );
  final playRequest = _jsonApiRequest(
    asMap(play['request']),
    baseHeaders: baseHeaders,
    variable: '{id}',
  );
  String reqPath(JsonMap map, String key, [String fallback = '']) {
    final value = field(map[key], fallback);
    if (value.isNotEmpty) validatePath(value);
    return value;
  }

  final channelFormat = field(subject['channelFormatId'], 'grouped');
  if (channelFormat != 'grouped') throw unsupportedRule;
  final grouped = asMap(subject['channelFormatGrouped']);
  final episodes = asMap(subject['episodes']);
  final typeMapping = <String, String>{};
  for (final pair in field(episodes['typeMapping']).split(RegExp(r'\r?\n'))) {
    final eq = pair.indexOf('=');
    if (eq <= 0) continue;
    typeMapping[pair.substring(0, eq).trim().toLowerCase()] = pair
        .substring(eq + 1)
        .trim();
  }

  final baseUrl = field(config['baseUrl']).isEmpty
      ? publicSourceUri(
          field(searchRequest['url']).replaceAll(_braceVariable, 'a'),
        ).origin
      : field(config['baseUrl']);
  final interval = int.tryParse(field(config['requestInterval'], '1000'));
  if (interval == null || interval > 600000 || interval < 0) throw badRule;
  final pageSize = (int.tryParse(field(search['pageSize'], '20')) ?? 20).clamp(
    1,
    50,
  );
  final sanitizedHeaders = _encodeHeaderLines(baseHeaders);
  final searchOut = <String, dynamic>{
    'request': searchRequest,
    'pageSize': pageSize,
    'selectItems': reqPath(search, 'selectItems', r'$[*]'),
    'selectName': reqPath(search, 'selectName', r'$.title'),
    'selectId': reqPath(search, 'selectId', r'$.id'),
    'subjectUrlTemplate': field(search['subjectUrlTemplate']),
  };
  final subjectOut = <String, dynamic>{
    'request': subjectRequest,
    'channelFormatId': channelFormat,
    'channelFormatGrouped': <String, dynamic>{
      'selectChannels': reqPath(grouped, 'selectChannels', r'$.sources[*]'),
      'selectChannelName': reqPath(grouped, 'selectChannelName', r'$.name'),
    },
    'episodes': <String, dynamic>{
      'selectEpisodes': reqPath(episodes, 'selectEpisodes', r'$.episodes[*]'),
      'selectName': reqPath(episodes, 'selectName', r'$.title'),
      'selectId': reqPath(episodes, 'selectId', r'$.id'),
      'selectSort': reqPath(episodes, 'selectSort'),
      'selectType': reqPath(episodes, 'selectType'),
      'typeMapping': typeMapping,
      'episodeUrlTemplate': field(episodes['episodeUrlTemplate']),
    },
  };
  final playOut = <String, dynamic>{
    'request': playRequest,
    'selectCandidates': reqPath(play, 'selectCandidates', r'$.candidates[*]'),
    'selectCandidateChannel': reqPath(play, 'selectCandidateChannel'),
    'selectVideoUrl': reqPath(play, 'selectVideoUrl', r'$.url'),
    'fallbackToFirstCandidate':
        play['fallbackToFirstCandidate'] == null ||
        play['fallbackToFirstCandidate'] == true,
    'referer': field(play['referer']),
  };
  // Persist only effective request headers. A section containing only
  // stripped headers must keep the same source identity after restart.
  JsonMap storedRequest(JsonMap request, JsonMap section) {
    final headers = _parseHeaderLines(asMap(section['request'])['headers']);
    return {
      'url': request['url'],
      'method': request['method'],
      'body': request['body'],
      if (headers.isNotEmpty) 'headers': _encodeHeaderLines(headers),
    };
  }

  final tier = _parseTier(args['tier']);
  final channelTiers = _parseChannelTiers(args['channelTiers']);

  // Deterministic sanitized rule payload for storage round-tripping.
  final sanitizedRaw = <String, dynamic>{
    'factoryId': 'json-api',
    'id': field(raw['id'], field(args['name'])),
    'version': field(raw['version'], '1'),
    'arguments': <String, dynamic>{
      'name': field(args['name']),
      'tier': ?tier,
      if (channelTiers.isNotEmpty) 'channelTiers': channelTiers,
      'searchConfig': <String, dynamic>{
        'baseUrl': baseUrl,
        if (sanitizedHeaders.isNotEmpty) 'headers': sanitizedHeaders,
        'userAgent': field(config['userAgent']),
        'requestInterval': interval,
        'search': <String, dynamic>{
          ...searchOut,
          'request': storedRequest(searchRequest, search),
        },
        'subject': <String, dynamic>{
          ...subjectOut,
          'episodes': <String, dynamic>{
            ...asMap(subjectOut['episodes']),
            'typeMapping': field(episodes['typeMapping']),
          },
          'request': storedRequest(subjectRequest, subject),
        },
        'play': <String, dynamic>{
          ...playOut,
          'request': storedRequest(playRequest, play),
        },
      },
    },
  };
  return <String, dynamic>{
    'factoryId': 'json-api',
    'id': field(raw['id'], field(args['name'])),
    'name': field(args['name']),
    'version': field(raw['version'], '1'),
    'baseURL': baseUrl,
    'searchMode': 'api',
    'chapterMode': 'api',
    'useWebview': false,
    'useNativePlayer': true,
    'userAgent': field(config['userAgent']),
    'origin': baseHeaders['origin'] ?? '',
    'referer': playOut['referer'],
    'interval': interval,
    'tier': ?tier,
    if (channelTiers.isNotEmpty) 'channelTiers': channelTiers,
    'search': searchOut,
    'subject': subjectOut,
    'play': playOut,
    'rawRule': sanitizedRaw,
  };
}
