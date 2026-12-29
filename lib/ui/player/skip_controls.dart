import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/section_skip.dart';

/// All skip messages occupy the same small area, outside the caption band.
/// A passive acknowledgement never consumes a tap on the video.
class CinemaSkipHint extends StatelessWidget {
  const CinemaSkipHint({
    super.key,
    required this.prompt,
    required this.onActivate,
    required this.onDismiss,
  });

  final SkipPrompt prompt;
  final VoidCallback onActivate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final kind = switch (prompt.kind) {
      SectionKind.opening => context.tr('片头', 'intro'),
      SectionKind.ending => context.tr('片尾', 'ending'),
      SectionKind.ad => context.tr('广告', 'ad'),
      null => '',
    };
    final seconds = prompt.seconds;
    final (label, action, icon) = switch (prompt.notice) {
      SkipNotice.offer => (
        context.tr('跳过$kind', 'Skip $kind'),
        null,
        Icons.fast_forward_rounded,
      ),
      SkipNotice.countdown => (
        context.tr('$seconds 秒后跳过$kind', 'Skipping $kind in ${seconds}s'),
        context.tr('取消', 'Cancel'),
        null,
      ),
      SkipNotice.undo => (
        context.tr('已跳过$kind', 'Skipped $kind'),
        context.tr('撤销', 'Undo'),
        null,
      ),
      SkipNotice.filtered => (
        context.tr('已过滤广告', 'Ad filtered'),
        null,
        Icons.check_rounded,
      ),
      SkipNotice.forwarded => (
        context.tr('前进 $seconds 秒', 'Forward ${seconds}s'),
        null,
        Icons.fast_forward_rounded,
      ),
    };
    final interactive = action != null || prompt.notice == SkipNotice.offer;
    final accent = context.nouveau.cinemaAccent;
    const text = TextStyle(
      fontFamilyFallback: kNouveauCjkFallback,
      fontSize: 12,
      color: Colors.white,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final dismiss = prompt.notice == SkipNotice.countdown;
    return IgnorePointer(
      ignoring: !interactive,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: !interactive
              ? null
              : dismiss
              ? onDismiss
              : onActivate,
          child: Container(
            constraints: BoxConstraints(minHeight: interactive ? 44 : 32),
            padding: const EdgeInsets.symmetric(vertical: 4),
            alignment: Alignment.center,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: StadiumBorder(
                  side: BorderSide(color: Colors.white.withValues(alpha: .2)),
                ),
                color: const Color(0xC511141B),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, color: accent, size: 16),
                      const SizedBox(width: 5),
                    ],
                    Text(label, style: text, maxLines: 1),
                    if (action != null) ...[
                      const SizedBox(width: 10),
                      Text(action, style: text.copyWith(color: accent)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SkipSettingsPanel extends StatefulWidget {
  const SkipSettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final ValueListenable<SkipSettings> settings;
  final ValueChanged<SkipSettings> onChanged;

  @override
  State<SkipSettingsPanel> createState() => _SkipSettingsPanelState();
}

class _SkipSettingsPanelState extends State<SkipSettingsPanel> {
  int? _drag;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.settings,
    builder: (context, settings, _) {
      final accent = context.nouveau.cinemaAccent;
      final seconds = _drag ?? settings.forwardSeconds;
      const label = TextStyle(
        color: Colors.white,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: kNouveauCjkFallback,
      );
      const note = TextStyle(
        color: Colors.white70,
        fontSize: 12,
        height: 1.5,
        fontFamilyFallback: kNouveauCjkFallback,
      );
      void forward(int value) {
        setState(() => _drag = null);
        widget.onChanged(settings.copyWith(forwardSeconds: value));
      }

      Widget toggle(
        String title,
        String help,
        bool value,
        ValueChanged<bool> changed,
      ) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: label),
        subtitle: Text(help, style: note),
        activeThumbColor: accent,
        value: value,
        onChanged: changed,
      );

      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.fast_forward_rounded, color: accent, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('跳过设置', 'Skip settings'),
                      style: label.copyWith(fontSize: 16),
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('关闭', 'Close'),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(context.tr('片头片尾', 'Intros and endings'), style: label),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final (mode, name) in [
                    (SkipMode.off, context.tr('关闭', 'Off')),
                    (SkipMode.prompt, context.tr('仅提示', 'Ask')),
                    (SkipMode.automatic, context.tr('自动跳过', 'Auto-skip')),
                  ])
                    ChoiceChip(
                      label: Text(name),
                      showCheckmark: false,
                      selected: settings.songs == mode,
                      selectedColor: accent,
                      labelStyle: label.copyWith(
                        fontSize: 13,
                        color: settings.songs == mode
                            ? Colors.black
                            : Colors.white,
                      ),
                      onSelected: (_) =>
                          widget.onChanged(settings.copyWith(songs: mode)),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(
                  '优先使用视频章节和片源标记。自动跳过前有 5 秒可取消，只有时长线索时仅提示。',
                  'Uses chapters and source markers first. You have 5 seconds to cancel. Length estimates only show a button.',
                ),
                style: note,
              ),
              const Divider(color: Colors.white12, height: 22),
              toggle(
                context.tr('补充社区时间点', 'Community timings'),
                context.tr(
                  '在线播放时向 AniSkip 查询，只发送 MyAnimeList 编号、集数和视频时长。',
                  'For online playback, share only the MyAnimeList ID, episode number and duration with AniSkip.',
                ),
                settings.community,
                (v) => widget.onChanged(settings.copyWith(community: v)),
              ),
              toggle(
                context.tr('过滤 HLS 广告', 'Filter HLS ads'),
                context.tr(
                  '下次打开订阅源时过滤已确认的插播。保留原时间轴时可点提示跳过。',
                  'Applies the next time you open a subscription stream. When the timeline must stay intact, tap to skip marked ads.',
                ),
                settings.filterAds,
                (v) => widget.onChanged(settings.copyWith(filterAds: v)),
              ),
              const Divider(color: Colors.white12, height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr(
                        '快进按钮 · $seconds 秒',
                        'Forward button · ${seconds}s',
                      ),
                      style: label,
                    ),
                  ),
                  TextButton(
                    onPressed: () => forward(85),
                    child: Text(
                      context.tr('恢复 85 秒', 'Reset to 85s'),
                      style: note.copyWith(color: accent),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  IconButton(
                    onPressed: seconds > 5 ? () => forward(seconds - 1) : null,
                    tooltip: context.tr('减少一秒', 'One second less'),
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Expanded(
                    child: Slider(
                      activeColor: accent,
                      min: 5,
                      max: 180,
                      divisions: 175,
                      value: seconds.toDouble(),
                      onChanged: (v) => setState(() => _drag = v.round()),
                      onChangeEnd: (v) => forward(v.round()),
                    ),
                  ),
                  IconButton(
                    onPressed: seconds < 180
                        ? () => forward(seconds + 1)
                        : null,
                    tooltip: context.tr('增加一秒', 'One second more'),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
