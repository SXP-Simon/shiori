import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';

/// Loading the enclosing details page does not send a revision request.
class BgmRevisionsButton extends StatelessWidget {
  const BgmRevisionsButton({
    super.key,
    required this.app,
    required this.kind,
    required this.id,
    required this.title,
  });
  final AppController app;
  final BangumiWiki kind;
  final int id;
  final String title;

  @override
  Widget build(BuildContext context) => NouveauButton(
    variant: NouveauButtonVariant.text,
    icon: const Icon(Icons.history_rounded, size: 18),
    label: Text(context.tr('修订记录', 'Edit history')),
    onPressed: () => pushBgm<void>(
      context,
      _History(app: app, kind: kind, id: id, title: title),
    ),
  );
}

class _History extends StatelessWidget {
  const _History({
    required this.app,
    required this.kind,
    required this.id,
    required this.title,
  });
  final AppController app;
  final BangumiWiki kind;
  final int id;
  final String title;

  @override
  Widget build(BuildContext context) {
    final api = app.bangumi.client;
    return BgmScaffold(
      title: context.tr('修订记录', 'Edit history'),
      child: BgmPaged<BangumiRevision>(
        identity: (kind, id),
        request: (offset) => api.revisions(kind, id, offset: offset),
        itemKey: (v) => v.id,
        before: [
          Padding(
            padding: bgmPadding(context, top: 4, bottom: 12),
            child: BgmLabel(title),
          ),
        ],
        loading: const BgmDiscussionSkeleton(compact: true),
        empty: BgmMessage(context.tr('暂无公开修订记录', 'No public edits yet.')),
        sliver: (items) => SliverPadding(
          padding: bgmPadding(context, top: 0, bottom: 0),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) => const NouveauDivider(),
            itemBuilder: (context, index) {
              final r = items[index];
              final editor = r.creator.displayName;
              return NouveauListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                title: Text(
                  r.summary.isNotEmpty
                      ? r.summary
                      : context.tr('未填写编辑说明', 'No edit summary'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    bgmDate(r.createdAt),
                    if (editor.isNotEmpty) editor,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => pushBgm<void>(
                  context,
                  _SnapshotPage(app: app, revision: r),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SnapshotPage extends StatelessWidget {
  const _SnapshotPage({required this.app, required this.revision});
  final AppController app;
  final BangumiRevision revision;

  @override
  Widget build(BuildContext context) {
    final editor = revision.creator;
    final username = editor.username;
    return BgmScaffold(
      title: context.tr('修订 #${revision.id}', 'Revision #${revision.id}'),
      child: ListView(
        padding: bgmPadding(context),
        children: [
          Text(
            bgmDate(revision.createdAt),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          if (RegExp(r'^[A-Za-z0-9_]{1,64}$').hasMatch(username))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: () => openBgmUser(context, app, username),
                icon: const Icon(Icons.person_outline_rounded),
                label: Text(editor.displayName),
              ),
            )
          else if (editor.displayName.isNotEmpty)
            Text(editor.displayName),
          if (revision.summary.isNotEmpty)
            NouveauSelectableText(revision.summary),
          const NouveauDivider(height: 30),
          BgmRead<BangumiSnapshot>(
            identity: revision,
            load: () => app.bangumi.client.snapshot(revision),
            builder: (data) {
              final fields = <String, String>{
                context.tr('名称', 'Name'): data.name,
                context.tr('中文名', 'Chinese name'): data.nameCn,
                context.tr('播出日', 'Air date'): data.airdate,
                context.tr('时长', 'Duration'): data.duration,
                if (data.episodes > 0)
                  context.tr('集数', 'Episodes'): data.episodes.toString(),
                context.tr('简介', 'Summary'): data.body,
                context.tr('资料原文', 'Wiki source'): data.info,
              }..removeWhere((_, v) => v.isEmpty);
              if (fields.isEmpty) {
                return BgmMessage(
                  context.tr(
                    '这次修订没有可显示的资料快照。',
                    'No public snapshot is available for this edit.',
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final field in fields.entries) ...[
                    BgmLabel(field.key),
                    const SizedBox(height: 6),
                    NouveauSelectableText(field.value),
                    const SizedBox(height: 18),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
