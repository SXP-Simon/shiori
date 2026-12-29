import 'dart:async';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/selected_document.dart';

class _Selector extends FileSelectorPlatform {
  XFile? file;
  Completer<XFile?>? pending;
  final calls = <XTypeGroup>[];

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls.add(acceptedTypeGroups!.single);
    return pending == null ? file : await pending!.future;
  }
}

class _StreamFile extends XFile {
  _StreamFile(this.reported, this.parts) : super('/private/book.epub');
  final int reported;
  final List<int> parts;
  int reads = 0;

  @override
  Future<int> length() async => reported;
  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    for (final part in parts) {
      reads++;
      if (part < 0) throw StateError(path);
      yield Uint8List(part);
    }
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.shiori.nouveau.shiori/local_book');
  const epub = LocalBookFormat.epub;
  const cbz = LocalBookFormat.cbz;
  late _Selector picker;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final previous = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = picker = _Selector();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      FileSelectorPlatform.instance = previous;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });
  });

  test('select one document, cancel and ignore duplicate requests', () async {
    final pending = picker.pending = Completer<XFile?>();
    final first = LocalBookPicker.pick(epub);
    expect(await LocalBookPicker.pick(cbz), isNull);
    expect(picker.calls.single.extensions, ['epub']);
    pending.complete();
    expect(await first, isNull);
    picker.pending = null;
    picker.file = XFile.fromData(Uint8List.fromList([1, 2, 3]));
    expect(await LocalBookPicker.pick(cbz), [1, 2, 3]);
    expect(picker.calls.last.extensions, ['cbz', 'zip']);
    expect(cbz.maxBytes, 32 << 20);
    expect(epub.maxBytes, 16 << 20);
  });

  test('iOS providers can offer an unregistered CBZ file', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await LocalBookPicker.pick(cbz);
    expect(picker.calls.single.uniformTypeIdentifiers, contains('public.data'));
    await LocalBookPicker.pick(epub);
    expect(picker.calls.last.uniformTypeIdentifiers, [
      'org.idpf.epub-container',
    ]);
  });

  test('declared size, streaming growth and exact boundary', () async {
    final large = _StreamFile(epub.maxBytes + 1, [-1]);
    picker.file = large;
    await expectLater(
      LocalBookPicker.pick(epub),
      throwsA(LocalBookPickFailure.tooLarge),
    );
    expect(large.reads, 0);
    final growing = _StreamFile(1, [4, 4, 1, -1]);
    picker.file = growing;
    await expectLater(
      selectDocument(cbz.type, limit: 8),
      throwsA(isA<DocumentTooLarge>()),
    );
    expect(growing.reads, 3);
    picker.file = _StreamFile(8, [4, 4]);
    expect(await selectDocument(cbz.type, limit: 8), hasLength(8));
  });

  test('provider details do not escape a failed read, then retry', () async {
    picker.file = _StreamFile(1, [-1]);
    await expectLater(
      LocalBookPicker.pick(epub),
      throwsA(LocalBookPickFailure.unavailable),
    );
    picker.file = null;
    expect(await LocalBookPicker.pick(epub), isNull);
  });

  test('Android only asks for a format and handles native limits', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final methods = <String>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.arguments, isNull);
      methods.add(call.method);
      return switch (methods.length) {
        1 => null,
        2 => throw PlatformException(code: 'too_large'),
        3 => throw PlatformException(
          code: 'busy',
          message: '/private/book.cbz',
        ),
        _ => Uint8List.fromList([8, 9]),
      };
    });
    expect(await LocalBookPicker.pick(epub), isNull);
    await expectLater(
      LocalBookPicker.pick(epub),
      throwsA(LocalBookPickFailure.tooLarge),
    );
    await expectLater(
      LocalBookPicker.pick(cbz),
      throwsA(LocalBookPickFailure.unavailable),
    );
    expect(await LocalBookPicker.pick(cbz), [8, 9]);
    expect(methods, ['epub', 'epub', 'cbz', 'cbz']);
    expect(picker.calls, isEmpty);
  });
}
