// Manual, anonymous connectivity report. Availability depends on the network
// running this check. It is deliberately outside the offline test suite.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/services/watch_network.dart';

void main() {
  test(
    'Report public services with no credentials or redirects',
    () async {
      final network = WatchNetwork();
      await HttpOverrides.runWithHttpOverrides(() async {
        for (final site in WatchProbe.values) {
          final result = await site.check(network);
          // Network failures are reported, never silently upgraded to success.
          // ignore: avoid_print
          print(
            '${site.name}  ${result.state.name}  HTTP ${result.status ?? '—'}  ${result.elapsed} ms',
          );
          expect(result.elapsed, greaterThanOrEqualTo(0));
          if (result.state == ProbeState.reachable) expect(result.status, 200);
        }
      }, network);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
