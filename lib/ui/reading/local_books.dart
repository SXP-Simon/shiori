import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<void> showLocalBooks(BuildContext context) =>
    showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('本地阅读', 'Local books'),
      titleIcon: Icons.auto_stories_outlined,
      child: const _LocalBooks(),
    );

class _LocalBooks extends StatefulWidget {
  const _LocalBooks();

  @override
  State<_LocalBooks> createState() => _LocalBooksState();
}

class _LocalBooksState extends State<_LocalBooks> {
  bool _busy = false;
  String? _notice;
  bool _failed = false;

  bool get _onTop => ModalRoute.of(context)?.isCurrent == true;

  Future<void> _open(LocalBookFormat format) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final reader = await _load(format);
      if (!mounted || !_onTop || reader == null) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => reader));
    } catch (error) {
      if (!mounted || !_onTop) return;
      _failed = true;
      _notice = switch (error) {
        LocalBookPickFailure.tooLarge => context.tr(
          '文件超过 ${format.maxBytes >> 20} MiB，请选择较小的版本。',
          'This file exceeds ${format.maxBytes >> 20} MiB. Choose a smaller edition.',
        ),
        EpubFailure.tooLarge => context.tr(
          '书内文档过大或过于复杂，请选择较小的版本。',
          'The book is too large or complex. Try a smaller edition.',
        ),
        EpubFailure.encrypted => context.tr(
          '无法打开加密书籍，请选择未加密的 EPUB。',
          'This book is encrypted. Choose a DRM-free EPUB.',
        ),
        EpubFailure.noText => context.tr(
          '这本书没有可读的文字章节。',
          'This book has no readable text chapters.',
        ),
        EpubFailure.invalid || EpubFailure.unsupported => context.tr(
          '无法识别这本书，请选择完整的 UTF-8 文字版 EPUB。',
          'Choose an intact text EPUB with UTF-8 chapters.',
        ),
        _ => context.tr(
          '暂时无法读取文件，请重新选择。',
          'Could not read the file. Choose it again.',
        ),
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Keep the original file out of the route builder and the EPUB page.
  Future<Widget?> _load(LocalBookFormat format) async {
    final bytes = await LocalBookPicker.pick(format);
    if (!mounted || !_onTop || bytes == null) return null;
    if (format == LocalBookFormat.cbz) {
      final session = await LocalReadingStore.instance.open(format, bytes);
      return CbzReaderScreen(bytes: bytes, session: session);
    }
    final book = await compute(parseEpub, bytes);
    if (!mounted || !_onTop) return null;
    final session = await LocalReadingStore.instance.open(format, bytes);
    return EpubReaderScreen(book: book, session: session);
  }

  Future<void> _clear() async {
    if (_busy) return;
    final confirmed = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('清除阅读位置？', 'Clear positions?'),
      titleIcon: Icons.delete_outline_rounded,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              sheet.tr(
                '所有本地书籍将从头开始阅读。原文件、离线动画和账号进度不受影响。',
                'All local books will start from the beginning. Files, downloaded episodes and account progress stay untouched.',
              ),
            ),
            const SizedBox(height: 16),
            NouveauVineButton(
              label: sheet.tr('保留位置', 'Keep positions'),
              onPressed: () => Navigator.pop(sheet, false),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: sheet.nouveau.scheme.error,
              ),
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(sheet.tr('确认清除', 'Clear positions')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted || !_onTop) return;
    setState(() => _busy = true);
    final cleared = await LocalReadingStore.instance.clear();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !cleared;
      _notice = cleared
          ? context.tr('已清除本机阅读位置。', 'Saved positions cleared.')
          : context.tr('暂时无法清除，请重试。', 'Could not clear positions. Try again.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr(
            '选择自己的未加密文件。再次选择同一文件，即可接着读。',
            'Choose a DRM-free file. Select the same file again to resume.',
          ),
        ),
        const SizedBox(height: 16),
        PrismGroupedCard(
          children: [
            PrismListRow(
              leading: const PrismGlyphBadge(icon: Icons.menu_book_outlined),
              title: context.tr('打开 EPUB', 'Open EPUB'),
              subtitle: context.tr(
                '纯文字小说 · 最大 16 MiB',
                'Text only · Up to 16 MiB',
              ),
              trailing: const Icon(Icons.folder_open_rounded, size: 20),
              onTap: _busy ? null : () => _open(LocalBookFormat.epub),
            ),
            PrismListRow(
              leading: const PrismGlyphBadge(
                icon: Icons.collections_bookmark_outlined,
              ),
              title: context.tr('打开 CBZ', 'Open CBZ'),
              subtitle: context.tr(
                '漫画单话或短卷 · 最大 32 MiB',
                'Comic chapter · Up to 32 MiB',
              ),
              trailing: const Icon(Icons.folder_open_rounded, size: 20),
              onTap: _busy ? null : () => _open(LocalBookFormat.cbz),
            ),
          ],
        ),
        if (_busy) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(semanticsLabel: context.tr('处理中', 'Working')),
        ],
        if (_notice != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _notice!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _failed
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          context.tr(
            '阅读位置仅保存在本机，最多 64 本。Shiori 不上传书籍，也不会自动更新 Bangumi 或 AniList。',
            'Positions for up to 64 books stay on this device. Shiori does not upload books or update Bangumi or AniList automatically.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: _busy ? null : _clear,
            child: Text(context.tr('清除全部阅读位置', 'Clear all saved positions')),
          ),
        ),
      ],
    );
  }
}
