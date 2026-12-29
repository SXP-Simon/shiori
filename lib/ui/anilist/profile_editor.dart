import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';

import 'common.dart';
import 'detail_widgets.dart';
import 'editor_tools.dart';
import 'notification_types.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'profile_identity.dart';

part 'profile_settings.dart';

enum AniListEditTab { profile, preferences, notifications }

typedef _Field = AniListPreference;

Future<bool> openAniListEditor(
  BuildContext context,
  AppController controller, {
  AniListEditTab initial = AniListEditTab.profile,
}) async {
  final epoch = controller.aniListSession.epoch;
  final viewerId = controller.anilistUser?.id;
  if (viewerId == null || !controller.isAniListAuthenticated) return false;
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => AniListProfileEditor(
        controller: controller,
        viewerId: viewerId,
        epoch: epoch,
        initial: initial,
      ),
    ),
  );
  if (saved != true || controller.aniListSession.epoch != epoch) return false;
  if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
    showSuccessToast(context, context.tr('已保存到 AniList', 'Saved to AniList'));
  }
  return true;
}

/// Keep the route tied to the identity that opened it, including when a login
/// is replaced by another token for the same user.
class AniListProfileEditor extends StatelessWidget {
  const AniListProfileEditor({
    super.key,
    required this.controller,
    required this.viewerId,
    required this.epoch,
    this.initial = AniListEditTab.profile,
  });

  final AppController controller;
  final int viewerId;
  final int epoch;
  final AniListEditTab initial;

  bool get active =>
      controller.isAniListAuthenticated &&
      controller.aniListSession.epoch == epoch &&
      controller.anilistUser?.id == viewerId;

  @override
  Widget build(BuildContext context) {
    final title = context.tr('编辑资料', 'Edit profile');
    return ListenableBuilder(
      listenable: controller.aniListSession,
      builder: (context, _) {
        if (!active) {
          return AniListPageScaffold(
            title: title,
            child: NouveauCrestEmptyState(
              title: context.tr('账号已变更', 'Account changed'),
              subtitle: context.tr(
                '请从当前账号重新打开',
                'Reopen the editor from your account.',
              ),
              actionLabel: context.tr('返回', 'Back'),
              onAction: () => Navigator.maybePop(context),
            ),
          );
        }
        return AniListResource<AniListPreferences>(
          key: ValueKey((controller, epoch, viewerId)),
          controller: controller,
          load: () {
            if (!active) throw StateError('Account changed');
            return controller.anilist.fetchPreferences(
              token: controller.anilistToken,
              viewerId: viewerId,
            );
          },
          loading: _editorScaffold(context, tab: initial),
          errorBuilder: (_, error, retry) => AniListPageScaffold(
            title: title,
            child: AniListFailure(error, retry: retry),
          ),
          builder: (_, value, _) => _ProfileForm(route: this, initial: value),
        );
      },
    );
  }
}

double _inset(double width) => width > 744 ? (width - 712) / 2 : 16;

// Keep the app bar, selected segment and insets fixed across the first response.
Widget _editorScaffold(
  BuildContext context, {
  required AniListEditTab tab,
  ValueChanged<AniListEditTab>? onTab,
  VoidCallback? onSave,
  bool saving = false,
  ScrollController? scroll,
  List<Widget>? children,
}) {
  final loading = children == null;
  final small =
      MediaQuery.sizeOf(context).width <
      300 * (MediaQuery.textScalerOf(context).scale(16) / 16);
  final compact =
      MediaQuery.viewInsetsOf(context).bottom > 0 &&
      MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom <
          310;
  return AniListPageScaffold(
    title: small
        ? context.tr('编辑', 'Edit')
        : context.tr('编辑资料', 'Edit profile'),
    actions: [
      if (saving)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 18),
          child: SizedBox.square(
            dimension: 19,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        )
      else
        TextButton.icon(
          onPressed: onSave,
          icon: small ? null : const Icon(Icons.check_rounded, size: 18),
          label: Text(context.tr('保存', 'Save')),
        ),
    ],
    child: LayoutBuilder(
      builder: (context, box) {
        final inset = _inset(box.maxWidth);
        final tabs = AniListTabs(
          segmented: true,
          value: tab,
          values: {
            AniListEditTab.profile: context.tr('主页', 'Profile'),
            AniListEditTab.preferences: context.tr('偏好', 'Options'),
            AniListEditTab.notifications: context.tr('通知', 'Alerts'),
          },
          padding: EdgeInsets.fromLTRB(inset, 3, inset, 12),
          onChanged: onTab ?? (_) {},
        );
        final content = Column(
          children: [
            if (!compact && box.maxHeight > 190) tabs,
            Expanded(
              child: AbsorbPointer(
                absorbing: saving,
                child: ListView(
                  key: loading ? null : PageStorageKey(tab),
                  controller: scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(inset, 4, inset, 36),
                  children: [
                    if (!compact && box.maxHeight <= 190) tabs,
                    ...?children,
                    if (loading) ..._editorSkeleton(context, tab),
                  ],
                ),
              ),
            ),
          ],
        );
        if (!loading) return content;
        return Semantics(
          container: true,
          liveRegion: true,
          label: context.tr('正在加载资料', 'Loading profile'),
          excludeSemantics: true,
          child: ExcludeFocus(child: IgnorePointer(child: content)),
        );
      },
    ),
  );
}

