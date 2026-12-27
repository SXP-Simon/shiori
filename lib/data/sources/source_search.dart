import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shiori/core/xpath/tiny_xpath.dart';

import 'source_http.dart';
import 'source_matching.dart';
import 'source_models.dart';
import 'source_spec.dart';

export 'source_matching.dart' show matchSourceTitle;

const _unsafe = SourceFailure(SourceIssue.blocked);
const freshLink = 'shiori:fresh-link';

bool isMediaUri(Uri uri) => RegExp(
  r'\.(?:mp4|webm|m3u8|mkv|mov|m4v|ts|mpd)$',
  caseSensitive: false,
).hasMatch(uri.path);

final _legacyPage = RegExp(
  r'^http://([a-z0-9.-]+)/[a-z0-9_-]+(?:/[a-z0-9_-]+)*'
  r'(?:\.(?:html?|php|aspx?))?/?(?:\?[a-z0-9_=&-]+)?$',
  caseSensitive: false,
);

/// Some HTTPS pages still emit absolute HTTP links to their own detail and
/// episode pages. Upgrade only plain same-host HTML navigation. Never send an
/// HTTP request, upgrade media, change a configured endpoint or follow a
/// downgrade redirect. Check the raw authority before URI normalization.
Uri _linkUri(SourceEntry entry, String url, {required bool html}) {
  final match = html && entry.isWebPage && url.length <= 4096
      ? _legacyPage.firstMatch(url)
      : null;
  if (match != null && match[1]!.toLowerCase() == entry.base.host) {
    final secure = publicSourceUri('https${url.substring(4)}');
    if (secure.origin == entry.base.origin && !isMediaUri(secure)) {
      return secure;
    }
    throw _unsafe;
  }
  return publicSourceUri(url, base: entry.base);
}

Uri _site(SourceEntry entry, String url, {bool html = false}) {
  final uri = _linkUri(entry, url, html: html);
  if (!entry.domains.contains(uri.host)) throw _unsafe;
  return uri;
}

String _fill(String template, JsonMap values, {bool encode = false}) =>
    template.replaceAllMapped(RegExp(r'@(\w+)'), (match) {
      final key = match[1]!;
      if (!values.containsKey(key)) throw badRule;
      final value = field(values[key]);
      if (value == '..' || value == '.') throw badRule;
      return encode ? Uri.encodeComponent(value) : value;
    });

Object? _fillBody(Object? input, JsonMap values) {
  if (input is String) return _fill(input, values);
  if (input is List) return input.map((e) => _fillBody(e, values)).toList();
  if (input is JsonMap) {
    return input.map((key, value) => MapEntry(key, _fillBody(value, values)));
  }
  return input;
}

Uri _apiUrl(SourceEntry entry, JsonMap template, JsonMap values) {
  final uri = _site(entry, _fill(field(template['url']), values, encode: true));
  final query = asMap(template['query']);
  if (query.isEmpty) return uri;
  return uri.replace(
    queryParameters: {
      ...uri.queryParameters,
      for (final e in query.entries) e.key: _fill(field(e.value), values),
    },
  );
}

Map<String, String> _headers(SourceEntry entry) => {
  'user-agent': entry.agent,
  if (entry.referer.isNotEmpty) 'referer': entry.referer,
};

SourceRequest _apiRequest(SourceEntry entry, String key, JsonMap vars) {
  final template = asMap(asMap(entry.data[key])['request']);
  final url = _apiUrl(entry, template, vars);
  final headers = {
    ..._headers(entry),
    for (final e in asMap(template['headers']).entries) e.key: field(e.value),
  };
  String? post;
  if (template['method'] == 'POST') {
    final payload = _fillBody(template['body'], vars);
    if (template['bodyType'] == 'json') {
      headers['content-type'] = 'application/json';
      post = jsonEncode(payload);
    } else {
      headers['content-type'] = 'application/x-www-form-urlencoded';
      post = Uri(
        queryParameters: asMap(payload).map((k, v) => MapEntry(k, field(v))),
      ).query;
    }
    if (post.length > 32768) throw badRule;
  }
  return SourceRequest(url, headers: headers, postData: post);
}

