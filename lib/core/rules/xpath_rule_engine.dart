import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/xpath/tiny_xpath.dart';

/// Executes declarative [KazumiRule] JSON definitions using [TinyXPath].
class XPathRuleEngine {
  XPathRuleEngine({Dio? dio}) : _dio = dio ?? _createDefaultDio();

  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  /// Desktop Chrome avoids mobile DOM/CSS selector mismatches on anime sites
  /// whose rules omit an explicit `userAgent` (23/25 Animeko rules).
  static const String defaultUserAgent = desktopUserAgent;

  final Dio _dio;

  static Dio _createDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
  }

  Future<List<RuleSearchResult>> search(KazumiRule rule, String keyword) async {
    final encoded = Uri.encodeQueryComponent(keyword.trim());
    final url = rule.searchURL.replaceAll('@keyword', encoded);
    final html = await _fetchHtml(url, rule.userAgent);
    final doc = html_parser.parse(html);

    final items = TinyXPath.queryElements(doc, rule.searchList);
    final results = <RuleSearchResult>[];

    for (final item in items) {
      final title = _extractText(item, rule.searchName);
      final rawHref = _extractHref(item, rule.searchResult);
      if (title.isEmpty || rawHref.isEmpty) continue;

      final resolvedUrl = _resolveUrl(rule.baseURL, rawHref);
      final rawCover = rule.searchCover.isNotEmpty
          ? _extractCover(item, rule.searchCover)
          : '';
      final resolvedCover = rawCover.isNotEmpty
          ? _resolveUrl(rule.baseURL, rawCover)
          : '';

      results.add(
        RuleSearchResult(
          title: title,
          url: resolvedUrl,
          coverUrl: resolvedCover,
        ),
      );
    }

    return results;
  }

  Future<List<List<RuleChapterItem>>> fetchChapterRoads(
    KazumiRule rule,
    String detailUrl,
  ) async {
    final html = await _fetchHtml(detailUrl, rule.userAgent);
    final doc = html_parser.parse(html);

    final roadElements = TinyXPath.queryElements(doc, rule.chapterRoads);
    final roads = <List<RuleChapterItem>>[];

    for (final roadEl in roadElements) {
      final chapterEls = TinyXPath.queryElements(roadEl, rule.chapterResult);
      final chapters = <RuleChapterItem>[];

      for (final chEl in chapterEls) {
        final rawHref = chEl.attributes['href']?.trim() ?? '';
        if (rawHref.isEmpty) continue;

        final name = chEl.text.trim().isNotEmpty
            ? chEl.text.trim().replaceAll(RegExp(r'\s+'), ' ')
            : (chEl.attributes['title'] ??
                      chEl.attributes['data-name'] ??
                      chEl.attributes['data-ep'] ??
                      '')
                  .trim();

        chapters.add(
          RuleChapterItem(
            name: name.isNotEmpty ? name : 'Episode ${chapters.length + 1}',
            url: _resolveUrl(rule.baseURL, rawHref),
          ),
        );
      }

      if (chapters.isNotEmpty) {
        roads.add(chapters);
      }
    }

    return roads;
  }

  Future<String> _fetchHtml(String url, String ruleUserAgent) async {
    final ua = ruleUserAgent.trim().isNotEmpty
        ? ruleUserAgent.trim()
        : defaultUserAgent;
    final response = await _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': ua,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9',
        },
      ),
    );
    return response.data ?? '';
  }

  static String _extractText(Element item, String xpath) {
    final expr = xpath.trim();
    if (expr.isEmpty || expr == '.') {
      return item.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    }
    final text = TinyXPath.queryText(item, expr);
    return (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _extractHref(Element item, String xpath) {
    final expr = xpath.trim();
    if (expr.isEmpty || expr == '.') {
      return item.attributes['href']?.trim() ?? '';
    }
    return TinyXPath.queryAttr(item, expr, 'href') ?? '';
  }

  static String _extractCover(Element item, String xpath) {
    final matches = TinyXPath.queryElements(item, xpath);
    if (matches.isEmpty) return '';
    final el = matches.first;
    for (final attr in const [
      'src',
      'data-src',
      'data-original',
      'data-lazy-src',
    ]) {
      final val = el.attributes[attr]?.trim();
      if (val != null && val.isNotEmpty && !val.startsWith('data:')) {
        return val;
      }
    }
    return '';
  }

  static String _resolveUrl(String baseUrl, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final base = Uri.tryParse(baseUrl);
    if (base == null) return trimmed;
    return base.resolve(trimmed).toString();
  }
}
