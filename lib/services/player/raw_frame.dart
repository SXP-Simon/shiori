import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
import 'package:media_kit/media_kit.dart';

/// The Windows and Darwin playback builds omit the FFmpeg
/// PNG encoder. Reuse libmpv for the frame and the Flutter engine for PNG.
Future<void> writeRawFrame(NativePlayer player, String path) async {
  final frame = await NativePlayer.lock.synchronized(() async {
    if (player.disposed) throw StateError('Player disposed');
    final address = await player.handle;
    // Only hold the player lock for the native read. It also excludes
    // disposal while the worker isolate is using the borrowed handle.
    return compute(_readVideo, address);
  });
  final buffer = await ui.ImmutableBuffer.fromUint8List(frame.bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.bgra8888,
    );
    codec = await descriptor.instantiateCodec();
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('PNG encoding failed');
    await File(path).writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

typedef _Frame = ({int width, int height, Uint8List bytes});

_Frame _readVideo(int address) {
  final library = DynamicLibrary.open(switch (Platform.operatingSystem) {
    'windows' => 'libmpv-2.dll',
    'linux' => 'libmpv.so.2',
    _ => 'Mpv.framework/Mpv',
  });
  try {
    final api = mpv.MPV(library);
    return using((arena) {
      // libmpv takes a null-terminated array of *pointers*. 'video' excludes
      // native subtitles and OSD so the selected cue can be drawn just once.
      final args = arena<Pointer<Utf8>>(3);
      args[0] = 'screenshot-raw'.toNativeUtf8(allocator: arena);
      args[1] = 'video'.toNativeUtf8(allocator: arena);
      args[2] = nullptr;
      final result = arena<mpv.mpv_node>();
      final status = api.mpv_command_ret(
        Pointer<mpv.mpv_handle>.fromAddress(address),
        args.cast(),
        result,
      );
      if (status < 0) throw StateError('Cannot capture video ($status)');
      try {
        return _copyFrame(result.ref);
      } finally {
        api.mpv_free_node_contents(result);
      }
    });
  } finally {
    library.close();
  }
}

_Frame _copyFrame(mpv.mpv_node result) {
  if (result.format != mpv.mpv_format.MPV_FORMAT_NODE_MAP) {
    throw StateError('No video frame');
  }
  final map = result.u.list.ref;
  final fields = <String, mpv.mpv_node>{
    for (var i = 0; i < map.num; i++)
      map.keys[i].cast<Utf8>().toDartString(): map.values[i],
  };
  mpv.mpv_node field(String key, int type) {
    final value = fields[key];
    if (value == null || value.format != type) {
      throw FormatException('Missing frame field $key');
    }
    return value;
  }

  int number(String key) => field(key, mpv.mpv_format.MPV_FORMAT_INT64).u.int64;
  final format = field(
    'format',
    mpv.mpv_format.MPV_FORMAT_STRING,
  ).u.string.cast<Utf8>().toDartString();
  final width = number('w');
  final height = number('h');
  final stride = number('stride');
  final data = field('data', mpv.mpv_format.MPV_FORMAT_BYTE_ARRAY).u.ba.ref;
  if (format != 'bgr0' ||
      width <= 0 ||
      height <= 0 ||
      stride <= 0 ||
      width > stride ~/ 4 ||
      height > data.size ~/ stride ||
      data.data == nullptr) {
    throw const FormatException('Invalid native video frame');
  }
  final source = data.data.cast<Uint8>().asTypedList(data.size);
  final rowBytes = width * 4;
  final bytes = Uint8List(rowBytes * height);
  for (var y = 0; y < height; y++) {
    bytes.setRange(y * rowBytes, (y + 1) * rowBytes, source, y * stride);
  }
  // The fourth BGR0 byte is padding. Flutter expects opaque BGRA.
  for (var i = 3; i < bytes.length; i += 4) {
    bytes[i] = 255;
  }
  return (width: width, height: height, bytes: bytes);
}
