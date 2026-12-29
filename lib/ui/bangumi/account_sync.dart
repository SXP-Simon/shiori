part of 'account.dart';

extension on _AccountState {
  Future<void> _import() async {
    final rows = await session.localEntries();
    if (!mounted || session.epoch != _epoch) return;
    final available = rows
        .where((v) => session.entry(v.subjectId) == null)
        .toList();
    final selected = <int>{};
    final result = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('导入本机收藏', 'Import local titles'),
      titleIcon: Icons.playlist_add_rounded,
      child: ListenableBuilder(
        listenable: session,
        builder: (ctx, _) {
          if (session.epoch != _epoch) {
            return Text(ctx.tr('账号已变更', 'Account changed'));
          }
          if (available.isEmpty) {
            return Text(
              ctx.tr(
                '没有可导入的条目。已在账号收藏中的番剧会自动跳过。',
                'Nothing to import. Titles already in your account are skipped.',
              ),
            );
          }
          return StatefulBuilder(
            builder: (ctx, update) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ctx.tr(
                    '仅把选中条目及其进度、短评和评分复制到当前账号，默认私密。跳过云端已有收藏，保留本机记录。',
                    'Copy selected titles, progress, comments and ratings to this account as private entries. Existing collections are skipped. Local records stay here.',
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => update(() {
                      if (selected.length == available.length) {
                        selected.clear();
                      } else {
                        selected.addAll(available.map((v) => v.subjectId));
                      }
                    }),
                    child: Text(
                      selected.length == available.length
                          ? ctx.tr('取消全选', 'Clear selection')
                          : ctx.tr('全选', 'Select all'),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * .45,
                  ),
                  child: ListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: available.length,
                    itemBuilder: (ctx, i) {
                      final row = available[i];
                      return Material(
                        type: MaterialType.transparency,
                        child: CheckboxListTile(
                          value: selected.contains(row.subjectId),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            row.subject.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            bangumiStatusLabel(
                              ctx,
                              row.status,
                              type: row.subject.type,
                            ),
                          ),
                          onChanged: (v) => update(() {
                            if (v == true) {
                              selected.add(row.subjectId);
                            } else {
                              selected.remove(row.subjectId);
                            }
                          }),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                NouveauVineButton(
                  label: ctx.tr(
                    '导入 ${selected.length} 项',
                    'Import ${selected.length}',
                  ),
                  icon: Icons.lock_outline_rounded,
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(ctx, true),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || session.epoch != _epoch || result != true) return;
    final n = await session.importLocal(selected);
    if (!mounted || session.epoch != _epoch) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr(
            '已导入 $n 项，跳过 ${selected.length - n} 项',
            'Imported $n. Skipped ${selected.length - n}.',
          ),
        ),
      ),
    );
  }

  Future<void> _resolve(BangumiEntry item) async {
    final comparison = await session.compare(item.subjectId);
    final remote = comparison.remote;
    final merged = comparison.mergedBook;
    final marks = comparison.localStates.entries
        .where((e) => e.value != comparison.remoteStates[e.key])
        .toList();
    if (!mounted || session.epoch != _epoch) return;
    final keep = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('核对修改', 'Review changes'),
      titleIcon: Icons.compare_arrows_rounded,
      child: ListenableBuilder(
        listenable: session,
        builder: (ctx, _) {
          if (_epoch != session.epoch ||
              !identical(session.entry(item.subjectId), item)) {
            return Text(
              ctx.tr('记录已变更，请重新打开', 'The entry changed. Reopen this sheet.'),
            );
          }
          final text = Theme.of(ctx).textTheme;
          String status(BangumiEpisodeState state) => switch (state) {
            BangumiEpisodeState.none => ctx.tr('未标记', 'Unmarked'),
            BangumiEpisodeState.watched => ctx.tr('看过', 'Watched'),
            BangumiEpisodeState.wish => ctx.tr('想看', 'Plan to watch'),
            BangumiEpisodeState.dropped => ctx.tr('抛弃', 'Dropped'),
          };
          Widget version(String name, BangumiEntry? value) =>
              NouveauEditorSurface(
                height: null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      name,
                      style: text.labelLarge?.copyWith(
                        color: ctx.nouveau.accentInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (value == null)
                      Text(ctx.tr('尚未收藏', 'Not in collection'))
                    else ...[
                      Text(
                        [
                          bangumiStatusLabel(
                            ctx,
                            value.status,
                            type: value.subject.type,
                          ),
                          if (value.subject.type == 1)
                            bangumiBookProgress(ctx, value),
                          if (value.subject.type == 2)
                            ctx.tr(
                              '已看 ${value.progress} 集',
                              '${value.progress} episodes seen',
                            ),
                          if (value.rate > 0) '${value.rate}/10',
                          value.isPrivate
                              ? ctx.tr('私密', 'Private')
                              : ctx.tr('公开', 'Public'),
                        ].join(' · '),
                      ),
                      if (value.tags.isNotEmpty)
                        Text(value.tags.join(' · '), style: text.bodySmall),
                      if (value.comment.isNotEmpty) Text(value.comment),
                    ],
                  ],
                ),
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(item.subject.title, style: text.titleMedium),
              const SizedBox(height: 12),
              version(ctx.tr('本机', 'On this device'), item),
              const SizedBox(height: 8),
              version(ctx.tr('Bangumi 云端', 'On Bangumi'), remote),
              if (marks.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  ctx.tr(
                    '章节差异 (${marks.length})',
                    'Episode changes (${marks.length})',
                  ),
                  style: text.titleSmall,
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * .34,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    primary: false,
                    itemCount: marks.length,
                    itemBuilder: (ctx, i) {
                      final mark = marks[i];
                      final local = status(mark.value);
                      final cloud = status(comparison.remoteStates[mark.key]!);
                      return Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            ctx.tr('章节 #${mark.key}', 'Episode #${mark.key}'),
                          ),
                          subtitle: Text(
                            ctx.tr(
                              '本机 $local · 云端 $cloud',
                              'Local $local · Bangumi $cloud',
                            ),
                          ),
                          trailing: const Icon(
                            Icons.open_in_new_rounded,
                            size: 16,
                          ),
                          onTap: () => ShioriShare.openWithFeedback(
                            ctx,
                            'https://bgm.tv/ep/${mark.key}',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (merged != null &&
                  (merged.progress != item.progress ||
                      merged.volumeProgress != item.volumeProgress)) ...[
                Text(
                  '${ctx.tr('保留本机后', 'If you keep local edits')} · ${bangumiBookProgress(ctx, merged)}',
                  style: text.labelLarge?.copyWith(
                    color: ctx.nouveau.accentInk,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                ctx.tr(
                  '保留本机会上传修改。使用云端会舍弃这些修改。',
                  'Keep local to upload your changes for this title. Use Bangumi to discard these unsynced changes.',
                ),
                style: text.bodySmall,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauVineButton(
                    label: ctx.tr('保留本机', 'Keep local'),
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                  NouveauVineButton(
                    label: ctx.tr('使用云端', 'Use Bangumi'),
                    secondary: true,
                    onPressed: () => Navigator.pop(ctx, false),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        session.epoch != _epoch ||
        keep == null ||
        !identical(item, session.entry(item.subjectId))) {
      return;
    }
    await session.resolve(
      item.subjectId,
      keepLocal: keep,
      expected: remote,
      expectedEpisodes: comparison.remoteStates,
      verify: true,
    );
  }
}
