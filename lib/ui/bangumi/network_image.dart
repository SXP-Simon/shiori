import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shiori/services/bangumi_transport.dart';

final _resolvers = Expando<NetworkImage Function(NetworkImage)>();

extension BangumiArtwork on BangumiTransport {
  NetworkImage Function(NetworkImage) get imageResolver =>
      _resolvers[this] ??= resolveImage;

  NetworkImage resolveImage(NetworkImage image) {
    final uri = Uri.tryParse(image.url);
    if (uri == null ||
        uri.host != 'lain.bgm.tv' ||
        !BangumiTransport.supports(uri)) {
      return image;
    }
    return _BangumiImage(this, image, uri);
  }
}

/// Keep Flutter's image cache, animated codecs and size-aware thumbnail
/// decoder. Only fetching the bytes uses the same path as the catalogue.
class _BangumiImage extends ImageProvider<NetworkImage>
    implements NetworkImage {
  const _BangumiImage(this.transport, this.source, this.uri);
  final BangumiTransport transport;
  final NetworkImage source;
  final Uri uri;

  @override
  String get url => source.url;
  @override
  double get scale => source.scale;
  @override
  Map<String, String>? get headers => source.headers;
  @override
  WebHtmlElementStrategy get webHtmlElementStrategy =>
      source.webHtmlElementStrategy;

  @override
  Future<NetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    NetworkImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(decode),
      scale: scale,
      debugLabel: url,
    );
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final data = await transport.request(uri, headers: headers ?? const {});
      if (data.status != 200 || data.bytes.isEmpty) {
        throw NetworkImageLoadException(statusCode: data.status, uri: uri);
      }
      return await decode(await ui.ImmutableBuffer.fromUint8List(data.bytes));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _BangumiImage &&
      other.transport == transport &&
      other.source == source;

  @override
  int get hashCode => Object.hash(transport, source);
}
