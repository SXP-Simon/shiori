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
    final target = nineAnime && !subscription ? configured ?? '' : '';
    final address = WatchNetwork.parse(target);
    if (address == null || (target.isNotEmpty && target != 'http://$address')) {
      return false;
    }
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
      // Keep media_kit 1.2's HLS demuxer settings. Imported playlists must
      // not open a local file. FFmpeg needs httpproxy for a CONNECT tunnel.
      final protocols = subscription
          ? 'tcp,tls,https,crypto,data'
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
