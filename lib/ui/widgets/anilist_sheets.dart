import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/editor_tools.dart';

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
  final epoch = controller.aniListSession.epoch;
  return showModalBottomSheet<AniListMediaInfo?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AccountSheet(
      controller: controller,
      epoch: epoch,
      child: _AniListEntrySheet(
        controller: controller,
        media: media,
        localEpisodeProgress: localEpisodeProgress,
      ),
    ),
  );
}

Future<bool?> showAniListPostActivitySheet(
  BuildContext context,
  AppController controller, {
  required String defaultText,
  String? editTitle,
  String? replyTo,
  bool privateMessage = false,
  Future<void> Function(String)? send,
}) {
  final epoch = controller.aniListSession.epoch;
  return showModalBottomSheet<bool?>(
    context: context,
    enableDrag: false,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AccountSheet(
      controller: controller,
      epoch: epoch,
      child: _AniListPostActivitySheet(
        controller: controller,
        defaultText: defaultText,
        editTitle: editTitle,
        replyTo: replyTo,
        privateMessage: privateMessage,
        send: send,
      ),
    ),
  );
}

/// Dispose the old editor, including private notes, on account changes.
class _AccountSheet extends StatelessWidget {
  const _AccountSheet({
    required this.controller,
    required this.epoch,
    required this.child,
  });

