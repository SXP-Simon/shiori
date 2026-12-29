import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/narou_client.dart';
import 'package:shiori/data/reading/narou_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Public all-ages Shōsetsuka ni Narō lookup and episode jumper.
/// Only opened after the user picks this destination in [BookFinderButton].
class NarouScreen extends StatefulWidget {
  const NarouScreen({
    super.key,
    required this.title,
    this.initialNcode,
    this.client,
    this.history,
    this.open = ShioriShare.openWithFeedback,
  });

  final ReadingTitle title;
  final String? initialNcode;
  final NarouClient? client;
  final NarouHistory? history;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<NarouScreen> createState() => _NarouScreenState();
}

mixin _NarouRetryWindow<T extends StatefulWidget> on State<T> {
  DateTime? _retryAt;
  Timer? _wake;

  void _checkLimit(NarouClient client) {
    _wake?.cancel();
    final window = client.retryWindow;
    _retryAt = window?.until;
    if (window != null) {
      _wake = Timer(window.delay, () {
        if (mounted) setState(() => _checkLimit(client));
      });
    }
  }

  @override
  void dispose() {
    _wake?.cancel();
    super.dispose();
  }
}

class _NarouScreenState extends State<NarouScreen> with _NarouRetryWindow {
  static final _sharedClient = NarouClient();

  NarouClient get _client => widget.client ?? _sharedClient;
  NarouHistory get _history => widget.history ?? NarouHistory.instance;
  late final TextEditingController _query;
  final _focus = FocusNode();

  NarouSearchResult? _result;
  String? _searchedQuery;
  Future<NarouSearchResult>? _request;
  Object? _error;
  bool _opening = false;
  int _generation = 0;

  List<String> get _names =>
      {widget.title.name, ...widget.title.names}.toList();

  @override
  void initState() {
    super.initState();
    final ncode =
        NarouClient.normalizeNcode(widget.initialNcode) ??
        NarouClient.extractNcodeFromUrl(widget.title.edition?.url);
    _query = TextEditingController(text: ncode ?? widget.title.name);
    if (_query.text.trim().isNotEmpty) {
      _search();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search({bool refresh = false, String? overrideQuery}) async {
    final target = (overrideQuery ?? _query.text).trim();
    if (target.isEmpty) {
      setState(() {
        _result = null;
        _searchedQuery = '';
        _error = null;
        _request = null;
      });
      return;
    }
    final generation = ++_generation;
    final future = _client.search(target, refresh: refresh);
    setState(() {
      _searchedQuery = target;
      _request = future;
      _error = null;
    });
    try {
      final result = await future;
      if (!mounted || generation != _generation) return;
      _result = result;
      _checkLimit(_client);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      _error = error;
      if (error == NarouFailure.limited) _checkLimit(_client);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _request = null);
      }
    }
  }

  Future<void> _otherTitle() async {
    _focus.unfocus();
    final choice = await showReadingTitlePicker(
      context,
      names: _names,
      selected: _query.text,
    );
    if (!mounted || choice == null) return;
    _query.text = choice;
    await _search(overrideQuery: choice);
  }