String _fillBraces(
  String template,
  Map<String, String> values, {
  bool encode = false,
}) =>
    template.replaceAllMapped(RegExp(r'\{([A-Za-z][A-Za-z0-9_]*)\}'), (match) {
      final key = match[1]!;
      if (!values.containsKey(key)) throw badRule;
      final value = values[key]!;
      if (value == '..' || value == '.') throw badRule;
      return encode ? Uri.encodeComponent(value) : value;
    });

String _fillJsonTemplate(String template, Map<String, String> values) {
  var result = template;
  for (final entry in values.entries) {
    final token = '{${entry.key}}';
    final quoted = '"$token"';
    if (result.contains(quoted)) {
      result = result.replaceAll(quoted, jsonEncode(entry.value));
    } else if (result.contains(token)) {
      final isNumber = RegExp(r'^\d{1,18}$').hasMatch(entry.value);
      result = result.replaceAll(
        token,
        isNumber ? entry.value : jsonEncode(entry.value),
      );
    }
  }
  if (RegExp(r'\{[A-Za-z][A-Za-z0-9_]*\}').hasMatch(result)) throw badRule;
  return result;
}

/// Builds a public HTTPS request for an Animeko `json-api` section
/// (`search`, `subject`, or `play`) without exposing credentials.
SourceRequest jsonApiRequest(
  SourceEntry entry,
  String section,
  Map<String, String> vars,
) {
  final template = asMap(asMap(entry.data[section])['request']);
  final uri = _site(
    entry,
    _fillBraces(field(template['url']), vars, encode: true),
  );
  final headers = {
    ..._headers(entry),
    for (final e in asMap(template['headers']).entries) e.key: field(e.value),
  };
  String? post;
  if (template['method'] == 'POST') {
    final rawBody = field(template['body']);
    if (rawBody.isNotEmpty) {
      headers['content-type'] = 'application/json';
      post = _fillJsonTemplate(rawBody, vars);
      if (post.length > 32768) throw badRule;
    }
  }
  return SourceRequest(uri, headers: headers, postData: post);
}

SourceRequest _query(SourceEntry entry, String keyword) {
  if (entry.format == SourceFormat.jsonApi) {
    final search = asMap(entry.data['search']);
    return jsonApiRequest(entry, 'search', {
      'keyword': keyword,
      'page': '1',
      'pageSize': '${search['pageSize'] ?? 20}',
    });
  }
  final vars = <String, dynamic>{'keyword': keyword};
  if (entry.apiSearch) return _apiRequest(entry, 'searchApiConfig', vars);
  final url = _site(
    entry,
    _fill(field(entry.data['searchURL']), vars, encode: true),
  );
  final headers = _headers(entry);
  if (entry.data['subjectFormatId'] == 'json-path-indexed') {
    headers['accept'] = 'application/json, text/html;q=0.9';
  }
  if (entry.data['usePost'] != true) {
    return SourceRequest(url, headers: headers);
  }
  headers['content-type'] = 'application/x-www-form-urlencoded';
  return SourceRequest(
    Uri.parse(url.toString().split('?').first),
    headers: headers,
    postData: url.query,
  );
}

Document _document(String raw) {
  if (raw.length > PublicSourceReader.maxBytes ||
      '<'.allMatches(raw).take(40001).length > 40000) {
    throw badRule;
  }
  final doc = html.parse(raw);
  // Imported selectors are data, not code. Bound both page complexity and
  // nesting before calling selectors which traverse a tree recursively.
  final pending = <(Node, int)>[(doc, 0)];
  int visited = 0;
  while (pending.isNotEmpty) {
    final (node, depth) = pending.removeLast();
    if (depth > 90 || ++visited > 60000) throw badRule;
    for (final child in node.nodes) {
      pending.add((child, depth + 1));
    }
  }
  return doc;
}

Iterable<Element> _xpath(Node root, String expression) sync* {
  final seen = <Element>{};
  for (final branch in expression.split(' | ')) {
    for (final element in TinyXPath.queryElements(root, branch)) {
      if (seen.add(element)) yield element;
    }
  }
}

String _attr(Element node, String key) => node.attributes[key]?.trim() ?? '';

String _text(Element node) => node.text.replaceAll(RegExp(r'\s+'), ' ').trim();

