import 'package:html/dom.dart';

/// Pure Dart 3 XPath subset evaluator operating on `package:html` DOM nodes.
///
/// Supports:
/// - Descendant (`//`), direct child (`/`), and relative (`.//`, `./`) axes
/// - Tag names and wildcard (`*`)
/// - Predicates:
///   - `[@attr='val']`, `[@attr="val"]`
///   - `[@attr]`
///   - `[contains(@attr,'val')]`, `[contains(@attr,"val")]`
///   - `[starts-with(@attr,'val')]`
///   - 1-based positional index `[1]`, `[2]`, etc.
/// - Optional trailing `/text()` or `/@attr` steps
class TinyXPath {
  const TinyXPath._();

  /// Subscriptions must not silently widen a query by dropping unsupported
  /// predicates. Existing, manually edited rules retain their legacy behavior.
  static bool supports(String xpath) {
    final value = xpath.trim();
    if (value.isEmpty || value.length > 600 || value.endsWith('/')) {
      return false;
    }
    try {
      final parsed = _parseXPath(value, strict: true);
      return value == '.' ||
          RegExp(r'^\./(?:text\(\)|@[\w:-]+)$').hasMatch(value) ||
          parsed.steps.isNotEmpty &&
              parsed.steps.length <= 20 &&
              parsed.steps
                      .where((step) => step.axis == _Axis.descendant)
                      .length <=
                  4;
    } on FormatException {
      return false;
    }
  }

  /// Queries all matching [Element]s under [root] for the given [xpath].
  static List<Element> queryElements(Node root, String xpath) {
    final trimmed = xpath.trim();
    if (trimmed.isEmpty) return const [];

    final parsed = _parseXPath(trimmed);
    if (parsed.steps.isEmpty) {
      return root is Element ? [root] : const [];
    }

    List<Node> current = [root];
    for (final step in parsed.steps) {
      final next = <Element>[];
      final seen = <Element>{};

      for (final node in current) {
        final matched = _evaluateStep(node, step);
        for (final el in matched) {
          if (seen.add(el)) {
            next.add(el);
          }
        }
      }

      if (next.isEmpty) return const [];
      current = next;
    }

    return current.whereType<Element>().toList(growable: false);
  }

  /// Queries the trimmed text content of the first matching node for [xpath].
  static String? queryText(Node root, String xpath) {
    final trimmed = xpath.trim();
    if (trimmed.isEmpty) return null;

    final parsed = _parseXPath(trimmed);
    if (parsed.trailingAttr != null) {
      return queryAttr(root, trimmed, parsed.trailingAttr!);
    }

    final elements = queryElements(root, trimmed);
    if (elements.isEmpty) return null;
    final text = elements.first.text.trim();
    return text.isEmpty ? null : text;
  }