  Future<void> _clearHistory() async {
    _focus.unfocus();
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('清空阅读跳转记录？', 'Clear episode history?'),
      message: context.tr(
        '仅清除本机小説家になろう的上次打开话数记录，不影响其他来源或书签。',
        'This removes saved last-opened episodes for Shōsetsuka ni Narō on this device only.',
      ),
      cancelLabel: context.tr('取消', 'Cancel'),
      confirmLabel: context.tr('清空', 'Clear'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final ok = await _history.clear();
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (ok) {
      showSuccessToast(
        context,
        context.tr('已清空跳转记录。', 'Episode history cleared.'),
      );
    } else {
      showErrorToast(
        context,
        context.tr('未能清空跳转记录。', 'Could not clear episode history.'),
      );
    }
  }

  Future<void> _openWork(NarouWork work) async {
    if (_opening) return;
    _opening = true;
    _focus.unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _NarouWorkScreen(
            work: work,
            history: _history,
            open: widget.open,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _request != null;
    final works = _result?.works ?? const <NarouWork>[];
    final searched = (_searchedQuery ?? '').isNotEmpty;
    final canSearch = !busy && _retryAt == null;
    return NouveauPage.settings(
      appBar: NouveauAppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(context.tr('小説家になろう', 'Shōsetsuka ni Narō')),
        ),
        actions: [
          NouveauIconButton(
            tooltip: context.tr('清空跳转记录', 'Clear episode history'),
            icon: const Icon(Icons.history_toggle_off_rounded),
            onPressed: _clearHistory,
          ),
          NouveauIconButton(
            tooltip: context.tr('刷新结果', 'Refresh results'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: canSearch ? () => _search(refresh: true) : null,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          primary: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            NouveauSearchBar(
              controller: _query,
              focusNode: _focus,
              hintText: context.tr('作品标题、作者或 N 码', 'Title, author, or N-code'),
              onSubmitted: (_) {
                _focus.unfocus();
                if (_retryAt == null) _search();
              },
              trailingAction: _names.length > 1
                  ? NouveauIconButton(
                      onPressed: _otherTitle,
                      tooltip: context.tr('其他书名', 'Other titles'),
                      icon: const Icon(Icons.translate_rounded),
                    )
                  : null,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NouveauButton(
                  icon: const Icon(Icons.search_rounded),
                  label: Text(context.tr('搜索', 'Search')),
                  onPressed: canSearch ? () => _search() : null,
                ),
                Text(
                  context.tr(
                    '仅查询全年龄公开接口，支持直接输入 N 码。',
                    'Uses the public all-ages API only. Direct N-code lookup supported.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.nouveau.scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (busy) ...[
              NouveauProgressBar(
                semanticsLabel: context.tr('正在查询公开接口', 'Searching Narō'),
              ),
              const SizedBox(height: 16),
            ],
            if (_error != null) ...[
              NouveauNoticeBanner(
                message: _retryAt != null
                    ? _waitMessage(context, _retryAt!)
                    : _failureMessage(context, _error!),
                icon: Icons.error_outline_rounded,
                onTap: _retryAt == null ? () => _search(refresh: true) : null,
                actionLabel: _retryAt == null
                    ? context.tr('重试', 'Retry')
                    : null,
              ),
              const SizedBox(height: 16),
            ],
            if (works.isNotEmpty) ...[
              PrismSectionHeader(
                title: context.tr('匹配作品', 'Matching works'),
                badge: '${works.length}',
                icon: Icons.menu_book_outlined,
              ),
              const SizedBox(height: 8),
              for (final work in works) ...[
                _NarouWorkCard(work: work, onOpen: () => _openWork(work)),
                const SizedBox(height: 12),
              ],
            ] else if (!busy && _error == null)
              NouveauCrestEmptyState(
                crestSize: 56,
                horizontalPadding: 8,
                bottomPadding: 16,
                title: searched
                    ? context.tr('未找到匹配作品', 'No matching works')
                    : context.tr('搜索小説家になろう', 'Search Shōsetsuka ni Narō'),
                subtitle: context.tr(
                  '试试日文原名、作者名，或输入类似 n9669bk 的 N 码。成人区（R18）不在查询范围内。',
                  'Try the Japanese title, author, or an N-code like n9669bk. Adult (R18) listings are excluded.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NarouWorkCard extends StatelessWidget {
  const _NarouWorkCard({required this.work, required this.onOpen});

  final NarouWork work;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final subColor = context.nouveau.scheme.onSurfaceVariant;
    final meta = [
      if (work.writer.isNotEmpty) work.writer,
      if (!work.isShortStory)
        context.tr('共 ${work.totalEpisodes} 话', '${work.totalEpisodes} ep.'),
      if (work.lastUp.isNotEmpty)
        context.tr('更新 ${work.lastUp}', 'Updated ${work.lastUp}'),
    ].join(' · ');
    return NouveauCard(
      padding: const EdgeInsets.all(14),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(work.title, style: text.titleMedium),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(meta, style: text.bodySmall?.copyWith(color: subColor)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              NouveauChip(
                size: NouveauControlSize.inline,
                label: Text(_statusLabel(context, work)),
              ),
              NouveauChip(
                size: NouveauControlSize.inline,
                label: Text(work.ncode.toUpperCase()),
              ),
              if (work.isR15)
                const NouveauChip(
                  size: NouveauControlSize.inline,
                  label: Text('R15'),
                ),
            ],
          ),
          if (work.story.isNotEmpty) ...[
            const SizedBox(height: 10),
            NouveauExpandableText(text: work.story, collapsedMaxLines: 3),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: NouveauButton(
              variant: NouveauButtonVariant.tonal,
              icon: const Icon(Icons.chevron_right_rounded),
              label: Text(
                work.isShortStory
                    ? context.tr('打开短篇', 'Open short story')
                    : context.tr('选择话数', 'Jump to episode'),
              ),
              onPressed: onOpen,
            ),
          ),
        ],
      ),
    );
  }
}

class _NarouWorkScreen extends StatefulWidget {
  const _NarouWorkScreen({
    required this.work,
    required this.history,
    required this.open,
  });

  final NarouWork work;
  final NarouHistory history;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<_NarouWorkScreen> createState() => _NarouWorkScreenState();
}

class _NarouWorkScreenState extends State<_NarouWorkScreen> {
  final _episodeController = TextEditingController(text: '1');
  int? _last;
  bool _opening = false;

  NarouWork get _work => widget.work;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final last = await widget.history.lastFor(
      _work.ncode,
      maxEpisodes: _work.isShortStory ? 0 : _work.totalEpisodes,
    );
    if (!mounted) return;
    setState(() {
      _last = last;
      if (!_work.isShortStory && last != null && _work.canOpenEpisode(last)) {
        _episodeController.text = '$last';
      }
    });
  }

  @override
  void dispose() {
    _episodeController.dispose();
    super.dispose();
  }

  int? get _parsedEpisode {
    final raw = _episodeController.text.trim();
    if (raw.isEmpty) return null;
    final value = int.tryParse(raw);
    if (value == null || !_work.canOpenEpisode(value)) return null;
    return value;
  }

  void _setEpisode(int value) {
    final max = _work.totalEpisodes;
    if (max < 1) return;
    final clamped = value.clamp(1, max);
    setState(() {
      _episodeController.text = '$clamped';
    });
  }

  Future<void> _launch(int episode, Uri uri) async {
    if (_opening) return;
    _opening = true;
    try {
      final result = await widget.history.remember(
        _work.ncode,
        episode,
        widget.open(context, uri.toString()),
      );
      if (!mounted) return;
      if (result == NarouRecordResult.saved) {
        setState(() => _last = episode);
      } else if (result == NarouRecordResult.failed &&
          ModalRoute.isCurrentOf(context) != false) {
        showErrorToast(
          context,
          context.tr(
            '已打开页面，但未能保存跳转记录。',
            'Opened page, but could not save the history entry.',
          ),
        );
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _forget() async {
    final ok = await widget.history.clear(ncode: _work.ncode);
    if (!mounted) return;
    if (ok) setState(() => _last = null);
    if (ModalRoute.isCurrentOf(context) == false) return;
    if (ok) {
      showSuccessToast(
        context,
        context.tr('已清除此书记录。', 'Work history cleared.'),
      );
    } else {
      showErrorToast(
        context,
        context.tr('未能清除此书记录。', 'Could not clear work history.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final subColor = context.nouveau.scheme.onSurfaceVariant;
    final max = _work.totalEpisodes;
    final current = _parsedEpisode;
    final hasInvalidInput =
        !_work.isShortStory &&
        max > 0 &&
        _episodeController.text.trim().isNotEmpty &&
        current == null;
    final last = _last;
    return NouveauPage.settings(
      appBar: NouveauAppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(context.tr('连载进度与跳话', 'Progress & episodes')),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          primary: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            Text(_work.title, style: text.titleLarge),
            const SizedBox(height: 6),
            Text(
              [
                if (_work.writer.isNotEmpty) _work.writer,
                _work.ncode.toUpperCase(),
                if (_work.firstUp.isNotEmpty)
                  context.tr('首发 ${_work.firstUp}', 'First ${_work.firstUp}'),
                if (_work.lastUp.isNotEmpty)
                  context.tr('最新 ${_work.lastUp}', 'Latest ${_work.lastUp}'),
              ].join(' · '),
              style: text.bodySmall?.copyWith(color: subColor),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                NouveauChip(
                  size: NouveauControlSize.inline,
                  label: Text(_statusLabel(context, _work)),
                ),
                if (!_work.isShortStory)
                  NouveauChip(
                    size: NouveauControlSize.inline,
                    label: Text(context.tr('共 $max 话', '$max episodes')),
                  ),
                if (_work.isR15)
                  const NouveauChip(
                    size: NouveauControlSize.inline,
                    label: Text('R15'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (!_work.isShortStory &&
                last != null &&
                _work.canOpenEpisode(last)) ...[
              NouveauCard(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    NouveauButton(
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        context.tr('继续打开第 $last 话', 'Resume episode $last'),
                      ),
                      onPressed: () => _launch(last, _work.episodeUrl(last)),
                    ),
                    NouveauIconButton(
                      tooltip: context.tr('清除此书记录', 'Forget this work'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: _forget,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_work.isShortStory || max < 1)
              NouveauCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _work.isShortStory
                          ? context.tr(
                              '短篇作品，直接打开作品正文页。',
                              'Short story — opens the work page directly.',
                            )
                          : context.tr(
                              '暂未列出话数，可直接打开作品主页。',
                              'No episode count listed. Open the work page directly.',
                            ),
                      style: text.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    NouveauButton(
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(context.tr('打开作品页面', 'Open work page')),
                      onPressed: () => _launch(0, _work.workUrl),
                    ),
                  ],
                ),
              )
            else
              NouveauCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          context.tr('直达指定话数', 'Jump to episode'),
                          style: text.labelLarge,
                        ),
                        Text('1–$max', style: text.labelMedium),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        NouveauIconButton(
                          tooltip: context.tr('上一话', 'Previous episode'),
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                          onPressed: (current ?? 2) > 1
                              ? () => _setEpisode((current ?? 2) - 1)
                              : null,
                        ),
                        Expanded(
                          child: NouveauPillFieldSurface(
                            height:
                                (MediaQuery.textScalerOf(context).scale(16) *
                                            1.6 +
                                        16)
                                    .clamp(44.0, 130.0),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Center(
                              child: Semantics(
                                label: context.tr('话数', 'Episode number'),
                                child: NouveauTextField(
                                  controller: _episodeController,
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  textAlignVertical: TextAlignVertical.center,
                                  textInputAction: TextInputAction.go,
                                  variant: NouveauFieldStyle.embedded,
                                  size: NouveauControlSize.compact,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    LengthLimitingTextInputFormatter(6),
                                  ],
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (_) {
                                    final ep = _parsedEpisode;
                                    if (ep != null) {
                                      _launch(ep, _work.episodeUrl(ep));
                                    }
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                        NouveauIconButton(
                          tooltip: context.tr('下一话', 'Next episode'),
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          onPressed: (current ?? 0) < max
                              ? () => _setEpisode((current ?? 0) + 1)
                              : null,
                        ),
                      ],
                    ),
                    if (hasInvalidInput) ...[
                      const SizedBox(height: 6),
                      NouveauFormMessage.error(
                        context.tr(
                          '请输入 1 到 $max 之间的整数。',
                          'Enter a whole number from 1 to $max.',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        NouveauChip.action(
                          label: Text(context.tr('第 1 话', 'Ep 1')),
                          onPressed: () => _setEpisode(1),
                        ),
                        NouveauChip.action(
                          label: Text(context.tr('上一话', 'Prev')),
                          onPressed: (current ?? 2) > 1
                              ? () => _setEpisode((current ?? 2) - 1)
                              : null,
                        ),
                        NouveauChip.action(
                          label: Text(context.tr('下一话', 'Next')),
                          onPressed: (current ?? 0) < max
                              ? () => _setEpisode((current ?? 0) + 1)
                              : null,
                        ),
                        NouveauChip.action(
                          label: Text(
                            context.tr('最新话 ($max)', 'Latest ($max)'),
                          ),
                          onPressed: () => _setEpisode(max),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    NouveauButton(
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(
                        current == null
                            ? context.tr('打开指定话数', 'Open episode')
                            : context.tr(
                                '打开第 $current 话',
                                'Open episode $current',
                              ),
                      ),
                      onPressed: current == null
                          ? null
                          : () => _launch(current, _work.episodeUrl(current)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            NouveauButton(
              variant: NouveauButtonVariant.outlined,
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(
                context.tr('在浏览器打开作品主页', 'Open work page in browser'),
              ),
              onPressed: () => widget.open(context, _work.workUrl.toString()),
            ),
            if (_work.story.isNotEmpty) ...[
              const SizedBox(height: 18),
              PrismSectionHeader(
                title: context.tr('简介', 'Synopsis'),
                icon: Icons.subject_rounded,
              ),
              const SizedBox(height: 8),
              NouveauExpandableText(
                text: _work.story,
                collapsedMaxLines: 6,
                initiallyExpanded: true,
              ),
            ],
            const SizedBox(height: 12),
            Text(
              context.tr(
                '链接仅由已校验的 N 码与整数话数拼装，不跳转简介内的任意链接。上次打开记录仅存本机，不代表阅读进度同步。',
                'Links are constructed only from the validated N-code and episode number. Saved locally; does not sync reading progress.',
              ),
              style: text.bodySmall?.copyWith(color: subColor),
            ),
          ],
        ),
      ),
    );
  }
}

String _statusLabel(BuildContext context, NarouWork work) {
  if (work.isShortStory) return context.tr('短篇', 'Short story');
  if (work.isLongStop) return context.tr('长期停更', 'Long hiatus');
  if (work.isCompleted) return context.tr('已完结', 'Completed');
  return context.tr('连载中', 'Ongoing');
}

String _waitMessage(BuildContext context, DateTime until) {
  final time = DateFormat.Md(
    Localizations.localeOf(context).languageCode,
  ).add_Hms().format(until.toLocal().add(const Duration(microseconds: 999999)));
  return context.tr(
    '小説家になろう请求较多，请在 $time 后重试。',
    'Rate limit reached. Try again after $time.',
  );
}

String _failureMessage(BuildContext context, Object error) => switch (error) {
  NarouFailure.limited => context.tr('现在可以重试了。', 'You can try again now.'),
  NarouFailure.invalidResponse => context.tr(
    '无法读取小説家になろう返回的数据。',
    'Could not read the response from Shōsetsuka ni Narō.',
  ),
  _ => context.tr(
    '暂时连不上小説家になろう，请检查网络。',
    'Could not reach Shōsetsuka ni Narō. Check your connection.',
  ),
};
