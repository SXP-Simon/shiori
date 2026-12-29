import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/mangadex.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_folding.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';

class MangaDexSearchPage extends StatefulWidget {
  const MangaDexSearchPage({
    super.key,
    required this.title,
    this.createClient = MangaDexClient.new,
  });

  final ReadingTitle title;
  final MangaDexClient Function() createClient;

  @override
  State<MangaDexSearchPage> createState() => _MangaDexSearchPageState();
}

class _MangaDexSearchPageState extends State<MangaDexSearchPage> {
  late final _text = TextEditingController(text: widget.title.name);
  String? _query;
  int _search = 0;
  bool _invalid = false;

  @override
  void didUpdateWidget(MangaDexSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.title;
    final current = widget.title;
    if (old.name != current.name ||
        old.aniListId != current.aniListId ||
        old.bangumiId != current.bangumiId ||
        old.malId != current.malId) {
      _text.text = current.name;
      _query = null;
      _invalid = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit() {
    if (_query == null && !_invalid) return;
    setState(() {
      _query = null;
      _invalid = false;
    });
  }

  void _submit() {
    FocusScope.of(context).unfocus();
    final name = _text.text.trim();
    setState(() {
      _search++;
      _invalid = !ReadingTitle.validQuery(name);
      _query = _invalid ? null : name;
    });
  }

  Future<void> _aliases() async {
    FocusScope.of(context).unfocus();
    final value = await showReadingTitlePicker(
      context,
      names: widget.title.names,
      selected: _text.text.trim(),
    );
    if (!mounted ||
        value == null ||
        value == _text.text ||
        !widget.title.names.contains(value)) {
      return;
    }
    _text.text = value;
    _edit();
  }

  Widget _edition(MangaDexTitle title) {
    final name = _name(context, title);
    return _ResultRow(
      title: name,
      subtitle: [
        if (title.match == MangaDexMatch.aniList)
          context.tr('AniList 编号相同', 'AniList ID match')
        else if (title.match == MangaDexMatch.mal)
          context.tr('MAL 编号相同', 'MAL ID match'),
        if (title.year != null) '${title.year}',
        if (title.authors.isNotEmpty) title.authors,
        if (name != title.name) title.name,
      ].join(' · '),
      leading: PrismGlyphBadge(
        icon: title.match == MangaDexMatch.unverified
            ? Icons.menu_book_rounded
            : Icons.link_rounded,
      ),
      trailing: Icons.chevron_right_rounded,
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              _Chapters(title: title, createClient: widget.createClient),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _query;
    return _Page(
      title: 'MangaDex',
      header: [
        PrismSectionHeader(
          title: context.tr('查找漫画', 'Search'),
          icon: Icons.menu_book_rounded,
          trailing: widget.title.names.length < 2
              ? null
              : Wrap(
                  children: [
                    NouveauTheaterRoutePill(
                      label: context.tr('切换书名', 'Other titles'),
                      icon: Icons.translate_rounded,
                      onTap: _aliases,
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        NouveauSearchBar(
          controller: _text,
          hintText: context.tr('输入漫画书名', 'Enter a manga title'),
          onSubmitted: (_) => _submit(),
          onChanged: (_) => _edit(),
          leadingAction: const SizedBox(width: 4),
          trailingAction: IconButton.filled(
            tooltip: context.tr('搜索', 'Search'),
            icon: const Icon(Icons.search_rounded),
            onPressed: _submit,
          ),
        ),
        const SizedBox(height: 16),
        if (query == null)
          NouveauNoticeBanner(
            icon: _invalid ? Icons.edit_outlined : Icons.info_outline_rounded,
            message: _invalid
                ? context.tr(
                    '请输入不超过 160 个字符的书名，避免粘贴链接或授权信息。',
                    'Enter up to 160 characters without links or credentials.',
                  )
                : context.tr(
                    '搜索时只向 MangaDex 发送当前书名。仅展示标为 safe 的漫画。',
                    'Search sends only this title to MangaDex. Only titles rated safe are shown.',
                  ),
          )
        else
          Text(context.tr('请核对作品和版本', 'Choose the matching edition')),
      ],
      results: query == null
          ? null
          : _Results<MangaDexTitle>(
              key: ValueKey(_search),
              createClient: widget.createClient,
              load: (client, offset) => client.search(
                query,
                aniListId: widget.title.aniListId,
                malId: widget.title.malId,
                offset: offset,
              ),
              id: (title) => title.id,
              row: _edition,
              empty: context.tr(
                '未找到匹配的漫画。试试原名或其他译名。',
                'No matching safe titles. Try the original title or another translation.',
              ),
            ),
    );
  }
}

String _name(BuildContext context, MangaDexTitle title) {
  final local = context.isChinese ? title.chineseName : title.englishName;
  return local.isEmpty ? title.name : local;
}

class _Chapters extends StatefulWidget {
  const _Chapters({required this.title, required this.createClient});

  final MangaDexTitle title;
  final MangaDexClient Function() createClient;

  @override
  State<_Chapters> createState() => _ChaptersState();
}

// Shared only by this directory and its lookup route. The browser can
// confirm a handoff, never that a chapter has been read.
class _LastOpened extends ValueNotifier<(String, String)?> {
  _LastOpened() : super(null);
  int _request = 0;

  Future<void> open(BuildContext context, MangaDexChapter chapter) async {
    final request = ++_request;
    final opened = await ShioriShare.openWithFeedback(context, chapter.url);
    if (opened && request == _request) value = (chapter.id, chapter.url);
  }

  @override
  void dispose() {
    // A lookup row can disappear before the browser replies. Only closing
    // the whole directory should invalidate its latest handoff.
    _request++;
    super.dispose();
  }
}

class _ChaptersState extends State<_Chapters> {
  MangaDexLanguage? _language;
  bool _descending = false;
  final _last = _LastOpened();

  @override
  void dispose() {
    _last.dispose();
    super.dispose();
  }

  // Retain only the first successful, nonempty page per filter while this
  // edition is open. Checking another translation should not reload it.
  final _firstPages =
      <(MangaDexLanguage, bool), MangaDexPage<MangaDexChapter>>{};

  Future<MangaDexPage<MangaDexChapter>> _load(
    MangaDexClient client,
    MangaDexLanguage language,
    bool descending,
    int offset,
  ) async {
    final key = (language, descending);
    final cached = _firstPages[key];
    if (offset == 0 && cached != null) return cached;
    final page = await client.chapters(
      widget.title.id,
      language: language,
      newestFirst: descending,
      offset: offset,
    );
    if (mounted && offset == 0 && page.items.isNotEmpty) {
      _firstPages[key] = page;
    }
    return page;
  }

  MangaDexLanguage _preferredLanguage() {
    final available = widget.title.languages;
    if (!context.isChinese && available.contains(MangaDexLanguage.english)) {
      return MangaDexLanguage.english;
    }
    if (available.contains(MangaDexLanguage.simplified) &&
        available.contains(MangaDexLanguage.traditional)) {
      return MangaDexLanguage.chinese;
    }
    return MangaDexLanguage.values.where(available.contains).firstOrNull ??
        (context.isChinese
            ? MangaDexLanguage.chinese
            : MangaDexLanguage.english);
  }

  @override
  Widget build(BuildContext context) {
    final language = _language ??= _preferredLanguage();
    final title = widget.title;
    return _Page(
      title: _name(context, title),
      actions: [
        IconButton(
          tooltip: context.tr('在 MangaDex 查看作品', 'View title on MangaDex'),
          onPressed: () => ShioriShare.openWithFeedback(context, title.url),
          icon: const Icon(Icons.open_in_new_rounded),
        ),
      ],
      header: [
        PrismSectionHeader(
          title: context.tr('章节', 'Chapters'),
          icon: Icons.format_list_bulleted_rounded,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NouveauTheaterRoutePill(
                icon: Icons.search_rounded,
                label: context.tr('按话查找', 'Find chapter'),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _ChapterLookup(
                      title: title,
                      last: _last,
                      language: language,
                      createClient: widget.createClient,
                    ),
                  ),
                ),
              ),
              NouveauTheaterRoutePill(
                icon: Icons.swap_vert_rounded,
                label: _descending
                    ? context.tr('倒序', 'Last to first')
                    : context.tr('正序', 'First to last'),
                onTap: () => setState(() => _descending = !_descending),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _languages(
          context,
          language,
          (value) => setState(() => _language = value),
        ),
        const SizedBox(height: 12),
        _sourceNote(context),
      ],
      results: _Results<MangaDexChapter>(
        key: ValueKey((title.id, language, _descending)),
        createClient: widget.createClient,
        load: (client, offset) => _load(client, language, _descending, offset),
        id: (item) => item.id,
        row: (item) => _chapter(
          context,
          item,
          _last,
          showLanguage: language == MangaDexLanguage.chinese,
        ),
        edition: title,
        language: language,
        empty: context.tr(
          '该语言暂无可用章节。试试其他语言或查看原站。',
          'No available chapters in this language. Try another language or check MangaDex.',
        ),
      ),
    );
  }
}

// Keep the full directory mounted so returning restores all loaded pages.
class _ChapterLookup extends StatefulWidget {
  const _ChapterLookup({
    required this.title,
    required this.last,
    required this.language,
    required this.createClient,
  });
  final MangaDexTitle title;
  final MangaDexLanguage language;
  final _LastOpened last;
  final MangaDexClient Function() createClient;

  @override
  State<_ChapterLookup> createState() => _ChapterLookupState();
}

class _ChapterLookupState extends State<_ChapterLookup> {
  final _text = TextEditingController();
  late MangaDexLanguage _language = widget.language;
  String? _number;
  int _search = 0;
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit(String _) {
    if (_number == null && !_invalid) return;
    setState(() {
      _number = null;
      _invalid = false;
    });
  }

  String? _chapterNumber() {
    final input = _text.text.trim();
    // Up to eight characters plus "Ch. " or "第 … 话". Avoid folding a
    // whole page pasted into the search box.
    if (input.length > 12) return null;
    var label = foldTitleText(input);
    if (label.startsWith('第') && (label.endsWith('话') || label.endsWith('話'))) {
      label = label.substring(1, label.length - 1);
    } else if (label.toLowerCase().startsWith('ch.')) {
      label = label.substring(3);
    }
    return MangaDexChapter.parseNumber(label);
  }

  void _submit() {
    FocusScope.of(context).unfocus();
    setState(() {
      _search++;
      _number = _chapterNumber();
      _invalid = _number == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final number = _number;
    final language = _language;
    return _Page(
      title: _name(context, widget.title),
      header: [
        PrismSectionHeader(
          title: context.tr('按话查找', 'Find chapter'),
          icon: Icons.tag_rounded,
        ),
        const SizedBox(height: 12),
        NouveauSearchBar(
          controller: _text,
          hintText: context.tr('话数，如 76.2', 'Chapter, e.g. 76.2'),
          onChanged: _edit,
          onSubmitted: (_) => _submit(),
          leadingAction: const SizedBox(width: 4),
          trailingAction: IconButton.filled(
            tooltip: context.tr('搜索', 'Search'),
            icon: const Icon(Icons.search_rounded),
            onPressed: _submit,
          ),
        ),
        const SizedBox(height: 12),
        _languages(
          context,
          language,
          (value) => setState(() => _language = value),
        ),
        const SizedBox(height: 12),
        if (number == null)
          NouveauNoticeBanner(
            icon: _invalid ? Icons.edit_outlined : Icons.info_outline_rounded,
            message: _invalid
                ? context.tr(
                    '请输入不超过 8 个字符的话数，如 0、76.2 或 12a。',
                    'Enter a chapter number of up to 8 characters, such as 0, 76.2 or 12a.',
                  )
                : context.tr(
                    '在 MangaDex 上按话数查找当前版本。可用的译本会分别列出。',
                    'Look up a chapter in this edition on MangaDex. Each available translation is listed separately.',
                  ),
          )
        else
          _sourceNote(context),
      ],
      results: number == null
          ? null
          : _Results<MangaDexChapter>(
              key: ValueKey((_search, language)),
              createClient: widget.createClient,
              load: (client, offset) => client.chapters(
                widget.title.id,
                language: language,
                chapter: number,
                offset: offset,
              ),
              id: (item) => item.id,
              row: (item) =>
                  _chapter(context, item, widget.last, showLanguage: true),
              edition: widget.title,
              language: language,
              empty: context.tr(
                '没有找到这一话。试试其他语言或返回查看目录。',
                'Chapter not found. Try another language or go back to the directory.',
              ),
            ),
    );
  }
}

Widget _languages(
  BuildContext context,
  MangaDexLanguage language,
  ValueChanged<MangaDexLanguage> change,
) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final value in MangaDexLanguage.values)
      Semantics(
        selected: value == language,
        child: NouveauTheaterRoutePill(
          label: _label(context, value),
          highlighted: value == language,
          onTap: () => change(value),
        ),
      ),
  ],
);

Widget _sourceNote(BuildContext context) => Text(
  context.tr(
    '目录来自 MangaDex。点选章节在原站阅读，进度需手动记录。',
    'Chapters from MangaDex open on the listed site. Update your progress manually.',
  ),
  style: Theme.of(context).textTheme.bodySmall,
);

String _label(BuildContext context, MangaDexLanguage language) =>
    switch (language) {
      MangaDexLanguage.chinese => context.tr('简繁合看', 'Chinese (both)'),
      MangaDexLanguage.simplified => context.tr('简中', 'Simplified Chinese'),
      MangaDexLanguage.traditional => context.tr('繁中', 'Traditional Chinese'),
      MangaDexLanguage.english => context.tr('英文', 'English'),
      MangaDexLanguage.japanese => context.tr('日文', 'Japanese'),
    };

Widget _chapter(
  BuildContext context,
  MangaDexChapter item,
  _LastOpened last, {
  required bool showLanguage,
}) {
  final title = [
    if (item.volume.isNotEmpty)
      context.tr('第 ${item.volume} 卷', 'Vol. ${item.volume}'),
    if (item.number.isNotEmpty)
      context.tr('第 ${item.number} 话', 'Ch. ${item.number}'),
    if (item.title.isNotEmpty) item.title,
  ].join(' · ');
  return ListenableBuilder(
    listenable: last,
    builder: (context, _) {
      final recent = last.value == (item.id, item.url);
      return _ResultRow(
        recent: recent,
        title: title.isEmpty ? context.tr('未命名章节', 'Untitled chapter') : title,
        subtitle: [
          if (recent) context.tr('上次打开', 'Last opened'),
          if (showLanguage) _label(context, item.language),
          item.mangaPlus ? 'MANGA Plus' : 'MangaDex',
          if (item.groups.isNotEmpty) item.groups,
        ].join(' · '),
        trailing: Icons.open_in_new_rounded,
        onTap: () => last.open(context, item),
      );
    },
  );
}

// Edition names often share a long prefix. Keep the suffix and the
// translation credits visible at narrow widths and larger text sizes.
class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.leading,
    this.recent = false,
  });

  final String title, subtitle;
  final bool recent;
  final Widget? leading;
  final IconData trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PrismPress(
      onTap: onTap,
      child: Container(
        decoration: recent
            ? BoxDecoration(
                color: context.nouveau.accentFill,
                borderRadius: BorderRadius.circular(14),
              )
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.bodyLarge),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(trailing, size: 20, color: theme.colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.header,
    required this.results,
    this.actions = const [],
  });

  final String title;
  final List<Widget> header, actions;
  final Widget? results;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Tooltip(
        message: title,
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      actions: actions,
      scrolledUnderElevation: 0,
    ),
    body: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: header,
                    ),
                  ),
                ),
                ?results,
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Each submitted title, language or sort order owns one cancellable feed.
/// Changing its key removes stale results and discards unfinished requests.
class _Results<T> extends StatefulWidget {
  const _Results({
    required super.key,
    required this.createClient,
    required this.load,
    required this.id,
    required this.row,
    required this.empty,
    this.edition,
    this.language,
  });

