import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/anilist_session.dart';

import 'private_content.dart';

/// A post can specify a pixel width or a percentage. Cap the decoded size as
/// well as the layout size so a grid of large GIFs does not fill the cache.
class AniListInlineImage extends StatelessWidget {
  const AniListInlineImage({
    super.key,
    required this.url,
    this.width = '',
    this.alt = '',
    this.centered = false,
    this.preview = false,
    this.privateSession,
    required this.gallery,
    required this.index,
  });
  final String url;
  final String width;
  final String alt;
  final bool centered;
  final bool preview;
  final AniListSession? privateSession;
  final List<String> gallery;
  final int index;

  @override
  Widget build(BuildContext context) {
    final percent = width.endsWith('%');
    final value = double.tryParse(width.replaceFirst('%', ''));
    final requested = value != null && value.isFinite && value > 0
        ? value
        : null;
    return NouveauInlineImage(
      image: NetworkImage(url),
      width: percent ? null : requested,
      widthFactor: percent && requested != null ? requested / 100 : null,
      compact: preview,
      alignment: centered ? Alignment.center : AlignmentDirectional.centerStart,
      semanticLabel: alt.isEmpty
          ? context.tr('帖子配图，轻触放大', 'Post image. Tap to zoom.')
          : context.tr('$alt，轻触放大', '$alt. Tap to zoom.'),
      onOpenOriginal: privateSession == null
          ? () => ShioriShare.openWithFeedback(context, url)
          : null,
      onTap: () => showAniListImage(
        context,
        url,
        alt,
        images: gallery,
        index: index,
        privateSession: privateSession,
      ),
    );
  }
}

Future<void> showAniListImage(
  BuildContext context,
  String url,
  String name, {
  List<String>? images,
  int index = 0,
  AniListSession? privateSession,
}) {
  // Only approved URLs may enter a private gallery, including adjacent pages.
  final urls = images != null && images.isNotEmpty
      ? List<String>.of(images)
      : [url];
  final epoch = privateSession?.epoch;
  return showNouveauImageGallery(
    context,
    images: [for (final source in urls) NetworkImage(source)],
    initialIndex: index,
    caption: name,
    wrap: privateSession == null
        ? null
        : (gallery) => aniListPrivateOverlay(privateSession, epoch!, gallery),
    onOpenOriginal: privateSession == null
        ? (host, page) => ShioriShare.openWithFeedback(host, urls[page])
        : null,
    onCopyLink: privateSession == null
        ? (page) => _copyImageLink(urls[page])
        : null,
  );
}

Future<bool> _copyImageLink(String url) async {
  try {
    await Clipboard.setData(ClipboardData(text: url));
    return true;
  } on PlatformException {
    return false;
  }
}
