import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const credentialChannel = MethodChannel(
  'io.shiori.nouveau.shiori/anilist_credentials',
);

/// Return opaque handles to an in-memory fixture, never invoke the real store.
void mockCredentials() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final protected = <Uint8List>[];
  messenger.setMockMethodCallHandler(credentialChannel, (call) async {
    final input = call.arguments as Uint8List;
    switch (call.method) {
      case 'protect':
        protected.add(input);
        return Uint8List.fromList([protected.length - 1]);
      case 'unprotect':
        if (input.length == 1 && input.first < protected.length) {
          return protected[input.first];
        }
        throw PlatformException(code: 'unavailable');
      default:
        throw MissingPluginException();
    }
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(credentialChannel, null),
  );
}
