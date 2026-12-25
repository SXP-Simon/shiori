import 'dart:convert';

/// Declarative rule schema compatible with Predidit/KazumiRules.
class KazumiRule {
  const KazumiRule({
    required this.api,
    required this.type,
    required this.name,
    required this.version,
    this.muliSources = true,
    this.useWebview = true,
    this.useNativePlayer = true,
    this.adBlocker = true,
    this.userAgent = '',
    required this.baseURL,
    required this.searchURL,
    required this.searchList,
    required this.searchName,
    required this.searchResult,
    this.searchCover = '',
    required this.chapterRoads,
    required this.chapterResult,
    this.builtIn = false,
  });

  final String api;
  final String type;
  final String name;
  final String version;
  final bool muliSources;
  final bool useWebview;
  final bool useNativePlayer;
  final bool adBlocker;
  final String userAgent;
  final String baseURL;
  final String searchURL;
  final String searchList;
  final String searchName;
  final String searchResult;
  final String searchCover;
  final String chapterRoads;
  final String chapterResult;
  final bool builtIn;

  Map<String, dynamic> toJson() => {
        'api': api,
        'type': type,
        'name': name,
        'version': version,
        'muliSources': muliSources,
        'useWebview': useWebview,
        'useNativePlayer': useNativePlayer,
        'adBlocker': adBlocker,
        'userAgent': userAgent,
        'baseURL': baseURL,
        'searchURL': searchURL,
        'searchList': searchList,
        'searchName': searchName,
        'searchResult': searchResult,
        if (searchCover.isNotEmpty) 'searchCover': searchCover,
        'chapterRoads': chapterRoads,
        'chapterResult': chapterResult,
      };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory KazumiRule.fromJson(Map<String, dynamic> json,
      {bool builtIn = false}) {
    return KazumiRule(
      api: (json['api'] ?? '5').toString(),
      type: (json['type'] ?? 'anime').toString(),
      name: (json['name'] ?? 'Unnamed').toString(),
      version: (json['version'] ?? '1.0').toString(),
      muliSources: json['muliSources'] != false,
      useWebview: json['useWebview'] != false,
      useNativePlayer: json['useNativePlayer'] != false,
      adBlocker: json['adBlocker'] != false,
      userAgent: (json['userAgent'] ?? '').toString(),
      baseURL: (json['baseURL'] ?? '').toString(),
      searchURL: (json['searchURL'] ?? '').toString(),
      searchList: (json['searchList'] ?? '').toString(),
      searchName: (json['searchName'] ?? '').toString(),
      searchResult: (json['searchResult'] ?? '').toString(),
      searchCover: (json['searchCover'] ?? '').toString(),
      chapterRoads: (json['chapterRoads'] ?? '').toString(),
      chapterResult: (json['chapterResult'] ?? '').toString(),
      builtIn: builtIn,
    );
  }
}

class RuleSearchResult {
  const RuleSearchResult({
    required this.title,
    required this.url,
    this.coverUrl = '',
  });

  final String title;
  final String url;
  final String coverUrl;
}

class RuleChapterItem {
  const RuleChapterItem({
    required this.name,
    required this.url,
  });

  final String name;
  final String url;
}
