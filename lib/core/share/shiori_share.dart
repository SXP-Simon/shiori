import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart'
    as selector;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shiori/core/share/anime_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';

export 'package:shiori/core/share/anime_share.dart';

part 'share_card.dart';

/// Share only the public information shown in the preview. The operating
/// system handles distribution, and image export runs only on request.
class ShioriShare {
  const ShioriShare._();

  static String formatAnimeShareText({
    required String title,
    String? episodeLabel,
    String? score,
    String? season,
    AnimeShare? anime,
    required String url,
  }) {
    if (anime != null) return anime.text(url);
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

  /// Reports whether the platform accepted the link. Shows any error here.
  static Future<bool> openWithFeedback(BuildContext context, String url) async {
    final opened = await openExternalUrl(url);
    if (!opened &&
        context.mounted &&
        ModalRoute.isCurrentOf(context) != false) {
      showErrorToast(
        context,
        context.tr('无法打开这个链接', 'Could not open this link'),
      );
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
    AnimeShare? anime,
    String? anilistUrl,
    String? malUrl,
    ValueChanged<String>? onPostToAniList,
    VoidCallback? onOpenAniList,
    String? subject,
    bool showClipboardHint = true,
  }) async {
    subject ??= context.tr('番剧', 'anime');
    final target = (anilistUrl != null && anilistUrl.isNotEmpty)
        ? anilistUrl
        : primaryUrl;
    final shareUrl = anime == null ? target : _publicTitleUrl(target);
    final supportsClipboardJump =
        showClipboardHint &&
        (BangumiLink.parse(shareUrl) != null ||
            AniListLink.parse(shareUrl) != null);
    final formattedText = formatAnimeShareText(
      title: title,
      episodeLabel: episodeLabel,
      score: score,
      season: season,
      anime: anime,
      url: shareUrl,
    );

    final coverUrl = anime?.cover ?? '';
    final content = anime == null
        ? null
        : NouveauShareContent(
            title: anime.title,
            subtitle: anime.alternative,
            metadata: anime.facts,
            coverMetadata: anime.release,
            coverBadge: anime.rating.isEmpty ? '' : '★ ${anime.rating}',
            credits: anime.credits,
            summary: anime.summary,
            linkLabel: shareUrl,
          );

    Future<void> copy(BuildContext sheet, String value, String message) async {
      try {
        // Register before writing so an immediate lifecycle/focus hop never
        // races ahead of self-copy suppression.
        ClipboardLinkDetector.ignoreText(value);
        await Clipboard.setData(ClipboardData(text: value));
        if (!sheet.mounted) return;
        Navigator.of(sheet).pop();
        if (context.mounted) {
          showSuccessToast(context, message, icon: Icons.check_rounded);
        }
      } on Exception {
        if (sheet.mounted) {
          showErrorToast(
            sheet,
            sheet.tr('无法写入剪贴板', 'Could not copy to the clipboard'),
          );
        }
      }
    }

    await showNouveauModalSheet<void>(
      context: context,
      builder: (sheetCtx) {
        Future<void> share() async {
          final anchor = origin(sheetCtx);
          Navigator.of(sheetCtx).pop();
          final success = await shareText(
            origin: anchor,
            text: formattedText,
            title: title,
          );
          if (!success && context.mounted) {
            showErrorToast(
              context,
              context.tr(
                '无法打开系统分享，请尝试复制信息',
                'Sharing is unavailable. Try copying the details instead.',
              ),
            );
          }
        }

        final copyTitle = context.isChinese ? '复制$subject信息' : 'Copy details';
        Future<void> copyDetails() => copy(
          sheetCtx,
          formattedText,
          context.isChinese ? '已复制$subject信息' : 'Details copied',
        );
        Future<void> copyLink() =>
            copy(sheetCtx, shareUrl, context.tr('已复制链接', 'Link copied'));
        return NouveauGlassBottomSheet(
          title: context.tr('分享与链接', 'Share & links'),
          titleIcon: Icons.share_rounded,
          child: NouveauSharePanel(
            preview: content == null
                ? null
                : NouveauSharePreview(
                    content: content,
                    thumbnail: coverUrl.isEmpty
                        ? null
                        : NouveauNetworkImage(url: coverUrl),
                  ),
            actions: [
              if (content != null) ...[
                NouveauShareAction(
                  label: context.tr('系统分享', 'Share'),
                  icon: Icons.ios_share_rounded,
                  onPressed: share,
                  primary: true,
                ),
                NouveauShareAction(
                  label: context.tr('分享图卡', 'Share card'),
                  icon: Icons.photo_library_outlined,
                  onPressed: () => _showCard(sheetCtx, content, coverUrl),
                  primary: true,
                ),
                if (shareUrl.isNotEmpty)
                  NouveauShareAction(
                    label: context.tr('复制链接', 'Copy link'),
                    icon: Icons.link_rounded,
                    onPressed: copyLink,
                  ),
                NouveauShareAction(
                  label: copyTitle,
                  icon: Icons.copy_all_rounded,
                  onPressed: copyDetails,
                ),
              ],
            ],
            hint: !supportsClipboardJump
                ? null
                : anime != null
                ? sheetCtx.tr(
                    '复制链接后，可在 Shiori 直达详情',
                    'Copy the link to open this title in Shiori',
                  )
                : sheetCtx.tr(
                    '复制 Bangumi / AniList 链接后打开 Shiori 可直达对应页面',
                    'Copy a Bangumi or AniList link and open Shiori to jump right in',
                  ),
            children: [
              if (anime == null) ...[
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.ios_share_rounded),
                  title: context.tr('系统分享', 'Share'),
                  subtitle: context.tr(
                    '调用系统分享面板发送到社交应用',
                    'Choose an app to share with',
                  ),
                  onTap: share,
                ),
                if (shareUrl.isNotEmpty)
                  PrismListRow(
                    leading: const PrismGlyphBadge(icon: Icons.link_rounded),
                    title: context.tr('复制链接', 'Copy link'),
                    subtitle: shareUrl,
                    onTap: copyLink,
                  ),
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.content_copy_rounded,
                  ),
                  title: copyTitle,
                  subtitle: score?.isNotEmpty == true
                      ? context.tr('标题、评分与链接', 'Title, score and link')
                      : context.tr('标题与链接', 'Title and link'),
                  onTap: copyDetails,
                ),
              ],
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
                    onPostToAniList(formattedText);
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
                  subtitle: anime == null ? anilistUrl : null,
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
                  subtitle: anime == null ? malUrl : null,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await openWithFeedback(context, malUrl);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  // A watch URL can contain a session token or point at a local stream.
  // Only catalog detail links belong in a message.
  static String _publicTitleUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return '';
    }
    // A title's identity is in its path. Drop tracking or session parameters
    // before parsing, and leave the original path for traversal checks.
    final catalogPath = raw.trim().split(RegExp(r'[?#]')).first;
    final bgm = BangumiLink.parse(catalogPath);
    if (bgm?.page == 'subject' && bgm!.id > 0) {
      return 'https://bgm.tv/subject/${bgm.id}';
    }
    final al = AniListLink.parse(catalogPath);
    if (al != null &&
        {'anime', 'manga'}.contains(al.page) &&
        (al.id ?? 0) > 0) {
      return 'https://anilist.co/${al.page}/${al.id}';
    }
    if (uri.host == '9anime.ms' &&
        RegExp(r'^/info/[a-zA-Z0-9_-]+/?$').hasMatch(uri.path)) {
      return 'https://9anime.ms${uri.path}';
    }
    return '';
  }
}