  /// Queries attribute [attr] of the first matching element for [xpath].
  static String? queryAttr(Node root, String xpath, String attr) {
    final trimmed = xpath.trim();
    if (trimmed.isEmpty) return null;

    final parsed = _parseXPath(trimmed);
    final effectiveAttr = parsed.trailingAttr ?? attr;
    final elements = queryElements(root, trimmed);
    if (elements.isEmpty) return null;
    final value = elements.first.attributes[effectiveAttr]?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  static List<Element> _evaluateStep(Node context, _XPathStep step) {
    if (step.isSelf) {
      return context is Element ? [context] : const [];
    }

    if (step.axis == _Axis.child) {
      final children = _directChildElements(
        context,
      ).where((e) => _matchesTag(e, step.tag)).toList(growable: false);
      return _applyPredicates(children, step.predicates);
    }

    // Descendant axis (`//`):
    // In XPath, `//tag[pred]` evaluates positional predicates relative to
    // siblings under each parent (`descendant-or-self::node()/child::tag[pred]`).
    final hasPositional = step.predicates.any((p) => p is _PositionPredicate);
    if (!hasPositional) {
      final descendants = <Element>[];
      _collectDescendants(context, step.tag, descendants);
      return _applyPredicates(descendants, step.predicates);
    }

    final result = <Element>[];
    final parents = <Node>[context];
    _collectAllDescendantElements(context, parents);

    for (final parent in parents) {
      final children = _directChildElements(
        parent,
      ).where((e) => _matchesTag(e, step.tag)).toList(growable: false);
      if (children.isEmpty) continue;
      result.addAll(_applyPredicates(children, step.predicates));
    }
    return result;
  }

  static List<Element> _directChildElements(Node node) {
    if (node is Element) return node.children;
    if (node is Document) return node.children;
    if (node is DocumentFragment) return node.children;
    return node.nodes.whereType<Element>().toList(growable: false);
  }

  static void _collectDescendants(Node root, String tag, List<Element> out) {
    for (final child in _directChildElements(root)) {
      if (_matchesTag(child, tag)) {
        out.add(child);
      }
      _collectDescendants(child, tag, out);
    }
  }

  static void _collectAllDescendantElements(Node root, List<Node> out) {
    for (final child in _directChildElements(root)) {
      out.add(child);
      _collectAllDescendantElements(child, out);
    }
  }

  static bool _matchesTag(Element el, String tag) {
    if (tag == '*') return true;
    return el.localName?.toLowerCase() == tag.toLowerCase();
  }

  static List<Element> _applyPredicates(
    List<Element> candidates,
    List<_Predicate> predicates,
  ) {
    var list = candidates;
    for (final pred in predicates) {
      if (list.isEmpty) return const [];
      if (pred is _PositionPredicate) {
        final idx = pred.index - 1;
        if (idx >= 0 && idx < list.length) {
          list = [list[idx]];
        } else {
          return const [];
        }
      } else {
        list = list.where(pred.matches).toList(growable: false);
      }
    }
    return list;
  }

  static _ParsedXPath _parseXPath(String input, {bool strict = false}) {
    var expr = input.trim();
    String? trailingAttr;

    // Strip optional trailing /text()
    if (expr.endsWith('/text()')) {
      expr = expr.substring(0, expr.length - '/text()'.length);
    }

    // Strip optional trailing /@attr
    final attrMatch = RegExp(r'/@([A-Za-z0-9_:\-]+)$').firstMatch(expr);
    if (attrMatch != null) {
      trailingAttr = attrMatch.group(1);
      expr = expr.substring(0, attrMatch.start);
    }

    if (expr == '.' || expr.isEmpty) {
      return _ParsedXPath(steps: const [], trailingAttr: trailingAttr);
    }

    final steps = <_XPathStep>[];
    var i = 0;
    final len = expr.length;

    // Handle leading '.' for relative expressions like `.//h3/a` or `./div`
    if (expr.startsWith('.//')) {
      i = 1; // keep leading '//'
    } else if (expr.startsWith('./')) {
      i = 1; // keep leading '/'
    }

    while (i < len) {
      _Axis axis = _Axis.child;
      if (expr.startsWith('//', i)) {
        axis = _Axis.descendant;
        i += 2;
      } else if (expr[i] == '/') {
        axis = _Axis.child;
        i += 1;
      }

      if (i >= len) break;

      // Read tag name (until '[' or '/')
      final tagStart = i;
      while (i < len && expr[i] != '[' && expr[i] != '/') {
        i++;
      }
      final tag = expr.substring(tagStart, i).trim();
      if (strict &&
          !RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9_-]*|\.|\*)$').hasMatch(tag)) {
        throw const FormatException('Unsupported XPath step');
      }

      // Read zero or more predicates `[...]`
      final predicates = <_Predicate>[];
      while (i < len && expr[i] == '[') {
        final predStart = i + 1;
        var depth = 1;
        String? quote;
        i++;
        while (i < len && depth > 0) {
          final ch = expr[i];
          if (quote != null) {
            if (ch == quote) quote = null;
          } else {
            if (ch == "'" || ch == '"') {
              quote = ch;
            } else if (ch == '[') {
              depth++;
            } else if (ch == ']') {
              depth--;
            }
          }
          i++;
        }
        if (depth != 0 && strict) {
          throw const FormatException('Unclosed XPath predicate');
        }
        final predRaw = expr
            .substring(predStart, depth == 0 ? i - 1 : i)
            .trim();
        final parsedPred = _parsePredicate(predRaw);
        if (strict && (parsedPred == null || predicates.length >= 4)) {
          throw const FormatException('Unsupported XPath predicate');
        }
        if (parsedPred != null) {
          predicates.add(parsedPred);
        }
      }

      if (tag.isEmpty) continue;
      if (tag == '.') {
        steps.add(
          const _XPathStep(
            axis: _Axis.child,
            tag: '.',
            predicates: [],
            isSelf: true,
          ),
        );
      } else {
        steps.add(_XPathStep(axis: axis, tag: tag, predicates: predicates));
      }
    }

