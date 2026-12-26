import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/theater_screen.dart';

void main() {
  test('per-anime preferred sources persist independently', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = AppController();
    await controller.bootstrap(fetchRemote: false);

    expect(controller.preferredSourceFor('anime-a'), isNull);
    expect(controller.preferredSourceFor('anime-b'), isNull);

    await controller.setPreferredSource('anime-a', 'web');
    await controller.setPreferredSource('anime-b', 'native_15');

    expect(controller.preferredSourceFor('anime-a'), 'web');
    expect(controller.preferredSourceFor('anime-b'), 'native_15');

    // Reload from SharedPreferences to verify persistence
    final reloaded = AppController();
    await reloaded.bootstrap(fetchRemote: false);
    expect(reloaded.preferredSourceFor('anime-a'), 'web');
    expect(reloaded.preferredSourceFor('anime-b'), 'native_15');
    expect(reloaded.preferredSourceFor('anime-c'), isNull);
  });

  test(
    'orderSourceOptionsByPreference promotes preferred route and keeps fallback order',
    () {
      const routes = <String>[
        'native_3',
        'native_15',
        'native_16',
        'web',
        'ion',
        'torch',
      ];

      expect(orderSourceOptionsByPreference(routes, null, (s) => s), routes);
      expect(
        orderSourceOptionsByPreference(routes, 'web', (s) => s),
        const <String>[
          'web',
          'native_3',
          'native_15',
          'native_16',
          'ion',
          'torch',
        ],
      );
      expect(
        orderSourceOptionsByPreference(routes, 'native_15', (s) => s),
        const <String>[
          'native_15',
          'native_3',
          'native_16',
          'web',
          'ion',
          'torch',
        ],
      );
      expect(
        orderSourceOptionsByPreference(routes, 'unknown', (s) => s),
        routes,
      );
    },
  );
}