List<Widget> _editorSkeleton(BuildContext context, AniListEditTab tab) {
  if (tab != AniListEditTab.profile) {
    final alerts = tab == AniListEditTab.notifications;
    return [
      if (alerts)
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: NouveauSkeletonLine(fraction: .92, lineHeight: 20),
        ),
      for (final count in (alerts ? const [1, 7, 4] : const [2, 2, 6])) ...[
        const NouveauSkeletonLine(fraction: .35, height: 18, lineHeight: 28),
        const SizedBox(height: 10),
        PrismGroupedCard(
          children: [
            for (var index = 0; index < count; index++)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: alerts && count > 1
                          ? NouveauSkeletonLine(
                              fraction: index.isEven ? .56 : .7,
                              lineHeight: 24,
                            )
                          : const NouveauParagraphSkeleton(lines: 2),
                    ),
                    const SizedBox(width: 16),
                    const NouveauStreamingShimmer(
                      width: 46,
                      height: 26,
                      radius: 16,
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
      ],
    ];
  }
  return [
    const AniListPanel(
      padding: EdgeInsets.all(16),
      child: Row(
        children: [
          NouveauStreamingShimmer(width: 62, height: 62, radius: 18),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              children: [
                NouveauSkeletonLine(fraction: .5, height: 18, lineHeight: 28),
                NouveauSkeletonLine(fraction: .32, lineHeight: 24),
              ],
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 20),
    PrismSectionHeader(
      icon: Icons.edit_note_rounded,
      title: _fieldName(context, _Field.about),
    ),
    const SizedBox(height: 9),
    AniListPanel(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
      child: Column(
        children: [
          const NouveauParagraphSkeleton(lines: 4),
          const SizedBox(height: 28),
          LayoutBuilder(
            builder: (context, box) => Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (
                  var i = 0;
                  i < (box.maxWidth / 42).floor().clamp(1, 7);
                  i++
                )
                  const NouveauStreamingShimmer(
                    width: 20,
                    height: 20,
                    radius: 6,
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: 22),
    PrismSectionHeader(
      icon: Icons.palette_outlined,
      title: _fieldName(context, _Field.profileColor),
    ),
    const SizedBox(height: 8),
    const NouveauSkeletonLine(fraction: .78, height: 10, lineHeight: 18),
    const SizedBox(height: 10),
    Wrap(
      spacing: 2,
      runSpacing: 6,
      children: [
        for (final _ in aniListProfileColors.keys)
          const Padding(
            padding: EdgeInsets.all(10),
            child: NouveauStreamingShimmer(width: 28, height: 28, radius: 14),
          ),
      ],
    ),
    const SizedBox(height: 22),
    const AniListPanel(child: NouveauParagraphSkeleton(lines: 4)),
  ];
}

class _ProfileForm extends StatefulWidget {
  const _ProfileForm({required this.route, required this.initial});
  final AniListProfileEditor route;
  final AniListPreferences initial;

  @override
  State<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<_ProfileForm> {
  late AniListEditTab _tab = widget.route.initial;
  late var _draft = AniListPreferenceDraft(widget.initial);
  late final _about = TextEditingController(
    text: _draft[_Field.about] as String?,
  );
  late final _badge = TextEditingController(
    text: _draft[_Field.donatorBadge] as String?,
  );
  final _focus = FocusNode();
  final _scroll = ScrollController();
  bool _saving = false;
  bool _asking = false;
  Object? _failure;
  AppController get _controller => widget.route.controller;
  bool get _current => mounted && widget.route.active;
  bool get _active => _current && ModalRoute.of(context)?.isCurrent == true;

  @override
  void dispose() {
    _about.dispose();
    _badge.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) {
    if (!_current || _saving) return;
    setState(() {
      change();
      _failure = null;
    });
  }

  Future<void> _leave() async {
    if (_asking || _saving || !_active) return;
    if (!_draft.changed) {
      Navigator.pop(context);
      return;
    }
    _asking = true;
    final discard = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('放弃未保存的修改？', 'Discard unsaved changes?'),
      titleIcon: Icons.edit_off_outlined,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NouveauVineButton(
              label: context.tr('继续编辑', 'Keep editing'),
              onPressed: () => Navigator.pop(sheet, false),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(context.tr('放弃修改', 'Discard changes')),
            ),
          ],
        ),
      ),
    );
    _asking = false;
    if (mounted && _active && discard == true) Navigator.pop(context);
  }

  Future<void> _resolve(AniListPreferenceConflict conflict) async {
    final epoch = widget.route.epoch;
    final current = conflict.current;
    if (!_draft.canRebaseOn(current)) {
      _failure = LocalizedStateError(
        'AniList 暂时无法提供你编辑的选项，草稿已保留。请稍后重试。',
        'Some edited options are unavailable. Your draft is still here. Try again later.',
      );
      return;
    }
    final keep = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('其他设备修改了资料', 'Profile changed elsewhere'),
      titleIcon: Icons.sync_problem_rounded,
      child: ListenableBuilder(
        listenable: _controller.aniListSession,
        builder: (sheet, _) {
          if (!_current || epoch != _controller.aniListSession.epoch) {
            return Text(
              sheet.tr('账号已变更，请关闭', 'Account changed. Close this sheet.'),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                sheet.tr(
                  '以下是 AniList 上的新内容。保留草稿后仍需再次点击保存。',
                  'AniList now has the values below. If you keep your draft, review it and tap Save again.',
                ),
              ),
              for (final field in conflict.fields)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: AniListPanel(
                    child: Text(
                      '${_fieldName(sheet, field)}\n${_describe(sheet, field, current.values[field])}',
                      maxLines: 10,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              NouveauVineButton(
                label: sheet.tr('保留我的草稿', 'Keep my draft'),
                onPressed: () => Navigator.pop(sheet, true),
              ),
              TextButton(
                onPressed: () => Navigator.pop(sheet, false),
                child: Text(sheet.tr('采用线上值', 'Use online values')),
              ),
            ],
          );
        },
      ),
    );
    if (keep == null || !_current) return;
    setState(() {
      final next = _draft.rebase(current);
      if (!keep) {
        for (final field in conflict.fields) {
          final latest = current.values[field];
          if (latest != null && field.flagKey == null) next.set(field, latest);
        }
      }
      _draft = next;
      _about.text = _draft[_Field.about] as String? ?? '';
      _badge.text = _draft[_Field.donatorBadge] as String? ?? '';
    });
  }

  Future<void> _save() async {
    if (_saving || !_draft.changed || !_active) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _failure = null;
      _saving = true;
    });
    try {
      final saved = await _controller.anilist.savePreferences(
        token: _controller.anilistToken,
        draft: _draft,
        isActive: () => _current,
      );
      if (!mounted || !_current) return;
      // Some account options are restricted by AniList. Don't discard an
      // unsaved field when the server silently ignores it.
      if (!_draft.appliedTo(saved)) {
        // For a partial write, accepted fields now have a new baseline.
        // Reverting one must send its original value on the next save.
        if (_draft.canRebaseOn(saved)) {
          _draft = _draft.rebase(saved);
          _about.text = _draft[_Field.about] as String? ?? '';
          _badge.text = _draft[_Field.donatorBadge] as String? ?? '';
        }
        _failure = LocalizedStateError(
          '部分修改没有生效，请核对后重试。草稿已保留。',
          'Some changes did not take effect. Your draft is still here.',
        );
        return;
      }
      finishAniListRoute(context, true);
    } on AniListPreferenceConflict catch (conflict) {
      if (_active) {
        setState(() => _saving = false);
        await _resolve(conflict);
      }
    } catch (error) {
      if (_current) _failure = error;
    } finally {
      if (_current) {
        setState(() => _saving = false);
        // The user can save from any scroll position. Reveal the live error.
        if (_failure != null && _scroll.hasClients) _scroll.jumpTo(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: !_draft.changed && !_saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: _editorScaffold(
        context,
        tab: _tab,
        onTab: (tab) {
          FocusScope.of(context).unfocus();
          setState(() => _tab = tab);
        },
        saving: _saving,
        onSave: _draft.changed ? _save : null,
        scroll: _scroll,
        children: [
          if (_failure != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  aniListError(context, _failure!),
                  style: TextStyle(color: context.nouveau.scheme.error),
                ),
              ),
            ),
          ...switch (_tab) {
            AniListEditTab.profile => _profile(context),
            AniListEditTab.preferences => _preferences(context),
            AniListEditTab.notifications => _notifications(context),
          },
        ],
      ),
    );
  }

  List<Widget> _profile(BuildContext context) {
    final palette = context.nouveau;
    final text = Theme.of(context).textTheme;
    final color = _draft[_Field.profileColor] as String? ?? '';
    void updateBio() => _change(() => _draft.set(_Field.about, _about.text));
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: palette.hairline),
    );
    return [
      AniListIdentityCard(
        user: _draft.base.viewer,
        profileColor: color,
        badge: _badge.text,
        showBanner: false,
      ),
      const SizedBox(height: 20),
      PrismSectionHeader(
        icon: Icons.edit_note_rounded,
        title: context.tr('个人简介', 'About'),
      ),
      const SizedBox(height: 9),
      AniListPanel(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
        child: Column(
          children: [
            TextField(
              key: const ValueKey('anilist-about'),
              controller: _about,
              focusNode: _focus,
              minLines: 4,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              onChanged: (_) => updateBio(),
              enabled: !_saving,
              decoration: InputDecoration(
                hintText: context.tr(
                  '写下想让访客看到的内容…',
                  'Tell visitors a little about yourself…',
                ),
                hintMaxLines: 3,
                contentPadding: const EdgeInsets.all(12),
                border: border,
                enabledBorder: border,
                focusedBorder: border.copyWith(
                  borderSide: BorderSide(color: palette.scheme.primary),
                ),
              ),
            ),
            AniListEditorTools(
              controller: _controller,
              editor: _about,
              focus: _focus,
              privateMessage: true,
              enabled: !_saving,
              onChanged: updateBio,
            ),
          ],
        ),
      ),
      if (_draft.base.supporter && _draft[_Field.donatorBadge] != null) ...[
        const SizedBox(height: 18),
        TextField(
          controller: _badge,
          maxLength: 24,
          enabled: !_saving,
          onChanged: (v) => _change(() => _draft.set(_Field.donatorBadge, v)),
          decoration: InputDecoration(
            labelText: _fieldName(context, _Field.donatorBadge),
          ),
        ),
      ],
      if (_draft[_Field.profileColor] != null) ...[
        const SizedBox(height: 22),
        PrismSectionHeader(
          icon: Icons.palette_outlined,
          title: _fieldName(context, _Field.profileColor),
        ),
        const SizedBox(height: 8),
        Text(
          context.tr(
            '同步到 AniList 主页，Shiori 的本地主题保持不变。',
            'Changes your AniList profile. Your Shiori theme stays the same.',
          ),
          style: text.bodySmall?.copyWith(
            color: palette.scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 2,
          runSpacing: 6,
          children: [
            for (final key in {
              ...aniListProfileColors.keys,
              if (aniListProfileColor(
                    _draft.base.values[_Field.profileColor] as String,
                  ) !=
                  null)
                _draft.base.values[_Field.profileColor] as String,
            })
              _ProfileSwatch(
                color: key,
                selected: key == color,
                onTap: () =>
                    _change(() => _draft.set(_Field.profileColor, key)),
              ),
          ],
        ),
      ],
      const SizedBox(height: 22),
      PrismGroupedCard(
        children: [
          _website(
            context,
            'profile',
            context.tr('更换头像或横幅', 'Avatar and banner'),
            Icons.add_photo_alternate_outlined,
          ),
          _website(
            context,
            'account',
            context.tr('用户名与账号隐私', 'Username and privacy'),
            Icons.manage_accounts_outlined,
          ),
        ],
      ),
    ];
  }
}

Widget _website(
  BuildContext context,
  String page,
  String label,
  IconData icon,
) => PrismListRow(
  leading: PrismGlyphBadge(icon: icon),
  title: label,
  subtitle: context.tr('在 AniList 官网设置', 'Manage on AniList'),
  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
  onTap: () => ShioriShare.openWithFeedback(
    context,
    'https://anilist.co/settings/$page',
  ),
);

class _ProfileSwatch extends StatelessWidget {
  const _ProfileSwatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final String color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatch = aniListProfileColor(color)!;
    final ink = swatch.computeLuminance() > .179 ? Colors.black : Colors.white;
    return Semantics(
      selected: selected,
      child: IconButton(
        padding: const EdgeInsets.all(4),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        onPressed: onTap,
        tooltip: _colorName(context, color),
        icon: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              width: 1.6,
              color: selected ? context.nouveau.accentInk : Colors.transparent,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: CircleAvatar(
              radius: 14,
              backgroundColor: swatch,
              child: selected
                  ? Icon(Icons.check_rounded, size: 19, color: ink)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
