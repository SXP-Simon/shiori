import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';

/// PiliPlus-inspired lightweight native sharing & external link helper.
///
/// Delegates actual social distribution to the OS share ecosystem via
/// `share_plus` (no bulky image-card generator), paired with a clean
/// Shiori-styled bottom sheet for quick copy / open / AniList post actions.
class ShioriShare {
  const ShioriShare._();

  static String formatAnimeShareText({
    required String title,
    String? episodeLabel,
    String? score,
    String? season,
    required String url,
  }) {
    final lines = <String>[
      if (episodeLabel != null && episodeLabel.isNotEmpty)
        '$title · $episodeLabel'
      else
        title,
      if ((score != null && score.isNotEmpty) ||
          (season != null && season.isNotEmpty))
        [
          if (season != null && season.isNotEmpty) season,
          if (score != null && score.isNotEmpty) '★ $score',
        ].join(' · '),
      if (url.isNotEmpty) url,
    ];
    return lines.join('\n');
  }

  /// The Apple share sheet needs a non-empty popover anchor inside its view.
  static Rect? origin(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final viewport = Offset.zero & MediaQuery.sizeOf(context);
    return Rect.fromCenter(
      center: viewport.contains(center) ? center : viewport.center,
      width: 1,
      height: 1,
    );
  }

  static Future<bool> shareText({
    required String text,
    String? title,
    Rect? origin,
  }) async {
    // Suppress self-bounce if the user chooses "Copy" inside the OS share sheet.
    ClipboardLinkDetector.ignoreText(text);
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, title: title, sharePositionOrigin: origin),
      );
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on UnsupportedError {
      return false;
    }
  }

  static Future<bool> openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    try {
      // Explicit browser actions should not re-enter Shiori through Android's
      // handler for content links. OAuth still uses the external app.
      final browser =
          defaultTargetPlatform == TargetPlatform.android &&
          (AniListLink.parse(rawUrl) != null || isBangumiOrigin(uri));
      return await launchUrl(
        uri,
        mode: browser
            ? LaunchMode.inAppBrowserView
            : LaunchMode.externalApplication,
      );
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<bool> openWithFeedback(BuildContext context, String url) async {
    final opened = await openExternalUrl(url);
    if (!opened && context.mounted) {
      _toast(context, context.tr('无法打开这个链接', 'Could not open this link'));
    }
    return opened;
  }

  /// Shows the native share actions inside a [NouveauGlassBottomSheet].
  static Future<void> showShareSheet(
    BuildContext context, {
    required String title,
    required String primaryUrl,
    String? episodeLabel,
    String? score,
    String? season,
    String? anilistUrl,
    String? malUrl,
    VoidCallback? onPostToAniList,
    VoidCallback? onOpenAniList,
    String? subject,
    bool showClipboardHint = true,
  }) async {
    subject ??= context.tr('番剧', 'anime');
    final shareUrl = (anilistUrl != null && anilistUrl.isNotEmpty)
        ? anilistUrl
        : primaryUrl;
    final supportsClipboardJump =
        showClipboardHint &&
        (BangumiLink.parse(shareUrl) != null ||
            AniListLink.parse(shareUrl) != null);
    final formattedText = formatAnimeShareText(
      title: title,
      episodeLabel: episodeLabel,
      score: score,
      season: season,
      url: shareUrl,
    );

    Future<void> copy(BuildContext sheet, String value, String message) async {
      try {
        // Register before writing so an immediate lifecycle/focus hop never
        // races ahead of self-copy suppression.
        ClipboardLinkDetector.ignoreText(value);
        await Clipboard.setData(ClipboardData(text: value));
        if (!sheet.mounted) return;
        Navigator.of(sheet).pop();
        if (context.mounted) _toast(context, message);
      } on PlatformException {
        if (context.mounted) {
          _toast(
            context,
            sheet.tr('无法写入剪贴板', 'Could not copy to the clipboard'),
          );
        }
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final scheme = Theme.of(sheetCtx).colorScheme;
        return NouveauGlassBottomSheet(
          title: context.tr('分享与链接', 'Share & links'),
          titleIcon: Icons.share_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.ios_share_rounded),
                title: context.tr('系统分享', 'Share'),
                subtitle: context.tr(
                  '调用系统分享面板发送到社交应用',
                  'Choose an app to share with',
                ),
                onTap: () async {
                  final anchor = origin(sheetCtx);
                  Navigator.of(sheetCtx).pop();
                  final success = await shareText(
                    origin: anchor,
                    text: formattedText,
                    title: title,
                  );
                  if (!success && context.mounted) {
                    _toast(
                      context,
                      context.tr(
                        '无法打开系统分享，请尝试复制链接',
                        'Sharing is unavailable. Try copying the link instead.',
                      ),
                    );
                  }
                },
              ),
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.link_rounded),
                title: context.tr('复制链接', 'Copy link'),
                subtitle: shareUrl,
                onTap: () => copy(
                  sheetCtx,
                  shareUrl,
                  context.tr('已复制链接', 'Link copied'),
                ),
              ),
              PrismListRow(
                leading: const PrismGlyphBadge(
                  icon: Icons.content_copy_rounded,
                ),
                title: (context.isChinese ? '复制$subject信息' : 'Copy details'),
                subtitle: score?.isNotEmpty == true
                    ? context.tr('标题、评分与链接', 'Title, score and link')
                    : context.tr('标题与链接', 'Title and link'),
                onTap: () => copy(
                  sheetCtx,
                  formattedText,
                  (context.isChinese ? '已复制$subject信息' : 'Details copied'),
                ),
              ),
              if (onPostToAniList != null)
                PrismListRow(
                  leading: const AniListGlyphBadge(),
                  title: context.tr(
                    '发布到 AniList 公开动态',
                    'Post publicly on AniList',
                  ),
                  subtitle: context.tr(
                    '编辑内容后发布到你的 AniList 主页',
                    'Edit your post before sharing it on your profile',
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    onPostToAniList();
                  },
                ),
              if (onOpenAniList != null)
                PrismListRow(
                  leading: const AniListGlyphBadge(),
                  title: context.tr(
                    '在 Shiori 查看 AniList 详情',
                    'View AniList details in Shiori',
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    onOpenAniList();
                  },
                ),
              if (anilistUrl != null && anilistUrl.isNotEmpty)
                PrismListRow(
                  leading: const AniListGlyphBadge(),
                  title: context.tr('在浏览器查看 AniList', 'View on AniList'),
                  subtitle: anilistUrl,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await openWithFeedback(context, anilistUrl);
                  },
                ),
              if (malUrl != null && malUrl.isNotEmpty)
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.open_in_new_rounded,
                  ),
                  title: context.tr('在 MyAnimeList 打开', 'Open MyAnimeList'),
                  subtitle: malUrl,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await openWithFeedback(context, malUrl);
                  },
                ),
              if (supportsClipboardJump)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.content_paste_go_rounded,
                          size: 14,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          sheetCtx.tr(
                            '复制 Bangumi / AniList 链接后打开 Shiori 可直达对应页面',
                            'Copy a Bangumi or AniList link and open Shiori to jump right in',
                          ),
                          style: Theme.of(sheetCtx).textTheme.labelSmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.85,
                                ),
                                height: 1.35,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  static void _toast(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
