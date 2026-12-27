import 'package:media_kit/media_kit.dart';
import 'package:shiori/services/watch_network.dart';

/// These mpv properties belong to the player, not a single Media. Scope them
/// to one origin and restore them before using the same player for downloads.
class PlaybackProxy {
  bool _proxySet = false;
  bool _restricted = false;

  Future<bool> apply(
    PlatformPlayer? player, {
    required String? configured,
    required bool nineAnime,
    required bool Function() current,
    bool subscription = false,
  }) async {
    final proxy = nineAnime && !subscription ? configured ?? '' : '';
    final address = WatchNetwork.parse(proxy);
    if (address == null || (proxy.isNotEmpty && proxy != 'http://$address')) {
      return false;
    }
    // libavformat consults http_proxy if no option was supplied. An explicit
    // non-HTTP value selects direct transport, keeping loopback URLs local.
    final target = subscription ? 'direct://' : proxy;
    if (!_proxySet && !_restricted && target.isEmpty && !subscription) {
      return current();
    }
    if (player is! NativePlayer) return false;
    return NativePlayer.lock.synchronized(() async {
      if (!current() || player.disposed) return false;
      // media_kit's setter does not propagate the return code. Read back the
      // property before any request so unsupported builds cannot fall through.
      if (_proxySet || target.isNotEmpty) {
        _proxySet = true;
        await player.setProperty('http-proxy', target);
        if (!current() || await player.getProperty('http-proxy') != target) {
          return false;
        }
        _proxySet = target.isNotEmpty;
      }
      if (!current()) return false;
      // Subscriptions have already been rewritten to loopback HTTP. FFmpeg
      // needs crypto for standard HLS and httpproxy for 9anime CONNECT.
      final protocols = subscription
          ? 'tcp,http,crypto'
          : target.isNotEmpty
          ? 'tcp,tls,http,https,crypto,data,httpproxy'
          : const PlayerConfiguration().protocolWhitelist.join(',');
      _restricted = true;
      await player.setProperty(
        'demuxer-lavf-o',
        'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,'
            'protocol_whitelist=[$protocols]',
      );
      if (!current()) return false;
      final read = await player.getProperty('demuxer-lavf-o');
      if (!read.endsWith('protocol_whitelist=$protocols') &&
          !read.endsWith('protocol_whitelist=[$protocols]')) {
        return false;
      }
      _restricted = subscription || target.isNotEmpty;
      return current();
    });
  }
}