  final MangaDexClient Function() createClient;
  final Future<MangaDexPage<T>> Function(MangaDexClient, int offset) load;
  final String Function(T) id;
  final Widget Function(T) row;
  final String empty;
  final MangaDexTitle? edition;
  final MangaDexLanguage? language;

  @override
  State<_Results<T>> createState() => _ResultsState<T>();
}

class _ResultsState<T> extends State<_Results<T>> {
  late final _client = widget.createClient();
  final _items = <T>[];
  final _seen = <String>{};
  int? _next = 0;
  bool _loading = false;
  MangaDexIssue? _error;
  Timer? _wake;
  DateTime? _retryAt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _wake?.cancel();
    _client.close();
    super.dispose();
  }

  // Wake the button once, without a per-second list rebuild or an automatic
  // request. Another screen may have extended the shared limit in the meantime.
  void _checkLimit() {
    final window = _client.retryWindow;
    _retryAt = window?.until;
    if (window != null) {
      _wake = Timer(window.delay, () => setState(_checkLimit));
    }
  }

  Future<void> _load() async {
    final offset = _next;
    if (offset == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.load(_client, offset);
      if (!mounted) return;
      _items.addAll(page.items.where((item) => _seen.add(widget.id(item))));
      _next = page.nextOffset;
    } on MangaDexFailure catch (error) {
      _error = error.issue;
      if (mounted && error.issue == MangaDexIssue.limited) _checkLimit();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _footer(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(),
      );
    }
    if (_retryAt case final until?) {
      // Include the day across midnight. Round up so a fractional second
      // never tells the reader to try before the limit has actually expired.
      final time = DateFormat.Md(Localizations.localeOf(context).languageCode)
          .add_Hms()
          .format(until.toLocal().add(const Duration(microseconds: 999999)));
      return NouveauNoticeBanner(
        message: context.tr(
          'MangaDex 请求过多，请在 $time 后重试。',
          'MangaDex rate limit reached. Try again after $time.',
        ),
      );
    }
    if (_error != null) {
      return NouveauNoticeBanner(
        message: _error == MangaDexIssue.limited
            ? context.tr('现在可以重试 MangaDex 了。', 'You can try MangaDex again.')
            : context.tr(
                '无法加载 MangaDex，请检查网络后重试。',
                'Could not load MangaDex. Check your connection.',
              ),
        actionLabel: context.tr('重试', 'Retry'),
        onTap: _load,
      );
    }
    if (_next != null) {
      return Column(
        children: [
          if (_items.isEmpty)
            NouveauNoticeBanner(
              message: context.tr(
                '当前页没有可用条目，请试试下一页。',
                'No available matches on this page. Try the next one.',
              ),
            ),
          TextButton.icon(
            icon: const Icon(Icons.expand_more_rounded),
            label: Text(context.tr('加载更多', 'Load more')),
            onPressed: _load,
          ),
        ],
      );
    }
    if (_items.isNotEmpty) return const SizedBox.shrink();
    final notice = NouveauNoticeBanner(message: widget.empty);
    final url = widget.edition?.japaneseVolumesUrl;
    final publisher = switch (widget.language) {
      MangaDexLanguage.chinese ||
      MangaDexLanguage.simplified => widget.edition?.simplifiedPublisher,
      MangaDexLanguage.japanese => widget.edition?.japanesePublisher,
      MangaDexLanguage.english => widget.edition?.englishPublisher,
      _ => null,
    };
    if (url == null && publisher == null) return notice;
    return Column(
      children: [
        notice,
        if (publisher != null)
          _ResultRow(
            title: publisher.name,
            subtitle: switch (widget.language) {
              MangaDexLanguage.chinese ||
              MangaDexLanguage.simplified => context.tr(
                '查看简中作品页，可读章节与地区限制以原站为准',
                'View the Simplified Chinese edition. Available chapters vary by region.',
              ),
              MangaDexLanguage.japanese => context.tr(
                '查看日文版作品页，可读章节与地区限制以原站为准',
                'View the Japanese edition. Available chapters vary by region.',
              ),
              _ => context.tr(
                '查看英文版作品页，分卷、章节与地区限制以原站为准',
                'View the English edition. Volumes and chapters vary by region.',
              ),
            },
            trailing: Icons.open_in_new_rounded,
            onTap: () => ShioriShare.openWithFeedback(context, publisher.url),
          ),
        if (url != null)
          _ResultRow(
            title: 'BOOK☆WALKER',
            subtitle: context.tr(
              '在日本店查看本系列的分卷与试读信息',
              'View volumes and preview details in the Japanese store',
            ),
            trailing: Icons.open_in_new_rounded,
            onTap: () => ShioriShare.openWithFeedback(context, url),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => SliverMainAxisGroup(
    slivers: [
      SliverList.separated(
        itemCount: _items.length,
        itemBuilder: (_, index) => widget.row(_items[index]),
        separatorBuilder: (_, _) => const Divider(height: 1),
      ),
      SliverToBoxAdapter(child: _footer(context)),
    ],
  );
}
