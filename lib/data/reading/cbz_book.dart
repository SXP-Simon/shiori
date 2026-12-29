import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:shiori/data/scene_search.dart' show sceneImageType;

import 'local_archive.dart';
import 'local_reading_store.dart';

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

typedef _StoredPage = ({int offset, int length});
typedef _Index = (SendPort, int, LocalBookFingerprint);

/// One short volume per reader. Keep the index and archive in one worker.
/// The display already holds the selected bytes. Only inflated images have
/// to cross back from the worker.
class CbzBook {
  late final LocalBookFingerprint _fingerprint;
  Uint8List? _source;
  Isolate? _worker;
  ReceivePort? _port;
  StreamIterator<dynamic>? _events;
  SendPort? _requests;
  int _length = 0;
  bool _closed = false;
  bool _reading = false;

  /// Available after a successful [open].
  LocalBookFingerprint get fingerprint => _fingerprint;

  /// The selected archive belongs to this session. As for LocalArchive,
  /// callers must not modify its contents before [close].
  Future<int> open(Uint8List bytes) async {
    if (_closed || _port != null) throw CbzFailure.closed;
    if (bytes.length > _maxArchive) throw CbzFailure.tooLarge;
    _source = bytes.asUnmodifiableView();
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
      final (requests, length, fingerprint) = await _next() as _Index;
      _fingerprint = fingerprint;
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
      final data = await _next();
      final source = _source;
      if (source == null) throw CbzFailure.closed;
      final Uint8List bytes;
      if (data is _StoredPage) {
        if (data.offset < 0 ||
            data.length <= 0 ||
            data.length > _maxPage ||
            data.offset > source.length - data.length) {
          throw CbzFailure.damagedPage;
        }
        bytes = Uint8List.sublistView(
          source,
          data.offset,
          data.offset + data.length,
        );
      } else {
        bytes = (data as TransferableTypedData).materialize().asUint8List();
      }
      final image = await _decode(bytes);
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
    if (event is TransferableTypedData ||
        event is _StoredPage ||
        event is _Index) {
      return event;
    }
    // Unexpected exit or worker error. Do not expose archive names or data.
    close();
    throw CbzFailure.invalid;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _source = null;
    _port?.close();
    unawaited(_events?.cancel());
    _worker?.kill(priority: Isolate.immediate);
  }
}

void _serve((TransferableTypedData, SendPort) input) {
  final (data, output) = input;
  try {
    final source = data.materialize().asUint8List();
    final archive = LocalArchive.open(
      source,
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
    final fingerprint = LocalBookFingerprint(source);
    final requests = ReceivePort();
    output.send((requests.sendPort, pages.length, fingerprint));
    requests.cast<int>().listen((index) {
      try {
        final entry = pages[index].$1;
        final bytes = entry.read(maxBytes: _maxPage);
        if (sceneImageType(bytes) == null) throw CbzFailure.damagedPage;
        // Obtain a range only from a length- and CRC-verified read backed by
        // this very archive. Never trust offsets from a ZIP header directly.
        if (entry.stored && bytes.buffer == source.buffer) {
          output.send((offset: bytes.offsetInBytes, length: bytes.length));
        } else {
          output.send(TransferableTypedData.fromList([bytes]));
        }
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
