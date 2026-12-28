import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/revisions.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BgmInfo extends StatelessWidget {
  const BgmInfo({super.key, required this.fields, required this.history});
  final BgmRevisionsButton history;
  final Map<String, String> fields;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (fields.isEmpty) {
      return Align(alignment: AlignmentDirectional.centerStart, child: history);
    }
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(context.tr('更多资料', 'More details')),
        leading: const Icon(Icons.list_alt_rounded),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          Align(alignment: AlignmentDirectional.centerStart, child: history),
          for (final e in fields.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
                      e.key,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(flex: 5, child: SelectableText(e.value)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String bgmCreditsLabel(BuildContext context, bool characters) => characters
    ? context.tr('角色与配音', 'Characters & voices')
    : context.tr('制作人员', 'Staff');

class BgmCreditsPage extends StatelessWidget {
  const BgmCreditsPage({
    super.key,
    required this.controller,
    required this.subjectId,
    required this.characters,
    this.initial,
  });

  final AppController controller;
  final int subjectId;
  final bool characters;
  final List<BangumiPerson>? initial;

  @override
  Widget build(BuildContext context) {
    final label = bgmCreditsLabel(context, characters);
    final section = characters ? 'characters' : 'persons';
    Widget frame(Widget child, {String? name}) => BgmScaffold(
      title: name == null ? label : '$label · $name',
      url: 'https://bgm.tv/subject/$subjectId/$section',
      child: child,
    );
    Widget roster(List<BangumiPerson> items) => items.isEmpty
        ? ListView(
            children: [
              NouveauCrestEmptyState(
                title: characters
                    ? context.tr('暂无角色', 'No characters')
                    : context.tr('暂无制作人员', 'No staff credits'),
              ),
            ],
          )
        : BgmCreditsList(
            controller: controller,
            characters: characters,
            items: items,
          );
    if (initial case final items?) return frame(roster(items));

    // A shared section link skips the detail page. Check the public subject
    // first, without loading episodes or touching the viewer's collection.
    final client = controller.bangumi.client;
    return BgmRead<BangumiSubject>(
      identity: (client, subjectId),
      load: () => client.subject(subjectId),
      placeholder: frame(const NouveauParagraphSkeleton()),
      onError: (error, retry) => frame(
        ListView(
          padding: bgmPadding(context),
          children: [BgmMessage(bgmError(context, error), retry: retry)],
        ),
      ),
      builder: (subject) => frame(
        BgmRead<List<BangumiPerson>>(
          identity: (client, subjectId, characters),
          load: () => characters
              ? client.characters(subjectId)
              : client.persons(subjectId),
          builder: roster,
        ),
        name: bgmTitle(controller, subject),
      ),
    );
  }
}

/// The full credits are already loaded for the subject preview. Filter those
/// rows locally, retaining the role and ID of each appearance.
class BgmCreditsList extends StatefulWidget {
  const BgmCreditsList({
    super.key,
    required this.controller,
    required this.characters,
    required this.items,
  });

  final AppController controller;
  final bool characters;
  final List<BangumiPerson> items;

  @override
  State<BgmCreditsList> createState() => _BgmCreditsListState();
}

class _BgmCreditsListState extends State<BgmCreditsList> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    bool named(BangumiPerson person) =>
        person.name.toLowerCase().contains(query) ||
        person.nameCn.toLowerCase().contains(query);
    final items = query.isEmpty
        ? widget.items
        : [
            for (final person in widget.items)
              if (named(person) ||
                  person.relation.toLowerCase().contains(query) ||
                  person.actors.any(named))
                person,
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: bgmPadding(context, top: 4, bottom: 6),
          child: NouveauSearchBar(
            controller: _search,
            onChanged: (_) => setState(() {}),
            hintText: widget.characters
                ? context.tr('搜索角色或声优', 'Search characters or voices')
                : context.tr('搜索姓名或职务，如原作', 'Search names or roles'),
          ),
        ),
        Expanded(
          child: CustomScrollView(
            key: ValueKey(query),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: NouveauCrestEmptyState(
                    title: context.tr('没有匹配的人员', 'No matching credits'),
                  ),
                )
              else
                BgmPeopleList(controller: widget.controller, items: items),
              const SliverToBoxAdapter(child: SizedBox(height: 48)),
            ],
          ),
        ),
      ],
    );
  }
}

