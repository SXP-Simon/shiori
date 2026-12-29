import 'package:flutter/foundation.dart' show mapEquals, setEquals;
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
import 'package:shiori/ui/anilist/custom_list.dart';
import 'package:shiori/ui/anilist/editor_tools.dart';
import 'package:shiori/ui/widgets/entry_number_input.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/anilist/tracking_score.dart';

part 'anilist_tracking.dart';

Future<void> showAniListConnectSheet(
  BuildContext context,
  AppController controller,
) {
  return showNouveauModalSheet<void>(
    context: context,
    builder: (_) => _AniListConnectSheet(controller: controller),
  );
}

Future<AniListMediaInfo?> showAniListEntrySheet(
  BuildContext context,
  AppController controller,
  AniListMediaInfo media, {
  int? localEpisodeProgress,
  int? initialVolumes,
  AniListMediaStatus? initialStatus,
}) {
  final epoch = controller.aniListSession.epoch;
  return showNouveauModalSheet<AniListMediaInfo?>(
    context: context,
    enableDrag: false,
    builder: (_) => _AccountSheet(
      controller: controller,
      epoch: epoch,
      child: _AniListEntrySheet(
        controller: controller,
        media: media,
        localEpisodeProgress: localEpisodeProgress,
        initialVolumes: initialVolumes,
        initialStatus: initialStatus,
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
  return showNouveauModalSheet<bool?>(
    context: context,
    enableDrag: false,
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
  late int _epoch;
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
    _epoch = widget.controller.aniListSession.epoch;
    widget.controller.aniListSession.addListener(_accountChanged);
  }

  void _accountChanged() {
    final epoch = widget.controller.aniListSession.epoch;
    if (epoch == _epoch) return;
    _epoch = epoch;
    // Never offer the previous account's credentials for resubmission.
    // A sign-in initiated here still needs to await secure storage.
    _tokenCtrl.clear();
    _usernameCtrl.clear();
    if (!_busy) finishAniListRoute(context);
  }

  @override
  void dispose() {
    widget.controller.aniListSession.removeListener(_accountChanged);
    _clientIdCtrl.dispose();
    _tokenCtrl.dispose();
    _usernameCtrl.dispose();
    super.dispose();
  }

  Future<void> _openOAuthPage() async {
    final cid = _clientIdCtrl.text.trim();
    if (cid.isNotEmpty) await widget.controller.setAniListClientId(cid);
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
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
    final epoch = widget.controller.aniListSession.epoch;
    bool active() =>
        mounted &&
        route?.isCurrent == true &&
        epoch == widget.controller.aniListSession.epoch;
    try {
      if (_mode == 0) {
        final cid = _clientIdCtrl.text.trim();
        if (cid.isNotEmpty) {
          await widget.controller.setAniListClientId(cid);
        }
        if (!active()) {
          if (mounted) setState(() => _busy = false);
          return;
        }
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
      if (mounted && finishAniListRoute(context)) {
        showSuccessToast(
          context,
          _mode == 0
              ? context.tr('已连接 AniList', 'Connected to AniList')
              : context.tr('已关联公开资料，仅供查看', 'Linked a read-only profile'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = aniListError(context, e);
        _busy = false;
      });
    }
  }

  Widget _authorizationFields(BuildContext context, BoxConstraints bounds) {
    final textTheme = Theme.of(context).textTheme;
    // Keep the input width stable as "Create app" changes to "Get token".
    final size = textTheme.labelLarge?.fontSize ?? 14;
    final stacked =
        bounds.maxWidth < MediaQuery.textScalerOf(context).scale(size) * 20;
    final action = NouveauButton(
      variant: NouveauButtonVariant.text,
      onPressed: _busy ? null : _openOAuthPage,
      label: Text(
        _clientIdCtrl.text.trim().isEmpty
            ? context.tr('创建应用', 'Create app')
            : context.tr('获取 Token', 'Get token'),
      ),
    );
    final clientId = NouveauTextField(
      controller: _clientIdCtrl,
      enabled: !_busy,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (_) => setState(() {}),
      keyboardType: TextInputType.number,
      style: textTheme.labelMedium,
      variant: NouveauFieldStyle.embedded,
      hint: stacked
          ? 'Client ID'
          : context.tr('AniList Client ID（可选）', 'AniList client ID (optional)'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        NouveauPillFieldSurface(
          child: Row(
            children: [
              Expanded(child: clientId),
              if (!stacked) action,
            ],
          ),
        ),
        if (stacked) action,
        const SizedBox(height: 10),
        NouveauPillFieldSurface(
          child: NouveauTextField(
            fieldKey: const ValueKey('anilist-token'),
            controller: _tokenCtrl,
            enabled: !_busy,
            sensitive: true,
            keyboardType: TextInputType.text,
            onSubmitted: (_) => _submit(),
            monospace: true,
            style: textTheme.labelSmall,
            variant: NouveauFieldStyle.embedded,
            hint: stacked
                ? context.tr('Token 或网址', 'Token or URL')
                : context.tr(
                    '粘贴 Access Token 或授权返回地址…',
                    'Paste an access token or redirect URL…',
                  ),
          ),
        ),
      ],
    );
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
                enabled: !_busy,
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
              style: textTheme.helpParagraph?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: NouveauSelectableText(
                    AniListClient.pinRedirectUrl,
                    role: NouveauTextRole.link,
                  ),
                ),
                NouveauIconButton(
                  tooltip: context.tr('复制回调地址', 'Copy redirect URL'),
                  onPressed: () => reportAction(
                    context,
                    () => Clipboard.setData(
                      const ClipboardData(text: AniListClient.pinRedirectUrl),
                    ),
                    success: context.tr('已复制回调地址', 'Redirect URL copied'),
                    failure: context.tr(
                      '无法复制回调地址',
                      'Could not copy the redirect URL.',
                    ),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(builder: _authorizationFields),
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
              style: textTheme.helpParagraph?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            NouveauPillFieldSurface(
              child: NouveauTextField(
                controller: _usernameCtrl,
                enabled: !_busy,
                onSubmitted: (_) => _submit(),
                style: textTheme.labelMedium,
                variant: NouveauFieldStyle.embedded,
                hint: context.tr('AniList 用户名', 'AniList username'),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            NouveauFormMessage.error(_error!),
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
    this.initialVolumes,
    this.initialStatus,
  });
  final AppController controller;
  final AniListMediaInfo media;
  final int? localEpisodeProgress;
  final int? initialVolumes;
  final AniListMediaStatus? initialStatus;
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
      _entry?.status ?? widget.initialStatus ?? AniListMediaStatus.current;
  late final _initialProgress =
      _entry?.progress ?? (widget.localEpisodeProgress ?? 0).clamp(0, _max);
  late final _progress = TextEditingController(text: '$_initialProgress');
  late final _initialVolumes =
      _entry?.progressVolumes ??
      (_manga
          ? (widget.initialVolumes ?? 0).clamp(0, _totalVolumes ?? 999999)
          : 0);
  late final _volumes = TextEditingController(text: '$_initialVolumes');
  late final _notes = TextEditingController(text: _entry?.notes ?? '');
  late final _initialPrivacy =
      _entry?.isPrivate ?? !widget.controller.anilistPublicUpdates;
  late bool _private = _initialPrivacy;
  late int _repeat = _entry?.repeat ?? 0;
  late final _scale = AniListScoreScale.resolve(
    _entry?.viewerScore == null && (_entry?.score ?? 0) > 0
        ? null
        : widget.controller.anilistUser?.scoreFormat,
  );
  late final _initialScore = _scale.snap(
    _scale == AniListScoreScale.normalized
        ? (_entry?.score ?? 0)
        : (_entry?.viewerScore ?? 0),
  );
  late double _score = _initialScore;
  late final _extras = _EntryExtras(_entry);
  final _optionsKey = GlobalKey();
  Future<_ListOptions>? _options;
  bool _expanded = false;
  bool _saving = false;
  String? _error;
  bool get _manga => widget.media.isManga;
  String get _unit => _manga ? context.tr('话', 'ch') : context.tr('集', 'ep');
  int? get _total => (widget.media.total ?? 0) > 0 ? widget.media.total : null;
  int? get _totalVolumes => (widget.media.details.volumes ?? 0) > 0
      ? widget.media.details.volumes
      : null;
  int get _max => _total ?? 999999;
  int get _value => _progress.wholeNumber ?? 0;
  int? get _volumeValue =>
      _manga ? _volumes.wholeNumber : _entry?.progressVolumes ?? 0;
  bool get _dirty =>
      _status !=
          (_entry?.status ??
              widget.initialStatus ??
              AniListMediaStatus.current) ||
      _progress.wholeNumber != _initialProgress ||
      _volumeValue != _initialVolumes ||
      _notes.text != (_entry?.notes ?? '') ||
      _private != _initialPrivacy ||
      _repeat != (_entry?.repeat ?? 0) ||
      _score != _initialScore ||
      _extras.changed;

  @override
  void dispose() {
    _progress.dispose();
    _volumes.dispose();
    _notes.dispose();
    _extras.dispose();
    super.dispose();
  }

  void _changed() => setState(() => _error = null);

  void _setProgress(int n) {
    _progress.text = '${n.clamp(0, _max)}';
    _progress.selection = TextSelection.collapsed(
      offset: _progress.text.length,
    );
  }

  void _selectStatus(AniListMediaStatus status) {
    // Filling or restarting progress requires a change of status.
    if (_status == status) return;
    setState(() {
      _error = null;
      _status = status;
      if (status == AniListMediaStatus.completed) {
        // Fill missing counts without replacing malformed input or lowering
        // progress that exceeds a revised catalog total.
        final total = _total;
        final progress = _progress.counterValue;
        if (total != null && progress != null && progress < total) {
          _setProgress(total);
        }
        final volumes = _totalVolumes;
        final read = _volumes.counterValue;
        if (_manga && volumes != null && read != null && read < volumes) {
          _volumes.text = '$volumes';
        }
      }
      if (status == AniListMediaStatus.repeating) {
        if (_value == _total) _setProgress(0);
        if (_manga &&
            _totalVolumes != null &&
            _volumes.wholeNumber == _totalVolumes) {
          _volumes.text = '0';
        }
      }
    });
  }

  Future<_ListOptions> _loadOptions() async {
    _checkAccount();
    return widget.controller.anilist.fetchEntryOptions(
      token: widget.controller.anilistToken,
      userId: widget.controller.anilistUser?.id ?? 0,
      kind: widget.media.kind,
    );
  }

  Future<void> _createGroup(_ListOptions current) async {
    final session = widget.controller.aniListSession;
    if (_saving || session.epoch != _epoch) return;
    FocusScope.of(context).unfocus();
    final name = await createAniListGroup(
      context,
      widget.controller,
      widget.media.kind,
    );
    if (!mounted || session.epoch != _epoch || name == null) return;
    setState(() {
      _extras.groups.add(name);
      _error = null;
      // The account mutation has already confirmed this name. Revalidate
      // membership and options when writing the entry.
      _options = Future.value((
        lists: [...current.lists, if (!current.lists.contains(name)) name],
        dimensions: current.dimensions,
      ));
    });
  }

  void _toggleDetails() {
    FocusScope.of(context).unfocus();
    setState(() {
      _expanded = !_expanded;
      if (_expanded) _options ??= _loadOptions();
    });
    if (_expanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final header = _optionsKey.currentContext;
        if (header != null && _expanded) {
          Scrollable.ensureVisible(
            header,
            duration: MediaQuery.disableAnimationsOf(header)
                ? Duration.zero
                : const Duration(milliseconds: 180),
          );
        }
      });
    }
  }

  /// A confirmation is a separate route. Retiring the editor on sign-out
  /// must retire the title and actions in that route too.
  Widget _confirmation(WidgetBuilder child) {
    final session = widget.controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (sheet, _) => mounted && _epoch == session.epoch
          ? child(sheet)
          : NouveauButton(
              variant: NouveauButtonVariant.text,
              onPressed: () => finishAniListRoute(sheet, false),
              label: Text(
                sheet.tr('账号已变更，请关闭', 'Account changed. Close this sheet.'),
              ),
            ),
    );
  }

  Future<void> _leave() async {
    if (_saving) return;
    final discard =
        !_dirty ||
        await showNouveauGlassBottomSheet<bool>(
              context: context,
              title: context.tr('放弃未保存的修改？', 'Discard unsaved changes?'),
              titleIcon: Icons.edit_note_rounded,
              child: _confirmation(
                (sheet) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NouveauVineButton(
                      label: context.tr('继续编辑', 'Keep editing'),
                      onPressed: () => Navigator.pop(sheet, false),
                    ),
                    const SizedBox(height: 8),
                    NouveauVineButton(
                      label: context.tr('放弃修改', 'Discard'),
                      secondary: true,
                      onPressed: () => Navigator.pop(sheet, true),
                    ),
                  ],
                ),
              ),
            ) ==
            true;
    if (mounted &&
        discard &&
        _epoch == widget.controller.aniListSession.epoch) {
      finishAniListRoute(context);
    }
  }

  String? _validationError() {
    final progress = _progress.wholeNumber;
    final volumes = _volumeValue;
    if (progress == null || volumes == null) {
      return context.tr(
        '请用非负整数填写进度，填 0 可重置。',
        'Enter whole numbers for progress. Use 0 to reset.',
      );
    }
    if (progress > _max && progress != _entry?.progress) {
      return context.isChinese
          ? '请输入 0 到 $_max 之间的进度'
          : 'Enter progress from 0 to $_max';
    }
    final limit = _totalVolumes ?? 999999;
    if (_manga && volumes > limit && volumes != _entry?.progressVolumes) {
      return context.isChinese
          ? '请输入 0 到 $limit 之间的卷数'
          : 'Enter volumes from 0 to $limit';
    }
    if (_notes.text.runes.length > 6000 && _notes.text != _entry?.notes) {
      return context.tr('笔记最多 6000 个字符', 'Keep notes within 6,000 characters.');
    }
    return _extras.error(context);
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = _validationError();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      _checkAccount();
      final native = _scale != AniListScoreScale.normalized;
      final saved = await widget.controller.saveAniListDraft(
        scoreFormat: _scale.format,
        media: widget.media,
        original: _entry,
        draft: AniListMediaListEntry(
          id: _entry?.id ?? 0,
          mediaId: widget.media.id,
          status: _status,
          progress: _progress.wholeNumber!,
          progressVolumes: _volumeValue!,
          score: !native && _score != _initialScore
              ? _score
              : _entry?.score ?? 0,
          viewerScore: native && _score != _initialScore
              ? _score
              : _entry?.viewerScore,
          notes: _notes.text,
          isPrivate: _private,
          repeat: _repeat,
          priority: _extras.priority.wholeNumber!,
          startedAt: _extras.started.value,
          completedAt: _extras.finished.value,
          hiddenFromStatusLists: _extras.hidden,
          customLists: Set.of(_extras.groups),
          advancedScores: Map.of(_extras.scores),
        ),
      );
      if (saved == null) {
        throw LocalizedStateError(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        );
      }
      if (!mounted) return;
      _checkAccount();
      if (finishAniListRoute(
        context,
        widget.media.copyWith(mediaListEntry: saved),
      )) {
        showSuccessToast(
          context,
          context.tr('已同步到 AniList', 'Synced with AniList'),
        );
      }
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
      child: _confirmation(
        (sheet) => Column(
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
    if (confirm != true ||
        !mounted ||
        _epoch != widget.controller.aniListSession.epoch) {
      return;
    }
    setState(() => _saving = true);
    try {
      _checkAccount();
      await widget.controller.deleteAniListEntry(entry);
      if (!mounted) return;
      _checkAccount();
      if (finishAniListRoute(
        context,
        widget.media.copyWith(clearEntry: true),
      )) {
        showSuccessToast(
          context,
          context.tr('已从 AniList 列表移除', 'Removed from your list'),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = aniListError(context, e);
          _saving = false;
        });
      }
    }
  }

  Widget _advancedFields() {
    final style = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NouveauButton(
          variant: NouveauButtonVariant.text,
          key: _optionsKey,
          alignment: AlignmentDirectional.centerStart,
          onPressed: _saving ? null : _toggleDetails,
          icon: Icon(
            _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
          ),
          label: Text(
            context.tr(
              '日期、优先级、分组与分项评分',
              'Dates, priority, lists and advanced scores',
            ),
          ),
        ),
        if (_expanded) ...[
          Text(
            context.tr('可留空不确定的年月日。', 'Leave any unknown date fields blank.'),
            style: style.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          _EntryDate(
            context.tr('开始日期', 'Start date'),
            _extras.started,
            _saving ? null : _changed,
          ),
          _EntryDate(
            context.tr('完成日期', 'Finish date'),
            _extras.finished,
            _saving ? null : _changed,
          ),
          const SizedBox(height: 16),
          _EntryCounter(
            label: context.tr('计划优先级', 'Priority'),
            decrease: context.tr('降低优先级', 'Lower priority'),
            increase: context.tr('提高优先级', 'Raise priority'),
            controller: _extras.priority,
            limit: 255,
            onChanged: _saving ? null : _changed,
          ),
          const SizedBox(height: 16),
          FutureBuilder<_ListOptions>(
            future: _options,
            builder: (context, state) {
              if (state.connectionState != ConnectionState.done) {
                return Semantics(
                  label: context.tr('正在加载列表设置', 'Loading list settings'),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NouveauSkeletonLine(fraction: .35, lineHeight: 42),
                      NouveauParagraphSkeleton(lines: 2),
                      SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          NouveauStreamingShimmer(
                            width: 78,
                            height: 28,
                            radius: 14,
                          ),
                          NouveauStreamingShimmer(
                            width: 66,
                            height: 28,
                            radius: 14,
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }
              if (state.hasError) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      aniListError(context, state.error!),
                      style: style.bodySmall,
                    ),
                    NouveauButton(
                      variant: NouveauButtonVariant.text,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(
                        context.tr('重试加载列表设置', 'Retry list settings'),
                      ),
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _options = _loadOptions();
                            }),
                    ),
                  ],
                );
              }
              return _CustomListsAndScores(
                options: state.requireData,
                extras: _extras,
                scale: _scale,
                onCreate: _saving
                    ? null
                    : () => _createGroup(state.requireData),
                onChanged: _saving ? null : _changed,
                onAverage: _saving
                    ? null
                    : (v) {
                        setState(() => _score = v);
                        showSuccessToast(
                          context,
                          context.tr(
                            '已填入总分，保存后同步',
                            'Overall score filled in. Save to sync.',
                          ),
                        );
                      },
              );
            },
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final text = Theme.of(context).textTheme;
    final local = widget.localEpisodeProgress;
    return PopScope<AniListMediaInfo?>(
      canPop: !_saving && !_dirty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: ExcludeFocus(
        excluding: _saving,
        child: AbsorbPointer(
          absorbing: _saving,
          child: NouveauGlassBottomSheet(
            showDragHandle: false,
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
                        enabled: !_saving,
                        label: st.labelFor(
                          media.kind,
                          chinese: context.isChinese,
                        ),
                        selected: _status == st,
                        onTap: () => _selectStatus(st),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _EntryCounter(
                  label: _manga
                      ? context.tr('阅读进度', 'Reading progress')
                      : context.tr('观看进度', 'Watch progress'),
                  decrease: context.tr('减少进度', 'Decrease progress'),
                  increase: context.tr('增加进度', 'Increase progress'),
                  controller: _progress,
                  limit: _total,
                  unit: _unit,
                  onChanged: _saving ? null : _changed,
                ),
                if (_manga) ...[
                  const SizedBox(height: 8),
                  _EntryCounter(
                    label: context.tr('已读卷数', 'Volumes read'),
                    decrease: context.tr('减少卷数', 'Decrease volumes'),
                    increase: context.tr('增加卷数', 'Increase volumes'),
                    controller: _volumes,
                    limit: _totalVolumes,
                    unit: context.tr('卷', 'vol'),
                    onChanged: _saving ? null : _changed,
                  ),
                ],
                if (local != null && local > _value && local <= _max)
                  NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: _saving
                        ? null
                        : () => setState(() => _setProgress(local)),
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
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _manga
                              ? context.tr('重读次数', 'Rereads')
                              : context.tr('重温次数', 'Rewatches'),
                          style: text.labelLarge,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            NouveauIconButton(
                              tooltip: context.tr('减少次数', 'Decrease repeats'),
                              onPressed: !_saving && _repeat > 0
                                  ? () => setState(() => _repeat--)
                                  : null,
                              icon: const Icon(Icons.remove_rounded),
                            ),
                            Text('$_repeat'),
                            NouveauIconButton(
                              tooltip: context.tr('增加次数', 'Increase repeats'),
                              onPressed: !_saving && _repeat < 1000
                                  ? () => setState(() => _repeat++)
                                  : null,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                AniListTrackingScore(
                  title: context.tr('我的评分', 'My score'),
                  scale: _scale,
                  value: _score,
                  onChanged: _saving ? null : (v) => setState(() => _score = v),
                ),
                const SizedBox(height: 4),
                NouveauEditorSurface(
                  height: null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: NouveauTextField(
                    controller: _notes,
                    enabled: !_saving,
                    minLines: 1,
                    maxLines: 5,
                    onChanged: (_) => _changed(),
                    style: text.bodyMedium,
                    variant: NouveauFieldStyle.embedded,
                    hint: context.tr('笔记（可选）', 'Notes (optional)'),
                  ),
                ),
                PrismListRow(
                  title: context.tr('私密记录', 'Private entry'),
                  subtitle: context.tr(
                    '仅自己可见，适用于本条记录',
                    'Only you can see this entry',
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  trailing: NouveauSwitch(
                    value: _private,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _private = v),
                  ),
                ),
                _advancedFields(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: NouveauFormMessage.error(_error!),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: NouveauVineButton(
                    onPressed: _saving || (_entry != null && !_dirty)
                        ? null
                        : _save,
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
                    NouveauButton(
                      variant: NouveauButtonVariant.text,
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
                                showSuccessToast(
                                  context,
                                  context.tr(
                                    '已发布到 AniList 公开动态',
                                    'Posted publicly on AniList',
                                  ),
                                );
                              }
                            },
                    ),
                    NouveauButton(
                      variant: NouveauButtonVariant.text,
                      onPressed: _saving ? null : _leave,
                      label: Text(context.tr('取消', 'Cancel')),
                    ),
                    if (_entry != null)
                      NouveauButton(
                        variant: NouveauButtonVariant.text,
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: _saving ? null : _delete,
                        destructive: true,
                        label: Text(context.tr('移出列表', 'Remove from list')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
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
      if (!mounted || _epoch != widget.controller.aniListSession.epoch) return;
      finishAniListRoute(context, true);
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
              child: NouveauTextField(
                controller: _textCtrl,
                focusNode: _focus,
                enabled: !_posting,
                autocorrect: !widget.privateMessage,
                maxLines: null,
                expands: true,
                style: textTheme.bodyMedium,
                variant: NouveauFieldStyle.embedded,
                hint: widget.privateMessage
                    ? context.tr('写下回复…', 'Write a reply…')
                    : widget.replyTo == null
                    ? context.tr(
                        '写下观影记录或感想（支持 Markdown）…',
                        'Share your thoughts… (Markdown supported)',
                      )
                    : context.tr('写下公开回复…', 'Write a public reply…'),
              ),
            ),
            AniListEditorTools(
              controller: widget.controller,
              editor: _textCtrl,
              focus: _focus,
              enabled: !_posting,
              privateMessage: widget.privateMessage,
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              NouveauFormMessage.error(_error!),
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
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: _posting ? null : () => Navigator.maybePop(context),
                label: Text(context.tr('取消', 'Cancel')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
