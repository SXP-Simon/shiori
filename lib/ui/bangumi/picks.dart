import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_discovery.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BgmPicksPage extends StatelessWidget {
  const BgmPicksPage({super.key, required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) => BgmScaffold(
    title: context.tr('为我推荐', 'For you'),
    child: ListenableBuilder(
      listenable: app.bangumi,
      builder: (context, _) => _Picks(
        key: ValueKey(app.bangumi.epoch),
        app: app,
        entries: app.bangumi.entriesFor(2),
      ),
    ),
  );
}

class _Picks extends StatefulWidget {
  const _Picks({super.key, required this.app, required this.entries});
  final AppController app;
  final List<BangumiEntry> entries;
  @override
  State<_Picks> createState() => _PicksState();
}

class _PicksState extends State<_Picks> {
  AppController get app => widget.app;
  late final _titles = BgmTitleLookup((index) {
    if (mounted && app.catalog.index == index) setState(() {});
  });
  bool showPrivate = false;
  bool get privateAllowed => app.bangumi.viewer == null || showPrivate;
  List<BangumiEntry> _eligibleSeeds() =>
      discoverySeeds(widget.entries, includePrivate: privateAllowed);
  late List<BangumiEntry> candidates = _eligibleSeeds();
  late final selected = candidates.take(3).map((e) => e.subjectId).toSet();
  String query = '';
  Future<BangumiPicks>? pending;
  void _toggle(int id) {
    setState(() {
      if (!selected.remove(id) && selected.length < 3) selected.add(id);
      pending = null;
    });
  }

  void _search() {
    setState(() {
      query = '';
      pending = discoveryPicks(
        app.catalog,
        widget.entries,
        Set.of(selected),
        includePrivate: privateAllowed,
      );
    });
  }

  @override
  void didUpdateWidget(_Picks old) {
    super.didUpdateWidget(old);
    candidates = _eligibleSeeds();
    final valid = candidates.map((e) => e.subjectId).toSet();
    if (!valid.containsAll(selected)) {
      selected.retainAll(valid);
      pending = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final seeds = candidates;
    final chosen = seeds.where((e) => selected.contains(e.subjectId)).toList();
    final fallback = _titles.fallback(app.catalog.index, query);
    final matches = seeds
        .where(
          (e) =>
              bgmMatchesTitle(app, e.subject, query) ||
              fallback?.call(e.subjectId) == true,
        )
        .toList();
    final colors = Theme.of(context).colorScheme;
    final offset = bgmInset(context);
    Widget block(Widget child) => SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: offset),
      sliver: SliverToBoxAdapter(child: child),
    );
    return CustomScrollView(
      slivers: [
        if (app.bangumi.viewer != null &&
            widget.entries.any((v) => v.isPrivate))
          block(
            SwitchListTile.adaptive(
              title: Text(
                context.tr('本次显示私密收藏', 'Show private titles this time'),
              ),
              subtitle: Text(
                context.tr(
                  '勾选作品后，点「获取推荐」才会查询它们。',
                  'Only titles you select are used when you tap Find recommendations.',
                ),
              ),
              contentPadding: EdgeInsets.zero,
              value: showPrivate,
              onChanged: (v) => setState(() {
                showPrivate = v;
                candidates = _eligibleSeeds();
                selected.retainAll(candidates.map((e) => e.subjectId).toSet());
                pending = null;
              }),
            ),
          ),
        if (seeds.isEmpty)
          block(
            BgmMessage(
              context.tr(
                '收藏一部在看或看过的动画，再来找相似作品。低于 6 分的作品不会用于推荐。',
                'Start with a show you’re watching or have finished. Ratings below 6 are excluded.',
              ),
              action: context.tr('探索', 'Explore'),
              retry: () => openBangumiSearch(context, app, focus: false),
            ),
          )
        else ...[
          block(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BgmLabel(
                  context.tr('从喜欢的作品出发', 'Start with favorites'),
                  icon: Icons.local_florist_outlined,
                  count: chosen.length,
                ),
                Text(
                  context.tr(
                    '选择 1–3 部动画。点「获取推荐」后，Shiori 会按作品编号或标签向 Bangumi 查询公开推荐，在本机排序。',
                    'Pick up to three titles. Only their public recommendations or tags are requested from Bangumi. Ranking and filtering happen on this device.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final entry in chosen)
                      InputChip(
                        label: Text(
                          bgmTitle(app, entry.subject),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted: () => _toggle(entry.subjectId),
                        selected: true,
                        showCheckmark: false,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      onPressed: selected.isEmpty
                          ? null
                          : pending == null
                          ? _search
                          : () => setState(() => pending = null),
                      icon: Icon(
                        pending == null
                            ? Icons.auto_awesome_rounded
                            : Icons.edit_outlined,
                        size: 18,
                      ),
                      label: Text(
                        pending == null
                            ? context.tr('获取推荐', 'Find recommendations')
                            : context.tr('重新选择', 'Choose again'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
          if (pending == null) ...[
            block(
              TextField(
                decoration: InputDecoration(
                  hintText: context.tr(
                    '搜索在看和看过的动画',
                    'Search watching & completed',
                  ),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (text) =>
                    setState(() => query = text.trim().toLowerCase()),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(offset, 8, offset, 0),
              sliver: SliverList.builder(
                itemCount: matches.length,
                itemBuilder: (context, i) {
                  final entry = matches[i];
                  final checked = selected.contains(entry.subjectId);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: checked || selected.length < 3,
                    selected: checked,
                    leading: BgmFace(
                      url: entry.subject.coverUrl,
                      size: 37,
                      poster: true,
                    ),
                    title: Text(
                      bgmTitle(app, entry.subject),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        bangumiStatusLabel(context, entry.status),
                        if (entry.rate > 0) '★ ${entry.rate}',
                      ].join(' · '),
                    ),
                    trailing: Icon(
                      checked
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                    ),
                    onTap: () => _toggle(entry.subjectId),
                  );
                },
              ),
            ),
            if (matches.isEmpty)
              block(
                _titles.loading(context) ??
                    BgmMessage(context.tr('没有匹配的收藏', 'No matching titles')),
              ),
          ] else
            FutureBuilder<BangumiPicks>(
              future: pending,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return block(const NouveauParagraphSkeleton());
                }
                final data = snapshot.data;
                if (data == null ||
                    (data.items.isEmpty && data.unavailable > 0)) {
                  return block(
                    BgmMessage(
                      context.tr(
                        '暂时无法获取公开推荐',
                        'Could not load public recommendations.',
                      ),
                      retry: _search,
                    ),
                  );
                }
                final items = data.items
                    .where((v) => app.bangumi.entry(v.subject.id) == null)
                    .toList();
                return SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: offset),
                  sliver: SliverList.list(
                    children: [
                      if (data.unavailable > 0)
                        BgmMessage(
                          context.tr(
                            '部分作品未能获取推荐',
                            'Some recommendations could not be loaded.',
                          ),
                          retry: _search,
                        ),
                      if (items.isEmpty)
                        BgmMessage(
                          context.tr(
                            '暂时没有新作品，换几部试试',
                            'No new titles. Try a different selection.',
                          ),
                        )
                      else
                        BgmLabel(
                          context.tr('你可能喜欢', 'You might like'),
                          count: items.length,
                          icon: Icons.auto_awesome_rounded,
                        ),
                      for (final item in items)
                        _Suggestion(app: app, item: item),
                    ],
                  ),
                );
              },
            ),
        ],
        SliverToBoxAdapter(
          child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 56),
        ),
      ],
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({required this.app, required this.item});
  final AppController app;
  final BangumiPick item;
  @override
  Widget build(BuildContext context) {
    final s = item.subject;
    final scheme = Theme.of(context).colorScheme;
    final why = [
      for (final r in item.reasons)
        r.tag.isEmpty
            ? bgmTitle(app, r.from)
            : '${bgmTitle(app, r.from)} · #${r.tag}',
    ].join(context.tr('、', ', '));
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openBgmSubject(context, app, s),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BgmFace(url: s.coverUrl, poster: true, size: 72),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bgmTitle(app, s),
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (s.score > 0 || s.year > 0 || s.platform.isNotEmpty)
                      Text(
                        [
                          if (s.score > 0) '★ ${s.score.toStringAsFixed(1)}',
                          if (s.year > 0) '${s.year}',
                          if (s.platform.isNotEmpty) s.platform,
                        ].join('   ·   '),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      context.tr('来自 $why', 'Based on $why'),
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
