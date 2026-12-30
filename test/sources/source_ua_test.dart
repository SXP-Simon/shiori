import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/data/sources/source_library.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'default User-Agent uses Desktop Chrome and per-source override persists without changing source ID',
    () async {
      expect(
        XPathRuleEngine.defaultUserAgent,
        XPathRuleEngine.desktopUserAgent,
      );
      expect(XPathRuleEngine.defaultUserAgent, isNot(contains('Mobile')));
      expect(XPathRuleEngine.mobileUserAgent, contains('Mobile'));

      final reader = SourceFixture();
      final library = await installed(reader, [
        xpathRule(name: 'NoUA'),
        xpathRule(name: 'CustomUA')..['userAgent'] = 'RuleCustomUA/1.0',
      ]);
      addTearDown(library.dispose);

      final noUa = library.entries.first;
      final customUa = library.entries.last;
      expect(noUa.agent, XPathRuleEngine.desktopUserAgent);
      expect(customUa.agent, 'RuleCustomUA/1.0');

      final originalId = noUa.id;
      await library.setUserAgentMode(noUa.id, SourceUserAgentMode.mobile);
      expect(library.entries.first.id, originalId);
      expect(library.entries.first.userAgentMode, SourceUserAgentMode.mobile);
      expect(library.entries.first.agent, XPathRuleEngine.mobileUserAgent);

      // Search request sends the overridden Mobile UA.
      await library.lookup(noUa.id, testName);
      expect(
        reader.requests.last.headers['user-agent'],
        XPathRuleEngine.mobileUserAgent,
      );

      // Override persists across restore() and survives an in-place rule update.
      final restored = SourceLibrary(reader: SourceFixture());
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.entries.first.id, originalId);
      expect(restored.entries.first.userAgentMode, SourceUserAgentMode.mobile);
      expect(restored.entries.first.agent, XPathRuleEngine.mobileUserAgent);

      final updated = SourceEntry.parse(
        xpathRule(name: 'NoUA', version: '2.0'),
      );
      await restored.install([updated]);
      expect(restored.entries.first.version, '2.0');
      expect(restored.entries.first.userAgentMode, SourceUserAgentMode.mobile);
    },
  );
}
