import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

class DocumentTooLarge implements Exception {
  const DocumentTooLarge();
}

/// On desktop and iOS the system selector returns a file. Keep paths scoped
/// to this method. Android enforces the same byte budget in DocumentPickerHost.
Future<Uint8List?> selectDocument(XTypeGroup type, {required int limit}) async {
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: [type],
  );
  if (file == null) return null;
  if (await file.length() > limit) throw const DocumentTooLarge();
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    // Files can grow between stat and read.
    if (bytes.length + chunk.length > limit) throw const DocumentTooLarge();
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}
