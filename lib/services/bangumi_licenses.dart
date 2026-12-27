import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter includes ech_http's MIT license. Its native components ship
/// together in one asset, using Flutter's 80-dash NOTICES separator.
void registerBangumiLicenses() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'assets/licenses/ech_http/NOTICES.txt',
      cache: false,
    );
    final notices = text.replaceAll('\r\n', '\n').split('\n${'-' * 80}\n');
    for (final notice in notices) {
      final split = notice.indexOf('\n\n');
      final name = notice.substring(0, split);
      yield LicenseEntryWithLineBreaks([name], notice.substring(split + 2));
    }
  });
}
