import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:shiori/data/scene_search.dart' show sceneImageType;

import 'local_archive.dart';

enum CbzFailure implements Exception {
  invalid,
  encrypted,
  unsupported,
  tooLarge,
  noPages,
  damagedPage,
  closed,
}

const _maxArchive = 32 * 1024 * 1024;
const _maxPage = 12 * 1024 * 1024;

/// One short volume per reader. Keep the index and archive in one worker.
/// Only the requested image crosses back, never a view of the entire ZIP.
class CbzBook {
  Isolate? _worker;
  ReceivePort? _port;
  StreamIterator<dynamic>? _events;
  SendPort? _requests;
  int _length = 0;
  bool _closed = false;
  bool _reading = false;

  Future<int> open(Uint8List bytes) async {
    if (_closed || _port != null) throw CbzFailure.closed;
    if (bytes.length > _maxArchive) throw CbzFailure.tooLarge;
    final port = _port = ReceivePort();
    _events = StreamIterator(port);
    try {
      final worker = await Isolate.spawn(
        _serve,
        (TransferableTypedData.fromList([bytes]), port.sendPort),
        debugName: 'Shiori CBZ',
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      if (_closed) {
        worker.kill(priority: Isolate.immediate);
        throw CbzFailure.closed;
      }
      _worker = worker;
      final (requests, length) = await _next() as (SendPort, int);
      _requests = requests;
      return _length = length;
    } catch (error) {
      close();
      throw error is CbzFailure ? error : CbzFailure.invalid;
    }
  }

  /// The display owns the returned image. Request pages one at a time so
  /// quick navigation can skip intermediate pages without allocating them.
  Future<ui.Image> page(int index) async {
    if (_closed || _requests == null) throw CbzFailure.closed;
    if (_reading || index < 0 || index >= _length) {
      throw CbzFailure.damagedPage;
    }
    _reading = true;
    try {
      _requests!.send(index);
      final data = await _next() as TransferableTypedData;
      final image = await _decode(data.materialize().asUint8List());
      if (_closed) {
        image.dispose();
        throw CbzFailure.closed;
      }
      return image;
    } on CbzFailure {
      rethrow;
    } catch (_) {
      throw CbzFailure.damagedPage;
    } finally {
      _reading = false;
    }
  }

  Future<Object> _next() async {
    final events = _events!;
    if (!await events.moveNext() || _closed) throw CbzFailure.closed;
    final event = events.current;
    if (event is CbzFailure) throw event;
    if (event is TransferableTypedData || event is (SendPort, int)) {
      return event;
    }
    // Unexpected exit or worker error. Do not expose archive names or data.
    close();
    throw CbzFailure.invalid;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _port?.close();
    unawaited(_events?.cancel());
    _worker?.kill(priority: Isolate.immediate);
  }
}

void _serve((TransferableTypedData, SendPort) input) {
  final (data, output) = input;
  try {
    final archive = LocalArchive.open(
      data.materialize().asUint8List(),
      maxBytes: _maxArchive,
      maxEntryBytes: _maxArchive,
      maxExpandedBytes: 96 * 1024 * 1024,
      maxEntries: 1024,
    );
    final pages =
        [
          for (final entry in archive.entries)
            if (_isPage(entry.name)) (entry, _naturalKey(entry.name)),
        ]..sort((a, b) {
          final order = a.$2.compareTo(b.$2);
          return order == 0 ? a.$1.name.compareTo(b.$1.name) : order;
        });
    if (pages.isEmpty) {
      output.send(CbzFailure.noPages);
      return;
    }
    final requests = ReceivePort();
    output.send((requests.sendPort, pages.length));
    requests.cast<int>().listen((index) {
      try {
        final bytes = pages[index].$1.read(maxBytes: _maxPage);
        if (sceneImageType(bytes) == null) throw CbzFailure.damagedPage;
        output.send(TransferableTypedData.fromList([bytes]));
      } catch (error) {
        output.send(
          error == LocalArchiveFailure.tooLarge
              ? CbzFailure.tooLarge
              : CbzFailure.damagedPage,
        );
      }
    });
  } on LocalArchiveFailure catch (error) {
    output.send(switch (error) {
      LocalArchiveFailure.invalid => CbzFailure.invalid,
      LocalArchiveFailure.encrypted => CbzFailure.encrypted,
      LocalArchiveFailure.unsupported => CbzFailure.unsupported,
      LocalArchiveFailure.tooLarge => CbzFailure.tooLarge,
    });
  } catch (_) {
    output.send(CbzFailure.invalid);
  }
}

final _extension = RegExp(r'\.(?:jpe?g|png|webp)$', caseSensitive: false);
bool _isPage(String name) =>
    _extension.hasMatch(name) &&
    !name
        .split('/')
        .any(
          (part) => part.startsWith('.') || part.toLowerCase() == '__macosx',
        );

final _digits = RegExp(r'[0-9]+');
final _zeroes = RegExp(r'^0+');

/// Compare digit runs by significant length, then value. ZIP names have a
/// 16-bit byte length, so five places suffice even for very long numbers.
String _naturalKey(String name) =>
    name.toLowerCase().replaceAllMapped(_digits, (match) {
      final digits = match[0]!.replaceFirst(_zeroes, '');
      return '${digits.length.toString().padLeft(5, '0')}$digits';
    });

Future<ui.Image> _decode(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width;
    final h = descriptor.height;
    if (w <= 0 || h <= 0) throw CbzFailure.damagedPage;
    if (w > 8192 || h > 8192 || w * h > 16 * 1024 * 1024) {
      throw CbzFailure.tooLarge;
    }
    // A normal portrait page stays sharp when zoomed. Bound the display
    // surface independently of the archive's compressed and expanded sizes.
    final scale = math.min(
      1.0,
      math.min(4096 / math.max(w, h), math.sqrt(3 * 1024 * 1024 / (w * h))),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * scale).floor()),
      targetHeight: math.max(1, (h * scale).floor()),
    );
    if (codec.frameCount != 1) throw CbzFailure.damagedPage;
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
