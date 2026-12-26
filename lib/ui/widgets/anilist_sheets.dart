import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';

Future<void> showAniListConnectSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AniListConnectSheet(controller: controller),
  );
}

Future<AniListMediaInfo?> showAniListEntrySheet(
  BuildContext context,
  AppController controller,
  AniListMediaInfo media, {
  int? localEpisodeProgress,
}) {
  return showModalBottomSheet<AniListMediaInfo?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AniListEntrySheet(
      controller: controller,
      media: media,
      localEpisodeProgress: localEpisodeProgress,
    ),
  );
}

Future<bool?> showAniListPostActivitySheet(
  BuildContext context,
  AppController controller, {
  required String defaultText,
}) {
  return showModalBottomSheet<bool?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AniListPostActivitySheet(
      controller: controller,
      defaultText: defaultText,
    ),
  );
}

Future<void> showAniListHubSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AniListHubSheet(controller: controller),
  );
}

class _AniListConnectSheet extends StatefulWidget {
  const _AniListConnectSheet({required this.controller});

  final AppController controller;

  @override
  State<_AniListConnectSheet> createState() => _AniListConnectSheetState();
}

class _AniListConnectSheetState extends State<_AniListConnectSheet> {
  int _mode = 0; // 0 = OAuth Token, 1 = Public username
  late final TextEditingController _clientIdCtrl;
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _usernameCtrl = TextEditingController();

  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _clientIdCtrl = TextEditingController(
      text: widget.controller.anilistClientId,
    );
    _usernameCtrl.text = widget.controller.anilistUser?.name ?? '';
  }

  @override
  void dispose() {
    _clientIdCtrl.dispose();
    _tokenCtrl.dispose();
    _usernameCtrl.dispose();
    super.dispose();
  }

  Future<void> _openOAuthPage() async {
    final cid = _clientIdCtrl.text.trim();
    if (cid.isEmpty) {
      await ShioriShare.openExternalUrl(AniListClient.developerSettingsUrl);
      return;
    }
    await widget.controller.setAniListClientId(cid);
    await ShioriShare.openExternalUrl(AniListClient.buildAuthorizeUrl(cid));
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == 0) {
        final cid = _clientIdCtrl.text.trim();
        if (cid.isNotEmpty) {
          await widget.controller.setAniListClientId(cid);
        }
        await widget.controller.connectAniListWithToken(_tokenCtrl.text.trim());
      } else {
        await widget.controller
            .bindPublicAniListUser(_usernameCtrl.text.trim());
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return NouveauGlassBottomSheet(
      title: '连接 AniList',
      titleIcon: Icons.sync_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrismSegmentedPill<int>(
            compact: true,
            selected: _mode,
            onChanged: (v) => setState(() {
              _mode = v;
              _error = null;
            }),
            options: const [
              PillOption(value: 0, label: '授权同步 (Token)'),
              PillOption(value: 1, label: '公开主页 (只读)'),
            ],
          ),
          const SizedBox(height: 14),
          if (_mode == 0) ...[
            Text(
              '在 AniList 开发者设置创建应用（Redirect URL 填 https://anilist.co/api/v2/oauth/pin），获取 Token 后粘贴即可同步进度与公开动态。',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _clientIdCtrl,
                      keyboardType: TextInputType.number,
                      style: textTheme.labelMedium,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'AniList Client ID（可选）',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _openOAuthPage,
                    child: Text(
                      _clientIdCtrl.text.trim().isEmpty ? '创建应用' : '获取 Token',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            NouveauEditorSurface(
              height: 86,
              hasError: _error != null,
              child: TextField(
                controller: _tokenCtrl,
                maxLines: null,
                expands: true,
                style: textTheme.labelSmall?.copyWith(
                  fontFamily: 'monospace',
                  color: scheme.onSurface,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '粘贴 AniList Access Token…',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ] else ...[
            Text(
              '输入任意公开 AniList 用户名，无需登录即可查看追番记录与公开动态。',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: TextField(
                controller: _usernameCtrl,
                onSubmitted: (_) => _submit(),
                style: textTheme.labelMedium,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'AniList 用户名',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: NouveauVineButton(
              onPressed: _busy ? null : _submit,
              icon: _busy ? null : Icons.check_rounded,
              label: _busy ? '正在验证…' : '确认连接',
            ),
          ),
        ],
      ),
    );
  }
}

class _AniListEntrySheet extends StatefulWidget {
  const _AniListEntrySheet({
    required this.controller,
    required this.media,
    this.localEpisodeProgress,
  });

  final AppController controller;
  final AniListMediaInfo media;
  final int? localEpisodeProgress;

  @override
  State<_AniListEntrySheet> createState() => _AniListEntrySheetState();
}

class _AniListEntrySheetState extends State<_AniListEntrySheet> {
  late AniListMediaStatus _status;
  late int _progress;
  late double _score;
  late bool _isFavourite;
  late final TextEditingController _notesCtrl;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final entry = widget.media.mediaListEntry;
    _status = entry?.status ?? AniListMediaStatus.current;
    _progress = entry?.progress ?? widget.localEpisodeProgress ?? 0;
    _score = entry?.score ?? 0;
    _isFavourite = widget.media.isFavourite;
    _notesCtrl = TextEditingController(text: entry?.notes ?? '');
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  int get _maxEp => widget.media.episodes ?? 9999;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.controller.syncAniListProgress(
        mediaId: widget.media.id,
        episodeNumber: _progress,
        totalEpisodes: widget.media.episodes,
        status: _status,
        score: _score > 0 ? _score : null,
        notes: _notesCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        widget.media.copyWith(
          isFavourite: _isFavourite,
          mediaListEntry: saved ?? widget.media.mediaListEntry,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _saving = false;
      });
    }
  }

  Future<void> _toggleFav() async {
    try {
      final result = await widget.controller.toggleAniListFavourite(
        widget.media.id,
      );
      if (mounted && result != null) {
        setState(() => _isFavourite = result);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    return NouveauGlassBottomSheet(
      title: 'AniList 追番记录',
      titleIcon: Icons.bookmark_added_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.media.bestTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: _isFavourite ? '取消 AniList 收藏' : '加入 AniList 收藏',
                onPressed: _toggleFav,
                icon: Icon(
                  _isFavourite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: _isFavourite ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final st in AniListMediaStatus.values)
                ChoiceChip(
                  label: Text(st.labelZh),
                  selected: _status == st,
                  onSelected: (_) => setState(() => _status = st),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text('观看进度', style: textTheme.labelLarge),
              const Spacer(),
              IconButton(
                onPressed: _progress > 0
                    ? () => setState(() => _progress--)
                    : null,
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Text(
                widget.media.episodes != null
                    ? '$_progress / ${widget.media.episodes}'
                    : '$_progress',
                style: textTheme.titleSmall,
              ),
              IconButton(
                onPressed: _progress < _maxEp
                    ? () => setState(() => _progress++)
                    : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          if (widget.localEpisodeProgress != null &&
              widget.localEpisodeProgress! > _progress) ...[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () =>
                    setState(() => _progress = widget.localEpisodeProgress!),
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: Text('填入本地进度 EP ${widget.localEpisodeProgress}'),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Text('我的评分', style: textTheme.labelLarge),
              const Spacer(),
              Text(
                _score > 0 ? '${_score.toStringAsFixed(1)} / 10' : '未评分',
                style: textTheme.labelMedium?.copyWith(
                  color: NouveauColors.gold,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          Slider(
            value: _score.clamp(0, 10),
            min: 0,
            max: 10,
            divisions: 20,
            onChanged: (v) => setState(() => _score = v),
          ),
          NouveauPillFieldSurface(
            child: TextField(
              controller: _notesCtrl,
              style: textTheme.labelMedium,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '简短笔记（可选）',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.controller.anilistPublicUpdates
                ? '当前为公开模式：保存后将在你的 AniList 主页公布这条记录。'
                : '当前为私密模式：仅保存记录，不公开到 AniList 动态流。',
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: NouveauVineButton(
                  secondary: true,
                  icon: Icons.campaign_rounded,
                  label: '发公开动态',
                  onPressed: () async {
                    final posted = await showAniListPostActivitySheet(
                      context,
                      widget.controller,
                      defaultText: _progress > 0
                          ? 'Watching [${widget.media.bestTitle}](${widget.media.siteUrl}) — EP $_progress'
                          : '[${widget.media.bestTitle}](${widget.media.siteUrl})',
                    );
                    if (posted == true && context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text('已发布到 AniList 公开动态'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: NouveauVineButton(
                  onPressed: _saving ? null : _save,
                  icon: _saving ? null : Icons.check_rounded,
                  label: _saving ? '同步中…' : '保存并同步',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AniListPostActivitySheet extends StatefulWidget {
  const _AniListPostActivitySheet({
    required this.controller,
    required this.defaultText,
  });

  final AppController controller;
  final String defaultText;

  @override
  State<_AniListPostActivitySheet> createState() =>
      _AniListPostActivitySheetState();
}

class _AniListPostActivitySheetState extends State<_AniListPostActivitySheet> {
  late final TextEditingController _textCtrl;
  bool _posting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _textCtrl = TextEditingController(text: widget.defaultText);
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _posting = true;
      _error = null;
    });
    try {
      await widget.controller.postAniListActivity(text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _posting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return NouveauGlassBottomSheet(
      title: '发布 AniList 公开动态',
      titleIcon: Icons.campaign_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NouveauEditorSurface(
            height: 112,
            hasError: _error != null,
            child: TextField(
              controller: _textCtrl,
              maxLines: null,
              expands: true,
              style: textTheme.bodyMedium,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '写下你的观影记录或感想（支持 Markdown）…',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: NouveauVineButton(
              onPressed: _posting ? null : _post,
              icon: _posting ? null : Icons.send_rounded,
              label: _posting ? '发布中…' : '发布动态',
            ),
          ),
        ],
      ),
    );
  }
}

class _AniListHubSheet extends StatefulWidget {
  const _AniListHubSheet({required this.controller});

  final AppController controller;

  @override
  State<_AniListHubSheet> createState() => _AniListHubSheetState();
}

class _AniListHubSheetState extends State<_AniListHubSheet> {
  int _tab = 0; // 0 = 追番列表, 1 = 公开动态
  bool _loading = true;
  String? _error;
  List<AniListListItem> _entries = const [];
  List<AniListActivityItem> _activities = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final user = widget.controller.anilistUser;
    if (user == null) {
      setState(() {
        _loading = false;
        _error = '尚未连接 AniList';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = widget.controller.anilistToken;
      final results = await Future.wait<Object>([
        widget.controller.anilist.fetchUserAnimeList(
          userId: user.id,
          token: token.isNotEmpty ? token : null,
        ),
        widget.controller.anilist.fetchUserActivities(
          userId: user.id,
          token: token.isNotEmpty ? token : null,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = results[0] as List<AniListListItem>;
        _activities = results[1] as List<AniListActivityItem>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final user = widget.controller.anilistUser;

    return NouveauGlassBottomSheet(
      title: user != null ? 'AniList · ${user.name}' : 'AniList 生态记录',
      titleIcon: Icons.public_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: PrismSegmentedPill<int>(
                  compact: true,
                  selected: _tab,
                  onChanged: (v) => setState(() => _tab = v),
                  options: const [
                    PillOption(value: 0, label: '追番列表'),
                    PillOption(value: 1, label: '公开动态'),
                  ],
                ),
              ),
              if (user != null && user.siteUrl.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '打开 AniList 主页',
                  onPressed: () => ShioriShare.openExternalUrl(user.siteUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 20),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: CircularProgressIndicator(strokeWidth: 2.2),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            )
          else
            SizedBox(
              height: 320,
              child: _tab == 0
                  ? (_entries.isEmpty
                      ? Center(
                          child: Text(
                            '暂无 AniList 追番记录',
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          itemCount: _entries.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            final item = _entries[idx];
                            final epStr = item.totalEpisodes != null
                                ? '${item.progress} / ${item.totalEpisodes} 集'
                                : 'EP ${item.progress}';
                            return PrismListRow(
                              onTap: () =>
                                  ShioriShare.openExternalUrl(item.siteUrl),
                              leading: SizedBox(
                                width: 34,
                                height: 46,
                                child: NouveauNetworkImage(
                                  url: item.coverUrl,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              title: item.title,
                              subtitle: '${item.status.labelZh} · $epStr',
                              trailing: item.score > 0
                                  ? NouveauFactPill(
                                      label: '★ ${item.score.toStringAsFixed(1)}',
                                    )
                                  : Icon(
                                      Icons.open_in_new_rounded,
                                      size: 16,
                                      color: scheme.onSurfaceVariant,
                                    ),
                            );
                          },
                        ))
                  : (_activities.isEmpty
                      ? Center(
                          child: Text(
                            '暂无公开动态',
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          itemCount: _activities.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            final act = _activities[idx];
                            return PrismListRow(
                              onTap: act.siteUrl.isNotEmpty
                                  ? () =>
                                      ShioriShare.openExternalUrl(act.siteUrl)
                                  : null,
                              leading: PrismGlyphBadge(
                                icon: act.kind == 'list'
                                    ? Icons.play_arrow_rounded
                                    : Icons.chat_bubble_outline_rounded,
                                color: act.kind == 'list'
                                    ? scheme.primary
                                    : NouveauColors.gold,
                              ),
                              title: act.mediaTitle.isNotEmpty
                                  ? act.mediaTitle
                                  : '公开动态',
                              subtitle: act.summary,
                              trailing: act.siteUrl.isNotEmpty
                                  ? Icon(
                                      Icons.open_in_new_rounded,
                                      size: 16,
                                      color: scheme.onSurfaceVariant,
                                    )
                                  : null,
                            );
                          },
                        )),
            ),
        ],
      ),
    );
  }
}