class BgmPeopleList extends StatelessWidget {
  const BgmPeopleList({
    super.key,
    required this.controller,
    required this.items,
  });
  final AppController controller;
  final List<BangumiPerson> items;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: bgmPadding(context, bottom: 0, top: 8),
    sliver: SliverList.builder(
      itemCount: items.length,
      itemBuilder: (_, i) =>
          BgmPersonRow(controller: controller, person: items[i]),
    ),
  );
}

class BgmPersonRow extends StatelessWidget {
  const BgmPersonRow({
    super.key,
    required this.controller,
    required this.person,
  });
  final AppController controller;
  final BangumiPerson person;
  @override
  Widget build(BuildContext context) {
    final meta = {
      if (person.name != person.title) person.name,
      person.relation,
      person.subjectTitle,
      if (person.career.isNotEmpty) person.career.join(' · '),
    }.where((s) => s.isNotEmpty).join(' · ');
    return Column(
      children: [
        ListTile(
          leading: BgmFace(
            url: person.imageUrl,
            character: person.isCharacter,
            name: person.title,
            size: 46,
          ),
          title: Text(
            person.title.isEmpty ? '#${person.id}' : person.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          contentPadding: EdgeInsets.zero,
          subtitle: meta.isEmpty
              ? null
              : Text(meta, maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => openBgmPerson(context, controller, person),
        ),
        if (person.actors.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 55, bottom: 10),
            child: BgmStrip(
              children: [
                for (final actor in person.actors)
                  ActionChip(
                    avatar: BgmFace(
                      url: actor.imageUrl,
                      name: actor.title,
                      size: 26,
                    ),
                    label: Text('CV  ${actor.title}'),
                    onPressed: () => openBgmPerson(context, controller, actor),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class BgmPeopleRail extends StatelessWidget {
  const BgmPeopleRail({
    super.key,
    required this.controller,
    required this.items,
  });
  final AppController controller;
  final List<BangumiPerson> items;
  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    final theme = Theme.of(context);
    return SizedBox(
      height: 112 + scale.scale(14) * 3.2 + scale.scale(12) * 1.7,
      child: NouveauDragScroll(
        child: ListView.separated(
          primary: false,
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final person = items[i];
            final actor = person.actors.firstOrNull;
            final line = actor == null ? person.relation : 'CV  ${actor.title}';
            return SizedBox(
              width: 104,
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => openBgmPerson(context, controller, person),
                    child: Column(
                      children: [
                        BgmFace(
                          url: person.imageUrl,
                          character: person.isCharacter,
                          name: person.title,
                          size: 88,
                        ),
                        const SizedBox(height: 9),
                        Text(
                          person.title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ],
                    ),
                  ),
                  if (line.isNotEmpty)
                    InkWell(
                      onTap: () =>
                          openBgmPerson(context, controller, actor ?? person),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class BgmPersonPage extends StatelessWidget {
  const BgmPersonPage({
    super.key,
    required this.controller,
    required this.initial,
  });
  final AppController controller;
  final BangumiPerson initial;
  @override
  Widget build(BuildContext context) {
    final label = initial.isCharacter
        ? context.tr('角色', 'Character')
        : context.tr('人物', 'Person');
    return BgmScaffold(
      title: initial.title.isEmpty ? label : initial.title,
      url: initial.siteUrl,
      actions: [
        IconButton(
          tooltip: context.tr('打开网页', 'Open website'),
          icon: const Icon(Icons.open_in_new_rounded),
          onPressed: () =>
              ShioriShare.openWithFeedback(context, initial.siteUrl),
        ),
      ],
      child: BgmRead<BangumiPerson>(
        identity: (initial.id, initial.isCharacter),
        load: () => controller.bangumi.client.person(
          initial.id,
          isCharacter: initial.isCharacter,
        ),
        placeholder: ListView(
          padding: bgmPadding(context),
          children: const [
            NouveauParagraphSkeleton(),
            SizedBox(height: 20),
            NouveauPosterGridSkeleton(shrinkWrap: true),
          ],
        ),
        onError: (e, retry) => ListView(
          padding: bgmPadding(context),
          children: [
            if (initial.title.isNotEmpty) BgmPersonRowFallback(person: initial),
            BgmMessage(bgmError(context, e), retry: retry),
          ],
        ),
        builder: (p) => _Profile(app: controller, person: p),
      ),
    );
  }
}

class BgmPersonRowFallback extends StatelessWidget {
  const BgmPersonRowFallback({super.key, required this.person});
  final BangumiPerson person;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      BgmFace(
        url: person.imageUrl,
        character: person.isCharacter,
        name: person.title,
        size: 112,
      ),
      const SizedBox(height: 12),
      SelectableText(
        person.title,
        style: Theme.of(context).textTheme.headlineSmall,
        textAlign: TextAlign.center,
      ),
      if (person.name != person.title && person.name.isNotEmpty)
        SelectableText(person.name),
      if (person.career.isNotEmpty) Text(person.career.join(' · ')),
      const SizedBox(height: 8),
    ],
  );
}

class _Profile extends StatefulWidget {
  const _Profile({required this.app, required this.person});
  final AppController app;
  final BangumiPerson person;
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  bool works = true;
  int _workType = 0;
  final favorite = <int>{};
  bool saving = false;
  AppController get app => widget.app;
  BangumiSession get session => app.bangumi;
  BangumiPerson get p => widget.person;

  Future<void> _favorite() async {
    if (saving) return;
    final epoch = session.epoch;
    setState(() => saving = true);
    await bgmAction(context, () async {
      await session.addFavorite(p);
      if (mounted && epoch == session.epoch) favorite.add(epoch);
    });
    if (mounted) setState(() => saving = false);
  }

  Widget _favorites(BuildContext context) {
    Widget saved() => OutlinedButton.icon(
      icon: const Icon(Icons.favorite_rounded),
      onPressed: () => ShioriShare.openWithFeedback(context, p.siteUrl),
      label: Text(context.tr('已收藏 · 网页管理', 'Saved · Manage on web')),
    );
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (!session.authenticated) {
          return OutlinedButton.icon(
            onPressed: () => showBangumiAccount(context, session),
            icon: const Icon(Icons.favorite_outline_rounded),
            label: Text(context.tr('登录后收藏', 'Sign in to save')),
          );
        }
        if (favorite.contains(session.epoch)) return saved();
        return BgmRead<bool>(
          identity: session.epoch,
          load: () => session.client.isFavorite(session.viewer!.username, p),
          placeholder: const SizedBox(
            width: 72,
            child: LinearProgressIndicator(),
          ),
          onError: (_, retry) => TextButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: retry,
            label: Text(context.tr('重试收藏状态', 'Retry saved status')),
          ),
          builder: (yes) => yes
              ? saved()
              : FilledButton.tonalIcon(
                  icon: const Icon(Icons.favorite_outline_rounded),
                  onPressed: saving ? null : _favorite,
                  label: Text(context.tr('加入收藏', 'Save to favorites')),
                ),
        );
      },
    );
  }

  Widget _works(List<BangumiSubject> items) {
    const types = [1, 2, 3, 4, 6];
    int category(BangumiSubject item) =>
        types.contains(item.type) ? item.type : -1;
    String label(int type) =>
        type == -1 ? context.tr('其他', 'Other') : bgmType(context, type);
    final grouped = <int, List<BangumiSubject>>{};
    for (final item in items) {
      (grouped[category(item)] ??= []).add(item);
    }
    final mixed = grouped.length > 1;
    final selected = mixed && grouped.containsKey(_workType) ? _workType : 0;
    final grid = BgmPosterGrid(
      controller: app,
      items: grouped[selected] ?? items,
      onOpen: (v) => openBgmSubject(context, app, v),
      // The anime and book often share both a name and a credited role.
      badgeFor: mixed && selected == 0
          ? (item) => [
              label(category(item)),
              if (item.relation.isNotEmpty) item.relation,
            ].join(' · ')
          : null,
    );
    if (!mixed) return grid;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: BgmTabs<int>(
            padding: bgmPadding(context, top: 0, bottom: 0),
            options: {
              0: '${context.tr('全部', 'All')} ${items.length}',
              for (final type in const [...types, -1])
                if (grouped[type] case final rows?)
                  type: '${label(type)} ${rows.length}',
            },
            selected: selected,
            onSelect: (type) => setState(() => _workType = type),
          ),
        ),
        grid,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = session.client;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: bgmPadding(context, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BgmPersonRowFallback(person: p),
                if (p.favorites > 0)
                  Text(
                    context.tr('${p.favorites} 人收藏', 'Saved by ${p.favorites}'),
                    textAlign: TextAlign.center,
                  ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  runSpacing: 8,
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _favorites(context),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.forum_outlined),
                      label: Text(context.tr('留言', 'Comments')),
                      onPressed: () => pushBgm<void>(
                        context,
                        BgmComments(controller: app, person: p),
                      ),
                    ),
                  ],
                ),
                if (p.summary.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  NouveauExpandableText(text: p.summary, collapsedMaxLines: 6),
                ],
                const SizedBox(height: 16),
                BgmInfo(
                  fields: p.info,
                  history: BgmRevisionsButton(
                    app: app,
                    kind: p.isCharacter
                        ? BangumiWiki.character
                        : BangumiWiki.person,
                    id: p.id,
                    title: p.title,
                  ),
                ),
                const SizedBox(height: 20),
                BgmUnderlineTabs<bool>(
                  selected: works,
                  options: {
                    true: context.tr('相关作品', 'Works'),
                    false: p.isCharacter
                        ? context.tr('声优', 'Voice actors')
                        : context.tr('出演角色', 'Roles'),
                  },
                  onSelect: (value) => setState(() => works = value),
                ),
              ],
            ),
          ),
        ),
        if (works)
          _SliverRead<BangumiSubject>(
            load: () => client.personSubjects(p.id, isCharacter: p.isCharacter),
            builder: _works,
          )
        else
          _SliverRead<BangumiPerson>(
            load: () => client.personPeers(p.id, isCharacter: p.isCharacter),
            builder: (items) => BgmPeopleList(controller: app, items: items),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 72)),
      ],
    );
  }
}

class _SliverRead<T> extends StatefulWidget {
  const _SliverRead({required this.load, required this.builder});
  final Future<List<T>> Function() load;
  final Widget Function(List<T>) builder;
  @override
  State<_SliverRead<T>> createState() => _SliverReadState<T>();
}

class _SliverReadState<T> extends State<_SliverRead<T>> {
  late Future<List<T>> future = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<List<T>>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasData && snapshot.requireData.isNotEmpty) {
        return widget.builder(snapshot.requireData);
      }
      return SliverToBoxAdapter(
        child: Padding(
          padding: bgmPadding(context, bottom: 16),
          child: snapshot.hasError
              ? BgmMessage(
                  bgmError(context, snapshot.error),
                  retry: () => setState(() {
                    future = widget.load();
                  }),
                )
              : snapshot.hasData
              ? BgmMessage(context.tr('暂无关联', 'No related entries.'))
              : const NouveauParagraphSkeleton(),
        ),
      );
    },
  );
}