    return _ParsedXPath(steps: steps, trailingAttr: trailingAttr);
  }

  static _Predicate? _parsePredicate(String raw) {
    if (raw.isEmpty) return null;

    // 1-based positional index: [1], [2], ...
    final index = int.tryParse(raw);
    if (index != null) {
      return _PositionPredicate(index);
    }

    // contains(@attr, 'val') or starts-with(@attr, "val")
    final containsMatch = RegExp(
      r'''^(?:contains|starts-with)\(\s*@([A-Za-z0-9_:\-]+)\s*,\s*(['"])(.*?)\2\s*\)$''',
    ).firstMatch(raw);
    if (containsMatch != null) {
      return _AttrContainsPredicate(
        containsMatch.group(1)!,
        containsMatch.group(3)!,
        prefix: raw.startsWith('starts-with'),
      );
    }

    // @attr='val' or @attr="val"
    final eqMatch = RegExp(
      r'''^@([A-Za-z0-9_:\-]+)\s*=\s*(['"])(.*?)\2$''',
    ).firstMatch(raw);
    if (eqMatch != null) {
      return _AttrEqualsPredicate(eqMatch.group(1)!, eqMatch.group(3)!);
    }

    // @attr (attribute existence)
    final existsMatch = RegExp(r'^@([A-Za-z0-9_:\-]+)$').firstMatch(raw);
    if (existsMatch != null) {
      return _AttrExistsPredicate(existsMatch.group(1)!);
    }

    return null;
  }
}

enum _Axis { child, descendant }

class _ParsedXPath {
  const _ParsedXPath({required this.steps, this.trailingAttr});

  final List<_XPathStep> steps;
  final String? trailingAttr;
}

class _XPathStep {
  const _XPathStep({
    required this.axis,
    required this.tag,
    required this.predicates,
    this.isSelf = false,
  });

  final _Axis axis;
  final String tag;
  final List<_Predicate> predicates;
  final bool isSelf;
}

abstract class _Predicate {
  const _Predicate();
  bool matches(Element element);
}

class _PositionPredicate extends _Predicate {
  const _PositionPredicate(this.index);
  final int index;

  @override
  bool matches(Element element) => true;
}

class _AttrExistsPredicate extends _Predicate {
  const _AttrExistsPredicate(this.attr);
  final String attr;

  @override
  bool matches(Element element) => element.attributes.containsKey(attr);
}

class _AttrEqualsPredicate extends _Predicate {
  const _AttrEqualsPredicate(this.attr, this.value);
  final String attr;
  final String value;

  @override
  bool matches(Element element) => element.attributes[attr] == value;
}

class _AttrContainsPredicate extends _Predicate {
  const _AttrContainsPredicate(
    this.attr,
    this.substring, {
    required this.prefix,
  });
  final String attr;
  final String substring;
  final bool prefix;

  @override
  bool matches(Element element) {
    final actual = element.attributes[attr];
    if (actual == null) return false;
    return prefix ? actual.startsWith(substring) : actual.contains(substring);
  }
}