  final AppController controller;
  final int epoch;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.aniListSession,
    child: child,
    builder: (context, child) => epoch == controller.aniListSession.epoch
        ? child!
        : NouveauGlassBottomSheet(
            title: context.tr(
              '账号已变更，请重新打开',
              'Your account changed. Reopen this page.',
            ),
            titleIcon: Icons.manage_accounts_outlined,
            child: NouveauVineButton(
              label: context.tr('关闭', 'Close'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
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
    if (cid.isNotEmpty) await widget.controller.setAniListClientId(cid);
    final opened = await ShioriShare.openExternalUrl(
      cid.isEmpty
          ? AniListClient.developerSettingsUrl
          : AniListClient.buildAuthorizeUrl(cid),
    );
    if (!opened && mounted) {
      setState(
        () => _error = context.tr(
          '无法打开浏览器，请稍后重试',
          'Couldn’t open the browser. Try again later.',
        ),
      );
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final route = ModalRoute.of(context);
    bool active() => mounted && route?.isCurrent == true;
    try {
      if (_mode == 0) {
        final cid = _clientIdCtrl.text.trim();
        if (cid.isNotEmpty) {
          await widget.controller.setAniListClientId(cid);
        }
        if (!active()) return;
        await widget.controller.connectAniListWithToken(
          _tokenCtrl.text.trim(),
          isActive: active,
        );
      } else {
        await widget.controller.bindPublicAniListUser(
          _usernameCtrl.text.trim(),
          isActive: active,
        );
      }
      if (!mounted || !active()) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = aniListError(context, e);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return NouveauGlassBottomSheet(
      title: context.tr('连接 AniList', 'Connect AniList'),
      titleIcon: Icons.sync_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NouveauDragScroll(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: PrismSegmentedPill<int>(
                compact: true,
                selected: _mode,
                onChanged: (v) => setState(() {
                  if (_busy) return;
                  _mode = v;
                  _error = null;
                }),
                options: [
                  PillOption(
                    value: 0,
                    label: context.tr('授权同步', 'Sign in to sync'),
                  ),
                  PillOption(value: 1, label: context.tr('公开只读', 'Read-only')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_mode == 0) ...[
            Text(
              context.tr(
                '可直接粘贴 Access Token 或授权返回地址。首次授权请在 AniList 创建应用，填入下方 Redirect URL，再用 Client ID 获取 Token。',
                'Paste an access token or redirect URL. First time? Create an app on AniList with the redirect URL below, then enter its client ID to get a token.',
              ),
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    AniListClient.pinRedirectUrl,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.tr('复制回调地址', 'Copy redirect URL'),
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(text: AniListClient.pinRedirectUrl),
                    );
                    if (context.mounted) {
                      aniListToast(
                        context,
                        context.tr('已复制回调地址', 'Redirect URL copied'),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 17),
                ),
              ],
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _clientIdCtrl,
                      enabled: !_busy,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() {}),
                      keyboardType: TextInputType.number,
                      style: textTheme.labelMedium,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: context.tr(
                          'AniList Client ID（可选）',
                          'AniList client ID (optional)',
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _openOAuthPage,
                    child: Text(
                      _clientIdCtrl.text.trim().isEmpty
                          ? context.tr('创建应用', 'Create app')
                          : context.tr('获取 Token', 'Get token'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: TextField(
                controller: _tokenCtrl,
                enabled: !_busy,
                obscureText: true,
                enableIMEPersonalizedLearning: false,
                keyboardType: TextInputType.visiblePassword,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _submit(),
                style: textTheme.labelSmall?.copyWith(
                  fontFamily: 'monospace',
                  color: scheme.onSurface,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: context.tr(
                    '粘贴 Access Token 或授权返回地址…',
                    'Paste an access token or redirect URL…',
                  ),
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
              widget.controller.isAniListAuthenticated
                  ? context.tr(
                      '切换为只读会断开当前授权。仅查看他人主页，请到发现页搜索用户。',
                      'Switching to read-only disconnects your account. To browse other profiles, search for a user in Discover.',
                    )
                  : context.tr(
                      '输入公开用户名即可查看列表、喜欢和动态。同步与点赞需要授权。',
                      'Enter a public username to browse lists, favorites and activity. Sign in to sync or like posts.',
                    ),
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: TextField(
                controller: _usernameCtrl,
                enabled: !_busy,
                onSubmitted: (_) => _submit(),
                style: textTheme.labelMedium,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: context.tr('AniList 用户名', 'AniList username'),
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
              label: _busy
                  ? context.tr('正在验证…', 'Verifying…')
                  : context.tr('确认连接', 'Connect'),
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
  late final int _epoch;

  @override
  void initState() {
    super.initState();
    _epoch = widget.controller.aniListSession.epoch;
  }

  void _checkAccount() {
    if (_epoch != widget.controller.aniListSession.epoch ||
        !widget.controller.isAniListAuthenticated) {
      throw LocalizedStateError(
        '账号已变更，请重新打开',
        'Your account changed. Reopen this page.',
      );
    }
  }

  late final AniListMediaListEntry? _entry = widget.controller.aniListSession
      .entry(widget.media);
  late AniListMediaStatus _status =
      _entry?.status ?? AniListMediaStatus.current;
  late final _progress = TextEditingController(
    text:
        '${(_entry?.progress ?? widget.localEpisodeProgress ?? 0).clamp(0, _max)}',
  );
  late final _notes = TextEditingController(text: _entry?.notes ?? '');
  late bool _private =
      _entry?.isPrivate ?? !widget.controller.anilistPublicUpdates;
  late int _repeat = _entry?.repeat ?? 0;
  late double _score = (_entry?.score ?? 0.0).clamp(0, 10).toDouble();
  bool _saving = false;
  String? _error;
  bool get _manga => widget.media.isManga;
  String get _unit => _manga ? context.tr('话', 'ch') : context.tr('集', 'ep');
  int get _max => (widget.media.total ?? 0) > 0 ? widget.media.total! : 999999;
  int get _value => int.tryParse(_progress.text) ?? 0;

  @override
  void dispose() {
    _progress.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _setProgress(int n) {
    _progress.text = '${n.clamp(0, _max)}';
    _progress.selection = TextSelection.collapsed(
      offset: _progress.text.length,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_progress.text.isEmpty || _value > _max) {
      setState(
        () => _error = (context.isChinese
            ? '请输入 0 到 $_max 之间的进度'
            : 'Enter progress from 0 to $_max'),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      _checkAccount();
      final saved = await widget.controller.syncAniListProgress(
        mediaId: widget.media.id,
        episodeNumber: _value,
        totalEpisodes: widget.media.total,
        status: _status,
        score: _score == (_entry?.score ?? 0) ? null : _score,
        notes: _notes.text.trim(),
        isPrivate: _private,
        repeat: _repeat,
      );
      if (saved == null) {
        throw LocalizedStateError(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        );
      }
      if (!mounted) return;
      Navigator.pop(context, widget.media.copyWith(mediaListEntry: saved));
      aniListToast(context, context.tr('已同步到 AniList', 'Synced with AniList'));
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = aniListError(context, e);
          _saving = false;
        });
      }
    }
  }

  Future<void> _delete() async {
    final entry = _entry;
    if (entry == null || _saving) return;
    final confirm = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('从 AniList 列表移除？', 'Remove from your list?'),
      titleIcon: Icons.delete_outline_rounded,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              (context.isChinese
                  ? '将删除《${widget.media.bestTitle}》在 AniList 的进度、评分与笔记。Shiori 本地记录会保留。'
                  : 'This deletes progress, scores and notes for ${widget.media.bestTitle} on AniList. Your local history stays in Shiori.'),
            ),
            const SizedBox(height: 16),
            NouveauVineButton(
              label: context.tr('确认移除', 'Remove'),
              icon: Icons.delete_outline_rounded,
              onPressed: () => Navigator.of(sheet).pop(true),
            ),
            const SizedBox(height: 8),
            NouveauVineButton(
              label: context.tr('取消', 'Cancel'),
              secondary: true,
              onPressed: () => Navigator.of(sheet).pop(false),
            ),
          ],
        ),
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _saving = true);
    try {
      _checkAccount();
      await widget.controller.deleteAniListEntry(entry);
      if (!mounted) return;
      _checkAccount();
      Navigator.pop(context, widget.media.copyWith(clearEntry: true));
      aniListToast(
        context,
        context.tr('已从 AniList 列表移除', 'Removed from your list'),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = aniListError(context, e);
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final local = widget.localEpisodeProgress;
    return NouveauGlassBottomSheet(
      title: _manga
          ? context.tr('AniList 阅读记录', 'AniList reading progress')
          : context.tr('AniList 追番记录', 'AniList watch progress'),
      titleIcon: Icons.bookmark_added_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  media.bestTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall,
                ),
              ),
              AniListFavouriteButton(
                controller: widget.controller,
                ref: media.ref,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final st in AniListMediaStatus.values)
                NouveauSelectablePill(
                  label: st.labelFor(media.kind, chinese: context.isChinese),
                  selected: _status == st,
                  onTap: () => setState(() {
                    _status = st;
                    if (st == AniListMediaStatus.completed &&
                        media.total != null) {
                      _setProgress(media.total!);
                    }
                    if (st == AniListMediaStatus.repeating &&
                        _value == media.total) {
                      _setProgress(0);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _manga
                ? context.tr('阅读进度', 'Reading progress')
                : context.tr('观看进度', 'Watch progress'),
            style: text.labelLarge,
          ),
          Row(
            children: [
              IconButton(
                tooltip: context.tr('减少进度', 'Decrease progress'),
                onPressed: _value > 0
                    ? () => setState(() => _setProgress(_value - 1))
                    : null,
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Expanded(
                child: NouveauPillFieldSurface(
                  child: TextField(
                    controller: _progress,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      filled: false,
                      suffixText: media.total == null
                          ? _unit
                          : '/ ${media.total} $_unit',
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('增加进度', 'Increase progress'),
                onPressed: _value < _max
                    ? () => setState(() => _setProgress(_value + 1))
                    : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          if (local != null && local > _value && local <= _max)
            TextButton.icon(
              onPressed: () => setState(() => _setProgress(local)),
              label: Text(
                (context.isChinese
                    ? '填入本地进度 EP $local'
                    : 'Use local progress · EP $local'),
              ),
              icon: const Icon(Icons.sync_rounded, size: 16),
            ),
          if (_repeat > 0 ||
              _status == AniListMediaStatus.repeating ||
              _status == AniListMediaStatus.completed)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _manga
                        ? context.tr('重读次数', 'Rereads')
                        : context.tr('重温次数', 'Rewatches'),
                    style: text.labelLarge,
                  ),
                ),
                IconButton(
                  onPressed: _repeat > 0
                      ? () => setState(() => _repeat--)
                      : null,
                  icon: const Icon(Icons.remove_rounded),
                ),
                Text('$_repeat'),
                IconButton(
                  onPressed: () => setState(() => _repeat++),
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('我的评分', 'My score'),
                  style: text.labelLarge,
                ),
              ),
              Text(
                _score > 0
                    ? '${_score.toStringAsFixed(1)} / 10'
                    : context.tr('未评分', 'Unrated'),
                style: text.labelMedium?.copyWith(color: scheme.primary),
              ),
            ],
          ),
          Slider(
            value: _score,
            min: 0,
            max: 10,
            divisions: 100,
            onChanged: (v) => setState(() => _score = v),
          ),
          NouveauPillFieldSurface(
            child: TextField(
              controller: _notes,
              style: text.labelMedium,
              decoration: InputDecoration(
                hintText: context.tr('简短笔记（可选）', 'Notes (optional)'),
                border: InputBorder.none,
                filled: false,
                isDense: true,
              ),
            ),
          ),
          PrismListRow(
            title: context.tr('私密记录', 'Private entry'),
            subtitle: context.tr(
              '仅自己可见，适用于本条记录',
              'Only you can see this entry',
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
            trailing: Switch.adaptive(
              value: _private,
              onChanged: (v) => setState(() => _private = v),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _error!,
                style: text.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: NouveauVineButton(
              onPressed: _saving ? null : _save,
              icon: _saving ? null : Icons.check_rounded,
              label: _saving
                  ? context.tr('同步中…', 'Syncing…')
                  : context.tr('保存并同步', 'Save & sync'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.campaign_outlined),
                label: Text(context.tr('发公开动态', 'Share publicly')),
                onPressed: _saving
                    ? null
                    : () async {
                        final posted = await showAniListPostActivitySheet(
                          context,
                          widget.controller,
                          defaultText:
                              '[${media.bestTitle}](${media.siteUrl})${_value > 0 ? (context.isChinese ? ' · 第 $_value $_unit' : ' · $_unit $_value') : ''}',
                        );
                        if (posted == true && context.mounted) {
                          aniListToast(
                            context,
                            context.tr(
                              '已发布到 AniList 公开动态',
                              'Posted publicly on AniList',
                            ),
                          );
                        }
                      },
              ),
              if (_entry != null)
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: _saving ? null : _delete,
                  style: TextButton.styleFrom(foregroundColor: scheme.error),
                  label: Text(context.tr('移出列表', 'Remove from list')),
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
    this.editTitle,
    this.replyTo,
    required this.privateMessage,
    this.send,
  });

  final AppController controller;
  final String defaultText;
  final String? editTitle;
  final String? replyTo;
  final bool privateMessage;
  final Future<void> Function(String)? send;

  @override
  State<_AniListPostActivitySheet> createState() =>
      _AniListPostActivitySheetState();
}

class _AniListPostActivitySheetState extends State<_AniListPostActivitySheet> {
  late final TextEditingController _textCtrl;
  final _focus = FocusNode();
  bool _posting = false;
  late final int _epoch;
  String? _error;

  @override
  void initState() {
    super.initState();
    _epoch = widget.controller.aniListSession.epoch;
    _textCtrl = TextEditingController(text: widget.defaultText)
      ..selection = TextSelection.collapsed(offset: widget.defaultText.length);
  }

  @override
  void dispose() {
    _focus.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_posting) return;
    final edit = widget.editTitle != null;
    final text = edit ? _textCtrl.text : _textCtrl.text.trim();
    if (edit && widget.defaultText == text) {
      setState(() => _error = context.tr('内容没有变化', 'No changes to save'));
      return;
    }
    if (text.trim().isEmpty ||
        (!edit &&
            widget.replyTo != null &&
            text == widget.defaultText.trim())) {
      setState(() => _error = context.tr('请先输入内容', 'Enter some text first'));
      return;
    }
    setState(() {
      _posting = true;
      _error = null;
    });
    try {
      if (_epoch != widget.controller.aniListSession.epoch) {
        throw LocalizedStateError(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        );
      }
      if (!widget.controller.isAniListAuthenticated) {
        throw LocalizedStateError('请先连接 AniList', 'Connect AniList first');
      }
      if (widget.send != null) {
        await widget.send!(text);
      } else if (edit || widget.replyTo != null || widget.privateMessage) {
        throw LocalizedStateError(
          '此操作暂时不可用，请重新打开',
          'This action is unavailable. Reopen this page.',
        );
      } else {
        await widget.controller.postAniListActivity(text);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = aniListError(context, e);
        _posting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PopScope<bool?>(
      canPop: !_posting,
      child: NouveauGlassBottomSheet(
        showDragHandle: false,
        title:
            widget.editTitle ??
            (widget.privateMessage
                ? context.tr('回复私密留言', 'Reply to private message')
                : widget.replyTo == null
                ? context.tr('发布 AniList 公开动态', 'New public AniList post')
                : widget.replyTo!.isEmpty
                ? context.tr('公开回复', 'Public reply')
                : (context.isChinese
                      ? '回复 ${widget.replyTo}'
                      : 'Reply to ${widget.replyTo}')),
        titleIcon: widget.editTitle != null
            ? Icons.edit_note_rounded
            : Icons.campaign_rounded,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NouveauEditorSurface(
              height: 112,
              hasError: _error != null,
              child: TextField(
                controller: _textCtrl,
                focusNode: _focus,
                enabled: !_posting,
                maxLines: null,
                expands: true,
                style: textTheme.bodyMedium,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: widget.privateMessage
                      ? context.tr('写下回复…', 'Write a reply…')
                      : widget.replyTo == null
                      ? context.tr(
                          '写下观影记录或感想（支持 Markdown）…',
                          'Share your thoughts… (Markdown supported)',
                        )
                      : context.tr('写下公开回复…', 'Write a public reply…'),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            AniListEditorTools(
              controller: widget.controller,
              editor: _textCtrl,
              focus: _focus,
              enabled: !_posting,
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: textTheme.labelSmall?.copyWith(color: scheme.error),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: NouveauVineButton(
                onPressed: _posting ? null : _post,
                icon: _posting
                    ? null
                    : widget.editTitle != null
                    ? Icons.done_rounded
                    : Icons.send_rounded,
                label: widget.editTitle != null
                    ? (_posting
                          ? context.tr('保存中…', 'Saving…')
                          : context.tr('保存修改', 'Save changes'))
                    : _posting
                    ? context.tr('发布中…', 'Posting…')
                    : widget.replyTo == null
                    ? context.tr('发布动态', 'Post')
                    : context.tr('发送回复', 'Send reply'),
              ),
            ),
            Align(
              alignment: Alignment.center,
              child: TextButton(
                onPressed: _posting ? null : () => Navigator.maybePop(context),
                child: Text(context.tr('取消', 'Cancel')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