String _label(Element node, String expr) {
  for (final branch in expr.split(' | ')) {
    final text = TinyXPath.queryText(node, branch);
    if (text?.isNotEmpty == true) {
      return text!.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    final title = TinyXPath.queryAttr(node, branch, 'title');
    if (title?.isNotEmpty == true) return title!;
  }
  return '';
}

String _link(Element node, String expr) {
  for (final branch in expr.split(' | ')) {
    final url = TinyXPath.queryAttr(node, branch, 'href');
    if (url?.isNotEmpty == true) return url!;
  }
  return '';
}

typedef _SearchInput = (SourceEntry, String, bool);

List<SourceHit> _hits(_SearchInput input) {
  final (entry, raw, sameOrigin) = input;
  final data = entry.data;
  final challenge = asMap(data['antiCrawlerConfig']);
  if (challenge['enabled'] == true) {
    final value = field(challenge['captchaDetectValue']);
    final detected = challenge['captchaDetectType'] == 2
        ? raw.contains(value)
        : TinyXPath.queryElements(_document(raw), value).isNotEmpty;
    if (detected) throw const SourceFailure(SourceIssue.verification);
  }
  final hits = <String, SourceHit>{};

  void add(String label, String href, {bool html = false}) {
    final title = cleanSourceLabel(label);
    if (hits.length >= 80 ||
        title.isEmpty ||
        href.isEmpty ||
        href.startsWith('#')) {
      return;
    }
    String ref;
    if (entry.apiChapters && !href.contains('/') && !href.contains(':')) {
      if (!RegExp(r'^[a-zA-Z0-9_.-]{1,220}$').hasMatch(href)) return;
      ref = href;
    } else {
      try {
        ref = _site(entry, href, html: html && sameOrigin).toString();
      } on SourceFailure {
        return;
      }
    }
    hits[ref] = SourceHit(sourceId: entry.id, title: title, reference: ref);
  }

  if (entry.format == SourceFormat.jsonApi) {
    final search = asMap(data['search']);
    final list = valuesAt(jsonDecode(raw), search['selectItems']);
    for (final node in list.take(100)) {
      final name = valueAt(node, search['selectName']);
      final id = valueAt(node, search['selectId']);
      if (id.isEmpty) continue;
      add(name, id);
    }
  } else if (entry.apiSearch) {
    final config = asMap(data['searchApiConfig']);
    final list = valuesAt(jsonDecode(raw), config['listPath']);
    final template = field(config['sourceTemplate']);
    for (final node in list.take(100)) {
      final name = valueAt(node, config['namePath']);
      final source = valueAt(node, config['sourcePath']);
      if (source.isEmpty) continue;
      add(
        name,
        template.isEmpty
            ? source
            : _fill(template, {'source': source}, encode: true),
      );
    }
  } else if (entry.format == SourceFormat.animeko &&
      data['subjectFormatId'] == 'json-path-indexed') {
    final names = selectorColumn(field(data['selectNames']));
    final links = selectorColumn(field(data['selectLinks']));
    final rows = valuesAt(jsonDecode(raw), names.rows);
    final template = field(data['linkTemplate']);
    String firstValue(Object? row, List<String> keys) {
      for (final key in keys) {
        final result = valueAt(row, key);
        if (result.isNotEmpty) return result;
      }
      return '';
    }

    for (final row in rows.take(100)) {
      final label = firstValue(row, names.keys);
      final href = firstValue(row, links.keys);
      if (href.isEmpty || href == '.' || href == '..') continue;
      add(
        label,
        template.isEmpty
            ? href
            : template.replaceAll('{value}', Uri.encodeComponent(href)),
      );
    }
  } else if (entry.format == SourceFormat.animeko) {
    final doc = _document(raw);
    final paired = data['subjectFormatId'] == 'indexed';
    // Bookmark controls on some sites are also anchors, without an href.
    final links = doc
        .querySelectorAll(field(data[paired ? 'selectLinks' : 'selectLists']))
        .where((e) => _attr(e, 'href').isNotEmpty)
        .toList();
    final labels = paired
        ? doc.querySelectorAll(field(data['selectNames']))
        : links;
    // If lengths differ there is no safe indexed pairing.
    if (labels.length != links.length) throw badRule;
    final template = field(data['linkTemplate']);
    for (int i = 0; i < links.length && i < 100; i++) {
      final href = _attr(links[i], 'href');
      if (href.isEmpty) continue;
      final title = _attr(labels[i], 'title');
      add(
        title.isNotEmpty && !paired ? title : _text(labels[i]),
        template.isEmpty ? href : template.replaceAll('{value}', href),
        html: template.isEmpty,
      );
    }
  } else {
    final doc = _document(raw);
    for (final item in _xpath(doc, field(data['searchList'])).take(100)) {
      add(
        _label(item, field(data['searchName'])),
        _link(item, field(data['searchResult'])),
        html: true,
      );
    }
  }
  return hits.values.toList(growable: false);
}

Future<List<SourceHit>> searchSource(
  SourceReader reader,
  SourceEntry entry,
  String keyword,
  CancelToken token,
) async {
  final query = cleanSourceLabel(keyword);
  if (query.isEmpty) throw badRule;
  final doc = await reader.read(_query(entry, query), token);
  if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  final input = (entry, doc.text, doc.uri.origin == entry.base.origin);
  return doc.text.length > 8000 ? compute(_hits, input) : _hits(input);
}

class _Group {
  _Group(this.label, {this.key = '', this.localHtml = false});
  final String label;
  final String key;
  final bool localHtml;
  final _ambiguous = <int>{};
  final urls = <int, String>{};

  void add(SourceEntry entry, String name, String href, {int? explicitNumber}) {
    final number = explicitNumber ?? sourceEpisodeNumber(name);
    if (number == null ||
        _ambiguous.contains(number) ||
        href.isEmpty ||
        href.startsWith('#')) {
      return;
    }
    try {
      final uri = _linkUri(entry, href, html: localHtml);
      if (!isMediaUri(uri) &&
          entry.isWebPage &&
          !entry.domains.contains(uri.host)) {
        return;
      }
      final value = uri.toString();
      if (urls.containsKey(number) && urls[number] != value) {
        // Do not pick arbitrarily between e.g. two cuts with the same label.
        urls.remove(number);
        _ambiguous.add(number);
        return;
      }
      urls[number] = value;
    } on SourceFailure {
      // One untrusted link cannot invalidate other episodes.
    }
  }
}

List<_Group> _jsonApiGroups(SourceEntry entry, SourceHit hit, String raw) {
  final doc = jsonDecode(raw);
  final subject = asMap(entry.data['subject']);
  final grouped = asMap(subject['channelFormatGrouped']);
  final epCfg = asMap(subject['episodes']);
  final typeMapping = asMap(epCfg['typeMapping']);
  final selectType = field(epCfg['selectType']);
  final selectSort = field(epCfg['selectSort']);
  final urlTemplate = field(epCfg['episodeUrlTemplate']);
  final groups = <_Group>[];
  for (final channel in valuesAt(doc, grouped['selectChannels']).take(32)) {
    final group = _Group(valueAt(channel, grouped['selectChannelName']));
    groups.add(group);
    for (final ep in valuesAt(channel, epCfg['selectEpisodes']).take(3000)) {
      if (selectType.isNotEmpty) {
        final rawType = valueAt(ep, selectType).toLowerCase();
        final mapped = field(typeMapping[rawType]);
        if (mapped.isNotEmpty && mapped != 'MainStory') continue;
      }
      int? epNum;
      if (selectSort.isNotEmpty) {
        final parsed = double.tryParse(valueAt(ep, selectSort));
        if (parsed != null &&
            parsed == parsed.truncateToDouble() &&
            parsed >= 1 &&
            parsed < 100000) {
          epNum = parsed.toInt();
        } else if (parsed != null) {
          // Skip fractional recaps / .5 specials.
          continue;
        }
      }
      final epName = valueAt(ep, epCfg['selectName']);
      epNum ??= sourceEpisodeNumber(epName);
      final epId = valueAt(ep, epCfg['selectId']);
      if (epNum == null || !RegExp(r'^[a-zA-Z0-9_.-]{1,120}$').hasMatch(epId)) {
        continue;
      }
      final href = urlTemplate.isNotEmpty
          ? _fillBraces(urlTemplate, {
              'subjectId': hit.reference,
              'id': epId,
            }, encode: true)
          : 'https://${entry.base.host}/__shiori_ep__/$epId';
      group.add(entry, epName, href, explicitNumber: epNum);
    }
  }
  return groups;
}

List<_Group> _apiGroups(SourceEntry entry, SourceHit hit, String raw) {
  final doc = jsonDecode(raw);
  final config = asMap(entry.data['chapterApiConfig']);
  final page = asMap(config['episodePage']);
  final vars = <String, dynamic>{
    'source': hit.reference,
    for (final v in asMap(config['variables']).entries)
      v.key: valueAt(doc, v.value),
  };
  final groups = <_Group>[];
  void add(_Group group, int index, String label, String raw) {
    try {
      // Preserve direct HTTPS media URLs (e.g. .m3u8 / .mp4) returned by
      // Kazumi API rules instead of wrapping them in an HTML player page.
      String? directMedia;
      final candidate = raw.trim().replaceAll(' ', '%20');
      if (candidate.startsWith('https://')) {
        try {
          final uri = publicSourceUri(candidate);
          if (isMediaUri(uri) && !uri.path.toLowerCase().endsWith('.mpd')) {
            directMedia = uri.toString();
          }
        } on SourceFailure {
          // Fall back to episodePage template below.
        }
      }
      final href =
          directMedia ??
          (page.isEmpty
              ? raw
              : _apiUrl(entry, page, {
                  ...vars,
                  'episodeUrl': raw,
                  'roadIndex': groups.length - 1,
                  'roadNumber': groups.length,
                  'episodeIndex': index,
                  'episodeNumber': index + 1,
                }).toString());
      group.add(entry, label, href);
    } on SourceFailure {
      // Skip individual malformed items without losing the entire playlist.
    }
  }

  if (config['format'] == 'delimited') {
    final separator = field(config['roadSeparator']);
    final names = valueAt(doc, config['roadNamesPath']).split(separator);
    final lines = valueAt(doc, config['roadEpisodesPath']).split(separator);
    final fieldSeparator = field(config['fieldSeparator']);
    for (final (i, line) in lines.take(32).indexed) {
      final group = _Group(i < names.length ? names[i] : '');
      groups.add(group);
      final episodes = line.split(field(config['episodeSeparator']));
      for (final (j, item) in episodes.take(3000).indexed) {
        final split = item.indexOf(fieldSeparator);
        if (split < 1) continue;
        add(
          group,
          j,
          item.substring(0, split).trim(),
          item.substring(split + fieldSeparator.length).trim(),
        );
      }
    }
  } else {
    final grouped = field(config['roadsPath']).isNotEmpty;
    final lines = grouped ? valuesAt(doc, config['roadsPath']) : [doc];
    for (final line in lines.take(32)) {
      final group = _Group(
        grouped ? valueAt(line, config['roadNamePath']) : '',
      );
      groups.add(group);
      final episodes = valuesAt(line, config['episodesPath']);
      for (final (j, item) in episodes.take(3000).indexed) {
        add(
          group,
          j,
          valueAt(item, config['episodeNamePath']),
          valueAt(item, config['episodeUrlPath']),
        );
      }
    }
  }
  return groups;
}

List<_Group> _cssGroups(SourceEntry entry, Document doc, bool sameOrigin) {
  final data = entry.data;
  final grouped = data['channelFormatId'] == 'index-grouped';
  final groups = <_Group>[];
  final labels = grouped
      ? doc.querySelectorAll(field(data['selectChannelNames']))
      : const <Element>[];
  final lists = grouped
      ? doc.querySelectorAll(field(data['selectEpisodeLists']))
      : [doc.body!];
  for (final (i, list) in lists.take(32).indexed) {
    String name = '';
    if (labels.length == lists.length) {
      final label = labels[i].clone(true);
      for (final badge in label.querySelectorAll('.badge')) {
        badge.remove();
      }
      name = _text(label);
    }
    final group = _Group(name, localHtml: sameOrigin);
    final episodes = list.querySelectorAll(
      field(data[grouped ? 'selectEpisodesFromList' : 'selectEpisodes']),
    );
    final selector = field(
      data[grouped ? 'selectEpisodeLinksFromList' : 'selectEpisodeLinks'],
    );
    final links = selector.isEmpty ? episodes : list.querySelectorAll(selector);
    if (episodes.length != links.length) continue;
    for (final (j, node) in episodes.take(3000).indexed) {
      group.add(entry, _episodeLabel(node), _attr(links[j], 'href'));
    }
    groups.add(group);
  }
  return groups;
}

String _episodeLabel(Element element) {
  final text = _text(element);
  if (text.isNotEmpty) return text;
  for (final key in ['title', 'data-name', 'data-ep']) {
    final label = _attr(element, key);
    if (label.isNotEmpty) return label;
  }
  return '';
}

List<_Group> _xpathGroups(SourceEntry entry, Document doc, bool sameOrigin) {
  final data = entry.data;
  final groups = <_Group>[];
  for (final root in _xpath(doc, field(data['chapterRoads'])).take(32)) {
    final name =
        [
          'data-name',
          'data-source',
          'aria-label',
          'title',
        ].map((k) => _attr(root, k)).where((e) => e.isNotEmpty).firstOrNull ??
        '';
    final key =
        [
          'data-line',
          'data-player',
          'data-id',
          'id',
        ].map((k) => _attr(root, k)).where((e) => e.isNotEmpty).firstOrNull ??
        '';
    final group = _Group(name, key: key, localHtml: sameOrigin);
    final expression = field(data['chapterResult']);
    for (final child in _xpath(root, expression).take(3000)) {
      group.add(entry, _episodeLabel(child), _attr(child, 'href'));
    }
    groups.add(group);
  }
  return groups;
}

typedef _ChapterInput = (SourceEntry, SourceHit, int, String, bool, bool);

List<SourceRoad> _roads(_ChapterInput input) {
  final (entry, hit, priority, raw, refresh, sameOrigin) = input;
  final groups = entry.format == SourceFormat.jsonApi
      ? _jsonApiGroups(entry, hit, raw)
      : entry.apiChapters
      ? _apiGroups(entry, hit, raw)
      : entry.format == SourceFormat.animeko
      ? _cssGroups(entry, _document(raw), sameOrigin)
      : _xpathGroups(entry, _document(raw), sameOrigin);
  final keys = groups
      .map(
        (group) => cleanSourceLabel(
          group.key.isNotEmpty ? group.key : group.label,
        ).toLowerCase(),
      )
      .toList();
  final result = <SourceRoad>[];
  final seen = <String>{};
  for (final (i, group) in groups.indexed) {
    if (group.urls.isEmpty ||
        !seen.add(
          sourceDigest([
            if (entry.format == SourceFormat.jsonApi) group.label,
            group.urls.values.toList(),
          ]),
        )) {
      continue;
    }
    final key = keys[i];
    final stable =
        groups.length == 1 ||
        (key.isNotEmpty && keys.where((e) => e == key).length == 1);
    final name = cleanSourceLabel(group.label);
    final episodes = <int, String>{};
    for (final e in group.urls.entries) {
      final uri = Uri.parse(e.value);
      // The player may reuse the search across episodes, but a temporary
      // media address must never become a persisted or cross-episode URL.
      final dynamic =
          !entry.isWebPage ||
          isMediaUri(uri) ||
          uri.queryParameters.entries.any(
            (e) =>
                e.value.toLowerCase().startsWith('https://') ||
                RegExp(
                  r'^(?:sig|sign|signature|token|expires|auth_key|access_token|x-amz-signature)$',
                  caseSensitive: false,
                ).hasMatch(e.key),
          );
      episodes[e.key] = !refresh && dynamic ? freshLink : e.value;
    }
    result.add(
      SourceRoad(
        id: sourceDigest([hit.identity, key, if (!stable) i]),
        sourceId: entry.id,
        sourceName: entry.name,
        title: hit.title,
        detailUrl: hit.reference,
        name: name.isEmpty ? '#${i + 1}' : name,
        episodes: Map.unmodifiable(episodes),
        priority: priority,
        rememberable: stable,
      ),
    );
  }
  return result;
}

Future<List<SourceRoad>> readSourceRoads(
  SourceReader reader,
  SourceEntry entry,
  SourceHit hit,
  int priority,
  CancelToken token, {
  bool refresh = false,
}) async {
  if (hit.sourceId != entry.id || token.isCancelled) {
    throw const SourceFailure(SourceIssue.cancelled);
  }
  final request = entry.format == SourceFormat.jsonApi
      ? jsonApiRequest(entry, 'subject', {'id': hit.reference})
      : entry.apiChapters
      ? _apiRequest(entry, 'chapterApiConfig', {'source': hit.reference})
      : SourceRequest(_site(entry, hit.reference), headers: _headers(entry));
  final doc = await reader.read(request, token);
  if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  final input = (
    entry,
    hit,
    priority,
    doc.text,
    refresh,
    doc.uri.origin == entry.base.origin,
  );
  return doc.text.length > 8000 ? compute(_roads, input) : _roads(input);
}
