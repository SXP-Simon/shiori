import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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

  static Future<void> shareText({
    required String text,
    String? title,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        title: title,
      ),
    );
  }

  static Future<bool> openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Shows a compact PiliPlus-style native share action sheet styled with
  /// Shiori's [NouveauGlassBottomSheet].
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
  }) async {
    final shareUrl = (anilistUrl != null && anilistUrl.isNotEmpty)
        ? anilistUrl
        : primaryUrl;
    final formattedText = formatAnimeShareText(
      title: title,
      episodeLabel: episodeLabel,
      score: score,
      season: season,
      url: shareUrl,
    );

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (sheetCtx) {
        return NouveauGlassBottomSheet(
          title: '分享与外部链接',
          titleIcon: Icons.share_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.ios_share_rounded),
                title: '系统分享',
                subtitle: '调用系统分享面板发送到社交应用',
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  await shareText(text: formattedText, title: title);
                },
              ),
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.link_rounded),
                title: '复制链接',
                subtitle: shareUrl,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: shareUrl));
                  if (!sheetCtx.mounted) return;
                  Navigator.of(sheetCtx).pop();
                  _toast(context, '已复制链接');
                },
              ),
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.content_copy_rounded),
                title: '复制番剧信息',
                subtitle: '标题、评分与链接',
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: formattedText));
                  if (!sheetCtx.mounted) return;
                  Navigator.of(sheetCtx).pop();
                  _toast(context, '已复制番剧信息');
                },
              ),
              if (onPostToAniList != null)
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.campaign_rounded,
                    color: NouveauColors.gold,
                  ),
                  title: '发布到 AniList 公开动态',
                  subtitle: '将当前观看记录分享到你的 AniList 主页',
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    onPostToAniList();
                  },
                ),
              if (anilistUrl != null && anilistUrl.isNotEmpty)
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.open_in_new_rounded),
                  title: '在 AniList 打开',
                  subtitle: anilistUrl,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await openExternalUrl(anilistUrl);
                  },
                ),
              if (malUrl != null && malUrl.isNotEmpty)
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.open_in_new_rounded),
                  title: '在 MyAnimeList 打开',
                  subtitle: malUrl,
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    await openExternalUrl(malUrl);
                  },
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
