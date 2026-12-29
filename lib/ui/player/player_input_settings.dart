import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/player_inputs.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/player/player_key_label.dart';

String _name(BuildContext context, PlayerCommand command) => switch (command) {
  PlayerCommand.toggle => context.tr('播放 / 暂停', 'Play / pause'),
  PlayerCommand.play => context.tr('播放', 'Play'),
  PlayerCommand.pause => context.tr('暂停', 'Pause'),
  PlayerCommand.backward => context.tr('后退', 'Seek back'),
  PlayerCommand.forward => context.tr('快进', 'Seek forward'),
  PlayerCommand.skipSection => context.tr('跳过提示操作', 'Skip prompt action'),
  PlayerCommand.next => context.tr('下一集', 'Next episode'),
  PlayerCommand.louder => context.tr('提高音量', 'Volume up'),
  PlayerCommand.quieter => context.tr('降低音量', 'Volume down'),
  PlayerCommand.mute => context.tr('切换静音', 'Toggle mute'),
  PlayerCommand.slower => context.tr('降低倍速', 'Slow down'),
  PlayerCommand.normal => context.tr('恢复原速', 'Reset speed'),
  PlayerCommand.faster => context.tr('提高倍速', 'Speed up'),
  PlayerCommand.fullscreen => context.tr('切换全屏', 'Toggle fullscreen'),
  PlayerCommand.exitFullscreen => context.tr('退出全屏', 'Exit fullscreen'),
  PlayerCommand.info => context.tr('播放信息', 'Player info'),
  PlayerCommand.lock => context.tr('锁定 / 解锁', 'Lock / unlock'),
};

String _zone(BuildContext context, TapZone zone) => switch (zone) {
  TapZone.left => context.tr('双击左侧', 'Double-tap left'),
  TapZone.center => context.tr('双击中间', 'Double-tap center'),
  TapZone.right => context.tr('双击右侧', 'Double-tap right'),
  TapZone.mouse => context.tr('鼠标双击', 'Mouse double-click'),
};

Future<void> showPlayerInputSettings(
  BuildContext context,
  LocalShelfStore store,
) {
  return showNouveauGlassBottomSheet<void>(
    context: context,
    title: context.tr('快捷键与手势', 'Shortcuts & gestures'),
    titleIcon: Icons.tune_rounded,
    child: _InputSettings(store),
    footer: Builder(
      builder: (sheet) => NouveauVineButton(
        label: sheet.tr('完成', 'Done'),
        onPressed: () => Navigator.pop(sheet),
      ),
    ),
  );
}

class _InputSettings extends StatefulWidget {
  const _InputSettings(this.store);
  final LocalShelfStore store;

  @override
  State<_InputSettings> createState() => _InputSettingsState();
}

class _InputSettingsState extends State<_InputSettings> {
  bool _gestures = false;

  Future<void> _save(PlayerInputs inputs, String message) async {
    try {
      await widget.store.savePlayerInputs(inputs);
      if (mounted) showSuccessToast(context, message);
    } catch (_) {
      if (!mounted) return;
      showErrorToast(
        context,
        context.tr('保存失败，请重试', 'Could not save changes. Try again.'),
      );
    }
  }

