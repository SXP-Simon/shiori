import 'dart:convert';

import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/core/xpath/tiny_xpath.dart';

import 'source_http.dart';
import 'source_models.dart';

typedef JsonMap = Map<String, dynamic>;

const kazumiDirectory =
    'https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json';
const kazumiCdnDirectory =
    'https://cdn.jsdelivr.net/gh/Predidit/KazumiRules@main/index.json';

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

enum SourceFormat { xpath, api, animeko }

/// A reviewed, data-only rule. The local slot survives an in-place update.
/// The playback identity is more specific and changes with the configuration.
class SourceEntry {
  SourceEntry._({
    required this.slot,
    required this.id,
    required this.name,
    required this.version,
    required this.base,
    required this.domains,
    required this.data,
    required this.format,
    required this.directory,
    required this.enabled,
  });

  final String slot;
  final String id;
  final String name;
  final String version;
  final Uri base;
  final Set<String> domains;
  final JsonMap data;
  final SourceFormat format;
  final Uri? directory;
  final bool enabled;
  String get agent => field(data['userAgent']).isEmpty
      ? XPathRuleEngine.defaultUserAgent
      : field(data['userAgent']);
  String get referer => field(data['referer']);
  bool get apiSearch => data['searchMode'] == 'api';
  bool get apiChapters => data['chapterMode'] == 'api';
  bool get isWebPage => data['useWebview'] != false;

  SourceEntry withEnabled(bool next) => SourceEntry._(
    slot: slot,
    id: id,
    name: name,
    version: version,
    base: base,
    domains: domains,
    data: data,
    format: format,
    directory: directory,
    enabled: next,
  );

  JsonMap toStorage() => {
    'rule': format == SourceFormat.animeko
        ? {
            'factoryId': 'web-selector',
            'id': data['id'],
            'version': version,
            'arguments': {
              'name': name,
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
                    if (k.startsWith('selectEpisode') ||
                        k == 'selectChannelNames')
                      k: data[k],
                },
              },
            },
          }
        : data,
    if (directory != null) 'directory': directory.toString(),
    'enabled': enabled,
  };

  factory SourceEntry.parse(
    JsonMap input, {
    Uri? directory,
    bool enabled = false,
  }) {
    if (jsonEncode(input).length > 32768) throw badRule;
    final isAnimeko = input['factoryId'] != null;
    final data = isAnimeko ? _selector(input) : _kazumi(input);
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
      for (final key in ['searchApiConfig', 'chapterApiConfig']) ...[
        asMap(asMap(data[key])['request'])['url'],
        asMap(data[key])['sourceTemplate'],
        asMap(asMap(data[key])['episodePage'])['url'],
      ],
    ]) {
      final pattern = field(candidate);
      if (pattern.isEmpty) continue;
      // A variable is a path segment or query value, never an authority.
      final test = publicSourceUri(
        pattern.replaceAll(_variable, 'a'),
        base: base,
      );
      final other = publicSourceUri(
        pattern.replaceAll(_variable, 'b'),
        base: base,
      );
      if (test.host != other.host) throw badRule;
      _publicFields(test.queryParameters);
      domains.add(test.host);
    }
    final agent = field(data['userAgent']);
    if (!validSourceHeader(agent)) throw badRule;
    if (field(data['referer']).isNotEmpty) {
      publicSourceUri(field(data['referer']));
    }
    final origin = directory?.toString() ?? base.host;
    final slot = sourceDigest([
      origin == kazumiCdnDirectory ? kazumiDirectory : origin,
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
      format: isAnimeko
          ? SourceFormat.animeko
          : data['searchMode'] == 'api' || data['chapterMode'] == 'api'
          ? SourceFormat.api
          : SourceFormat.xpath,
      directory: directory,
      enabled: enabled,
    );
  }

  factory SourceEntry.restore(JsonMap json) {
    final location = json['directory'];
    final rule = asMap(json['rule']);
    return SourceEntry.parse(
      rule,
      directory: location == null ? null : publicSourceUri(field(location)),
      enabled: json['enabled'] == true,
    );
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
      _publicFields(publicSourceUri(value).queryParameters);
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

String valueAt(Object? raw, Object? expression) =>
    field(valuesAt(raw, expression).firstOrNull);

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
    ...selectors,
  };
  return result;
}
