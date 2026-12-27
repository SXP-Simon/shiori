import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';

const testName = '星路 第二季';

Map<String, dynamic> xpathRule({String name = 'A', String version = '1.0'}) => {
  'name': name,
  'api': '5',
  'version': version,
  'baseURL': 'https://${name.toLowerCase()}.example/',
  'searchURL': 'https://${name.toLowerCase()}.example/search?q=@keyword',
  'searchList': "//article[contains(@class,'show')]",
  'searchName': './/a',
  'searchResult': './/a',
  'chapterRoads': "//div[starts-with(@id,'line-')]",
  'chapterResult': '//a',
};

String searchHtml({String title = testName, String id = '10'}) =>
    '<article class="show"><a href="/detail/$id">$title</a></article>';

String roadHtml({String id = 'a', String name = 'North', String? contents}) =>
    '<div id="line-$id" data-name="$name">'
    '${contents ?? '<a href="/ep/1">第01集</a><a href="/ep/3">第3话</a>'}'
    '</div>';

Map<String, dynamic> apiRule({String name = 'R', bool direct = false}) => {
  'api': 10,
  'name': name,
  'baseURL': 'https://shows.example/',
  'version': '1.2',
  'useWebview': !direct,
  'searchMode': 'api',
  'chapterMode': 'api',
  'searchApiConfig': {
    'request': {
      'url': 'https://api.shows.example/titles',
      'method': 'POST',
      'query': {'limit': 30},
      'bodyType': 'json',
      'body': {
        'title': '@keyword',
        'filter': {
          'type': [2],
        },
      },
      'headers': {'Content-Type': 'application/json'},
    },
    'listPath': r'$.items[*]',
    'namePath': r'$.title',
    'sourcePath': r'$.id',
  },
  'chapterApiConfig': {
    'request': {
      'url': 'https://api.shows.example/episodes',
      'query': {'show': '@source'},
    },
    'format': 'nested',
    'roadsPath': '',
    'episodesPath': r'$.episodes[*]',
    'episodeNamePath': r'$.number',
    'episodeUrlPath': r'$.url',
    if (!direct)
      'episodePage': {
        'url': 'https://shows.example/watch/@source',
        'query': {
          'episode': '@episodeUrl',
          'order': '@episodeNumber',
          'season': '@season',
        },
      },
    if (!direct) 'variables': {'season': r'$.seasons[0].name'},
  },
};

Map<String, dynamic> animekoRule() => {
  'id': 'fixture',
  'version': 2,
  'factoryId': 'web-selector',
  'arguments': {
    'name': 'Animeko site',
    'searchConfig': {
      'searchUrl': 'https://shows.example/find/{keyword}',
      'requestInterval': 0,
      'subjectFormatId': 'indexed',
      'selectorSubjectFormatIndexed': {
        'selectNames': 'article h2',
        'selectLinks': 'article a',
        'linkTemplate': '/detail/{value}',
      },
      'channelFormatId': 'index-grouped',
      'selectorChannelFormatFlattened': {
        'selectChannelNames': '#tabs span',
        'selectEpisodeLists': '.episodes',
        'selectEpisodesFromList': 'a',
      },
    },
  },
};

class SourceFixture implements SourceReader {
  SourceFixture([this.reply]);
  FutureOr<Object> Function(SourceRequest, CancelToken)? reply;
  int current = 0;
  int peak = 0;
  final requests = <SourceRequest>[];
  final played = <Uri>[];
  final tokens = <CancelToken>[];
  bool closed = false;

  @override
  Future<SourceDocument> read(SourceRequest request, CancelToken cancel) async {
    if (cancel.isCancelled || closed) {
      throw const SourceFailure(SourceIssue.cancelled);
    }
    requests.add(request);
    tokens.add(cancel);
    current++;
    if (current > peak) peak = current;
    try {
      final raw = reply == null
          ? request.uri.path == '/search'
                ? searchHtml()
                : request.uri.path.startsWith('/detail')
                ? roadHtml()
                : '<video src="https://cdn.example/show.m3u8"></video>'
          : await reply!(request, cancel);
      return raw is SourceDocument
          ? raw
          : SourceDocument(request.uri, raw is String ? raw : jsonEncode(raw));
    } finally {
      current--;
    }
  }

  @override
  Future<void> checkMedia(Uri uri, CancelToken cancel) async {
    played.add(uri);
  }

  @override
  void close() => closed = true;
}

Future<SourceLibrary> installed(
  SourceFixture fixture,
  Object input, {
  Duration budget = const Duration(seconds: 11),
}) async {
  final library = SourceLibrary(reader: fixture, searchBudget: budget);
  await library.restore();
  final preview = await library.preview(jsonEncode(input));
  if (preview.skipped.isNotEmpty) throw StateError('Unexpected rejected rules');
  await library.install(preview.entries);
  return library;
}