  Future<void> _reset() async {
    final confirmed = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('恢复全部默认设置？', 'Restore all defaults?'),
      titleIcon: Icons.restore_rounded,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              sheet.tr(
                '自定义快捷键和手势都会重置。',
                'This resets all custom shortcuts and gestures.',
              ),
            ),
            const SizedBox(height: 16),
            NouveauVineButton(
              label: sheet.tr('确认恢复', 'Restore defaults'),
              onPressed: () => Navigator.pop(sheet, true),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheet),
              child: Text(sheet.tr('取消', 'Cancel')),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _save(
        PlayerInputs.defaults,
        context.tr('已恢复默认快捷键和手势', 'Default controls restored'),
      );
    }
  }

  Future<void> _edit(PlayerInputs inputs, PlayerCommand command) async {
    final keys = await showNouveauGlassBottomSheet<List<PlayerKey>>(
      context: context,
      title: _name(context, command),
      titleIcon: Icons.keyboard_rounded,
      child: _KeyEditor(inputs: inputs, command: command),
    );
    if (keys != null && mounted) {
      final action = _name(context, command);
      await _save(
        inputs.rebind(command, keys),
        keys.isEmpty
            ? context.tr('已停用「$action」的快捷键', 'Shortcuts disabled for $action')
            : context.tr('已更新「$action」的快捷键', 'Shortcuts updated for $action'),
      );
    }
  }

  Widget _shortcuts(PlayerInputs inputs) {
    Widget group(String title, IconData icon, List<PlayerCommand> commands) =>
        PrismGroupedCard(
          header: PrismSectionHeader(title: title, icon: icon),
          children: [
            for (final command in commands)
              PrismListRow(
                title: _name(context, command),
                subtitle: inputs.keys(command).isEmpty
                    ? context.tr('已禁用', 'Disabled')
                    : inputs
                          .keys(command)
                          .map((k) => k.label(context))
                          .join('  /  '),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () => _edit(inputs, command),
              ),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(
            '点选动作，用实体键盘录入快捷键。仅在播放器获得焦点时生效。',
            'Choose an action and press keys on a hardware keyboard. Shortcuts work while the player has focus.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        group(
          context.tr('播放与跳转', 'Playback'),
          Icons.play_circle_outline_rounded,
          const [
            PlayerCommand.toggle,
            PlayerCommand.backward,
            PlayerCommand.forward,
            PlayerCommand.skipSection,
            PlayerCommand.next,
            PlayerCommand.play,
            PlayerCommand.pause,
          ],
        ),
        const SizedBox(height: 18),
        group(
          context.tr('音量与倍速', 'Volume & speed'),
          Icons.speed_rounded,
          const [
            PlayerCommand.louder,
            PlayerCommand.quieter,
            PlayerCommand.mute,
            PlayerCommand.slower,
            PlayerCommand.normal,
            PlayerCommand.faster,
          ],
        ),
        const SizedBox(height: 18),
        group(
          context.tr('画面与控制', 'Display & controls'),
          Icons.fullscreen_rounded,
          const [
            PlayerCommand.fullscreen,
            PlayerCommand.exitFullscreen,
            PlayerCommand.info,
            PlayerCommand.lock,
          ],
        ),
      ],
    );
  }

  Widget _option<T>({
    required String title,
    required IconData icon,
    required T selected,
    required List<T> values,
    required String Function(T) label,
    required PlayerInputs Function(T) change,
  }) => PrismListRow(
    title: title,
    leading: PrismGlyphBadge(icon: icon),
    subtitle: label(selected),
    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
    onTap: () async {
      final picked = await showNouveauGlassBottomSheet<T>(
        context: context,
        title: title,
        titleIcon: icon,
        child: Builder(
          builder: (sheet) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final value in values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: NouveauSelectOptionTile<T>(
                    option: NouveauSelectOption(
                      value: value,
                      label: label(value),
                      icon: icon,
                    ),
                    selected: value == selected,
                    onTap: () => Navigator.pop(sheet, value),
                  ),
                ),
            ],
          ),
        ),
      );
      if (picked != null && mounted && picked != selected) {
        await _save(change(picked), '$title · ${label(picked)}');
      }
    },
  );

  Widget _gestureOptions(PlayerInputs inputs) => PrismGroupedCard(
    children: [
      for (final zone in TapZone.values)
        _option<DoubleTapAction>(
          title: _zone(context, zone),
          icon: zone == TapZone.mouse
              ? Icons.mouse_outlined
              : Icons.touch_app_outlined,
          selected: inputs.tap(zone),
          values: DoubleTapAction.values,
          label: (action) => switch (action) {
            DoubleTapAction.toggle => _name(context, PlayerCommand.toggle),
            DoubleTapAction.backward => _name(context, PlayerCommand.backward),
            DoubleTapAction.forward => _name(context, PlayerCommand.forward),
            DoubleTapAction.fullscreen => _name(
              context,
              PlayerCommand.fullscreen,
            ),
            DoubleTapAction.none => context.tr('无操作', 'Do nothing'),
          },
          change: (value) => inputs.gestures(taps: {zone: value}),
        ),
      _option<int>(
        title: context.tr('双击与按键跳转', 'Tap & key seek step'),
        icon: Icons.fast_forward_rounded,
        selected: inputs.seekSeconds,
        values: PlayerInputs.seekOptions,
        label: (value) => context.tr('$value 秒', '$value seconds'),
        change: (value) => inputs.gestures(seconds: value),
      ),
      _option<double>(
        title: context.tr('长按倍速', 'Hold speed'),
        icon: Icons.speed_rounded,
        selected: inputs.holdRate,
        values: PlayerInputs.holdOptions,
        label: (value) => switch (value) {
          0 => context.tr('自动加速', 'Adaptive'),
          < 0 => context.tr('已禁用', 'Disabled'),
          _ => '$value×',
        },
        change: (value) => inputs.gestures(rate: value),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.store.playerInputs,
    builder: (_, inputs, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: PrismSegmentedPill<bool>(
              selected: _gestures,
              options: [
                PillOption(value: false, label: context.tr('快捷键', 'Shortcuts')),
                PillOption(value: true, label: context.tr('手势', 'Gestures')),
              ],
              onChanged: (v) => setState(() => _gestures = v),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_gestures) _gestureOptions(inputs) else _shortcuts(inputs),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _reset,
          icon: const Icon(Icons.restore_rounded),
          label: Text(context.tr('全部恢复默认', 'Reset all')),
        ),
      ],
    ),
  );
}

