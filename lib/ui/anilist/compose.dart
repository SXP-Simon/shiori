part of 'community.dart';

/// Long reviews and forum posts need a full, keyboard-resizable page. Short
/// replies continue to use the lightweight composer in anilist_sheets.dart.
class _CommunityEditor extends StatefulWidget {
  const _CommunityEditor({
    required this.controller,
    this.reviewMedia,
    this.previous,
    this.threadMediaId,
    this.category = '',
  });
  final AppController controller;
  final AniListRef? reviewMedia;
  final AniListReview? previous;
  final int? threadMediaId;
  final String category;

  @override
  State<_CommunityEditor> createState() => _CommunityEditorState();
}

class _CommunityEditorState extends State<_CommunityEditor> {
  final _heading = TextEditingController();
  final _body = TextEditingController();
  final _focus = FocusNode();
  late final int _epoch;
  late int _score;
  late bool _private;
  late String _category;
  bool _saving = false;
  String? _error;
  bool get _review => widget.reviewMedia != null;
  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _epoch = controller.aniListSession.epoch;
    controller.aniListSession.addListener(_onSession);
    final old = widget.previous;
    _heading.text = old?.summary ?? '';
    _body.text = old?.rawBody ?? '';
    _score = old?.score.clamp(0, 100) ?? 0;
    _private = old?.isPrivate ?? true;
    _category = widget.category;
  }

  bool get _changed =>
      _heading.text != (widget.previous?.summary ?? '') ||
      _body.text != (widget.previous?.rawBody ?? '') ||
      _score != (widget.previous?.score ?? 0) ||
      _private != (widget.previous?.isPrivate ?? true);

  void _onSession() {
    if (_epoch != controller.aniListSession.epoch) {
      controller.aniListSession.removeListener(_onSession);
      _heading.clear();
      _body.clear();
      setState(() {});
    }
  }

  @override
  void dispose() {
    controller.aniListSession.removeListener(_onSession);
    _focus.dispose();
    _heading.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    if (_saving) return;
    final discard = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('放弃未保存的修改？', 'Discard unsaved changes?'),
      titleIcon: Icons.edit_note_rounded,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NouveauVineButton(
              label: context.tr('继续编辑', 'Keep editing'),
              onPressed: () => Navigator.pop(sheet, false),
            ),
            const SizedBox(height: 10),
            NouveauVineButton(
              label: context.tr('放弃修改', 'Discard'),
              secondary: true,
              onPressed: () => Navigator.pop(sheet, true),
            ),
          ],
        ),
      ),
    );
    if (mounted && discard == true) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_heading.text.trim().isEmpty || _body.text.trim().isEmpty) {
      setState(
        () => _error = _review
            ? context.tr('请填写摘要和正文', 'Add a summary and a review')
            : context.tr('请填写标题和正文', 'Enter a title and a message'),
      );
      return;
    }
    if (!_review && _category.isEmpty) {
      setState(
        () => _error = context.tr('请选择讨论分类', 'Select a thread category'),
      );
      return;
    }
    if (_epoch != controller.aniListSession.epoch ||
        !controller.isAniListAuthenticated) {
      setState(
        () => _error = context.tr(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final int id;
      if (_review) {
        final result = await controller.anilist.saveReview(
          token: controller.anilistToken,
          mediaId: widget.reviewMedia!.id,
          id: widget.previous?.id,
          summary: _heading.text,
          body: _body.text,
          score: _score,
          isPrivate: _private,
        );
        controller.aniListSession.recordReview(result, _epoch, edited: true);
        id = result.id;
      } else {
        id = await controller.anilist.createThread(
          token: controller.anilistToken,
          categoryId: int.parse(_category),
          mediaId: widget.threadMediaId,
          title: _heading.text,
          body: _body.text,
        );
        controller.aniListSession.threadsChanged(_epoch);
      }
      if (!mounted) return;
      if (controller.aniListSession.epoch != _epoch) {
        throw LocalizedStateError(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        );
      }
      Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = aniListError(context, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_epoch != controller.aniListSession.epoch) {
      return AniListPageScaffold(
        title: context.tr('编辑', 'Edit'),
        child: Center(
          child: Text(
            context.tr(
              '账号已变更，请重新打开',
              'Your account changed. Reopen this page.',
            ),
          ),
        ),
      );
    }
    final theme = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final title = _review
        ? widget.previous == null
              ? context.tr('写长评', 'Write a review')
              : context.tr('编辑长评', 'Edit review')
        : context.tr('发起讨论', 'New thread');
    return PopScope<int>(
      canPop: !_saving && !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: AniListPageScaffold(
        title: title,
        child: LayoutBuilder(
          builder: (context, box) {
            final inset = aniListInset(
              box.maxWidth,
            ).clamp((box.maxWidth - 740) / 2, double.infinity);
            return ListView(
              padding: EdgeInsets.fromLTRB(inset, 10, inset, 36),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (_review) ...[
                  Text(widget.reviewMedia!.name, style: theme.titleMedium),
                  const SizedBox(height: 14),
                ] else ...[
                  Wrap(
                    children: [
                      AniListPicker(
                        title: context.tr('讨论分类', 'Category'),
                        icon: Icons.forum_outlined,
                        selected: _category,
                        values: {
                          ..._forumCategories(context),
                          '': context.tr('选择分类', 'Choose a category'),
                        },
                        onChanged: (v) => setState(() => _category = v),
                      ),
                    ],
                  ),
                  if (widget.threadMediaId != null)
                    Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        context.tr(
                          '讨论将同时关联到当前作品。',
                          'This thread will also appear on the title’s page.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                ],
                NouveauPillFieldSurface(
                  child: TextField(
                    key: const ValueKey('anilist-heading'),
                    controller: _heading,
                    enabled: !_saving,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      hintText: _review
                          ? context.tr(
                              '一句话概括这篇长评',
                              'Summarize your review in a sentence',
                            )
                          : context.tr('讨论标题', 'Thread title'),
                      border: InputBorder.none,
                      isDense: true,
                      filled: false,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                NouveauEditorSurface(
                  height: (box.maxHeight * .42).clamp(176.0, 420.0),
                  child: TextField(
                    key: const ValueKey('anilist-body'),
                    controller: _body,
                    focusNode: _focus,
                    enabled: !_saving,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: context.tr(
                        '正文，支持 AniList Markdown',
                        'Write a message using AniList Markdown',
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      filled: false,
                    ),
                  ),
                ),
                AniListEditorTools(
                  controller: controller,
                  editor: _body,
                  focus: _focus,
                  enabled: !_saving,
                  onChanged: () => setState(() {}),
                ),
                Text(
                  (context.isChinese
                      ? '${_body.text.characters.length} 字符'
                      : '${_body.text.characters.length} characters'),
                  style: theme.labelSmall,
                  textAlign: TextAlign.end,
                ),
                if (_review) ...[
                  Text(
                    (context.isChinese
                        ? '我的评分 · $_score / 100'
                        : 'My score · $_score / 100'),
                    style: theme.labelLarge,
                  ),
                  Slider(
                    value: _score.toDouble(),
                    max: 100,
                    divisions: 100,
                    label: '$_score',
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _score = v.round()),
                  ),
                  PrismListRow(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    title: context.tr('仅自己可见', 'Only me'),
                    subtitle: _private
                        ? context.tr(
                            '保存为 AniList 私密长评',
                            'Save as a private review on AniList',
                          )
                        : context.tr(
                            '这篇长评将公开显示在 AniList',
                            'This review will be public on AniList',
                          ),
                    trailing: Switch.adaptive(
                      value: _private,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _private = v),
                    ),
                  ),
                ],
                if (_error != null)
                  Text(
                    _error!,
                    style: theme.bodySmall?.copyWith(color: scheme.error),
                  ),
                const SizedBox(height: 14),
                NouveauVineButton(
                  onPressed: _saving ? null : _save,
                  icon: _review && _private
                      ? Icons.lock_outline_rounded
                      : Icons.send_outlined,
                  label: _saving
                      ? context.tr('保存中…', 'Saving…')
                      : _review
                      ? _private
                            ? context.tr('保存私密长评', 'Save private review')
                            : context.tr('公开发布长评', 'Publish review')
                      : context.tr('公开发布讨论', 'Publish thread'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<int?> _editReview(
  BuildContext context,
  AppController controller,
  AniListRef media, {
  int? reviewId,
}) async {
  if (!await requireAniListAccount(context, controller) || !context.mounted) {
    return null;
  }
  final epoch = controller.aniListSession.epoch;
  final viewer = controller.anilistUser?.id;
  if (viewer == null) return null;
  try {
    final previous = await controller.anilist.findMyReview(
      token: controller.anilistToken,
      userId: viewer,
      mediaId: media.id,
    );
    if (!context.mounted || controller.aniListSession.epoch != epoch) {
      return null;
    }
    if (reviewId != null && previous?.id != reviewId) {
      throw LocalizedStateError(
        '找不到原长评，请刷新后重试',
        'Review not found. Refresh and try again.',
      );
    }
    if (previous?.reviewBlocked == true) {
      throw LocalizedStateError(
        '这部作品暂不接受长评',
        'This title isn’t accepting reviews.',
      );
    }
    return await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _CommunityEditor(
          controller: controller,
          reviewMedia: media,
          previous: previous,
        ),
      ),
    );
  } catch (e) {
    if (context.mounted) aniListToast(context, aniListError(context, e));
    return null;
  }
}