class _KeyEditor extends StatefulWidget {
  const _KeyEditor({required this.inputs, required this.command});
  final PlayerInputs inputs;
  final PlayerCommand command;

  @override
  State<_KeyEditor> createState() => _KeyEditorState();
}

class _KeyEditorState extends State<_KeyEditor> {
  late final _keys = widget.inputs.keys(widget.command).toSet();
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _change(VoidCallback edit) {
    setState(edit);
    _focus.requestFocus();
  }

  KeyEventResult _record(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && !event.synthesized) {
      final key = PlayerKey.capture(event.logicalKey);
      if (key != null) setState(() => _keys.add(key));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = <String>[];
    for (final key in _keys) {
      final owner = widget.inputs.owner(key);
      if (owner == null || owner == widget.command) continue;
      final label = key.label(context);
      final action = _name(context, owner);
      conflicts.add(
        context.tr(
          '将从「$action」移除 $label',
          '$label will be removed from “$action”.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _record,
          child: Builder(
            builder: (context) {
              final listening = Focus.of(context).hasPrimaryFocus;
              final palette = context.nouveau;
              return InkWell(
                canRequestFocus: false,
                onTap: _focus.requestFocus,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: palette.accentFill,
                    border: Border.all(
                      color: listening ? palette.accentInk : palette.hairline,
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    listening
                        ? context.tr(
                            '按下单键或组合键，可连续添加多个',
                            'Press a key or combination. Press another to add more.',
                          )
                        : context.tr('点此录入快捷键', 'Tap to record keys'),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (_keys.isEmpty)
          Text(
            context.tr(
              '保存后将禁用此动作的快捷键',
              'Saving will disable shortcuts for this action.',
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final key in _keys)
                InputChip(
                  label: Text(key.label(context)),
                  onDeleted: () => _change(() => _keys.remove(key)),
                ),
            ],
          ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => _change(_keys.clear),
              child: Text(context.tr('清空', 'Clear')),
            ),
            TextButton(
              onPressed: () => _change(
                () => _keys
                  ..clear()
                  ..addAll(widget.command.defaults),
              ),
              child: Text(context.tr('恢复默认', 'Reset action')),
            ),
          ],
        ),
        if (conflicts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              conflicts.join('\n'),
              style: TextStyle(color: context.nouveau.scheme.error),
            ),
          ),
        NouveauVineButton(
          label: conflicts.isEmpty
              ? context.tr('保存', 'Save')
              : context.tr('替换并保存', 'Replace & save'),
          onPressed: () => Navigator.pop(context, _keys.toList()),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('取消', 'Cancel')),
        ),
      ],
    );
  }
}
