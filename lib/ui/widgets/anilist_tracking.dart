part of 'anilist_sheets.dart';

class _EntryNumber extends StatelessWidget {
  const _EntryNumber({
    required this.label,
    required this.controller,
    required this.onChanged,
    this.hint,
  });

  final String label;
  final TextEditingController controller;
  final VoidCallback? onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) => NouveauPillFieldSurface(
    height: (MediaQuery.textScalerOf(context).scale(16) * 1.6 + 16).clamp(
      44.0,
      130.0,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 5),
    child: Center(
      child: Semantics(
        label: label,
        child: NouveauTextField(
          controller: controller,
          enabled: onChanged != null,
          style: hint == null ? null : Theme.of(context).textTheme.bodyMedium,
          keyboardType: TextInputType.number,
          // Flutter's single-line formatter joins digits on pasted lines.
          minLines: 1,
          maxLines: 2,
          textAlign: TextAlign.center,
          textAlignVertical: TextAlignVertical.center,
          textInputAction: hint == null
              ? TextInputAction.done
              : TextInputAction.next,
          variant: NouveauFieldStyle.embedded,
          size: NouveauControlSize.compact,
          hint: hint,
          onChanged: onChanged == null ? null : (_) => onChanged!(),
        ),
      ),
    ),
  );
}

class _EntryCounter extends StatelessWidget {
  const _EntryCounter({
    required this.label,
    required this.decrease,
    required this.increase,
    required this.controller,
    required this.onChanged,
    required this.limit,
    this.unit = '',
  });

  final String label;
  final String unit;
  final String decrease;
  final String increase;
  final TextEditingController controller;
  final int? limit;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final value = controller.counterValue;
    final max = limit ?? 999999;
    void set(int next) {
      // Existing progress can exceed a revised total. Each enabled button
      // moves one step, and the editor checks limits before saving.
      controller.text = '$next';
      onChanged?.call();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(label, style: text.labelLarge),
            Text(
              limit == null
                  ? unit
                  : unit.isEmpty
                  ? '0–$limit'
                  : context.tr('共 $limit $unit', '$limit $unit total'),
              style: text.labelMedium?.copyWith(
                color: context.nouveau.scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            NouveauIconButton(
              tooltip: decrease,
              onPressed: onChanged != null && value != null && value > 0
                  ? () => set(value - 1)
                  : null,
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
            Expanded(
              child: _EntryNumber(
                label: label,
                controller: controller,
                onChanged: onChanged,
              ),
            ),
            NouveauIconButton(
              tooltip: increase,
              onPressed: onChanged != null && value != null && value < max
                  ? () => set(value + 1)
                  : null,
              icon: const Icon(Icons.add_circle_outline_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

/// Keep all three components independently editable. Unknown parts must stay
/// unknown even when the user corrects just the year or month.
class _DateFields {
  _DateFields(AniListDate? date) : initial = date ?? const AniListDate() {
    set(initial);
  }
  final AniListDate initial;
  final year = TextEditingController();
  final month = TextEditingController();
  final day = TextEditingController();

  void set(AniListDate date) {
    year.text = date.year == 0 ? '' : '${date.year}';
    month.text = date.month == 0 ? '' : '${date.month}';
    day.text = date.day == 0 ? '' : '${date.day}';
  }

  void dispose() {
    year.dispose();
    month.dispose();
    day.dispose();
  }

  bool get empty => year.text.isEmpty && month.text.isEmpty && day.text.isEmpty;

  AniListDate get value => AniListDate(
    year: year.wholeNumber ?? 0,
    month: month.wholeNumber ?? 0,
    day: day.wholeNumber ?? 0,
  );

  bool get changed {
    final v = value;
    return (v.year, v.month, v.day) !=
            (initial.year, initial.month, initial.day) ||
        (year.text.isNotEmpty && v.year == 0) ||
        (month.text.isNotEmpty && v.month == 0) ||
        (day.text.isNotEmpty && v.day == 0);
  }

  bool get valid {
    final v = value;
    if (year.text.isNotEmpty && (v.year < 1 || v.year > 9999)) return false;
    if (month.text.isNotEmpty && (v.month < 1 || v.month > 12)) return false;
    if (day.text.isEmpty) return true;
    // Feb 29 is possible if the user remembers no year.
    final max = v.month == 0
        ? 31
        : DateTime.utc(v.year == 0 ? 2000 : v.year, v.month + 1, 0).day;
    return v.day > 0 && v.day <= max;
  }

  DateTime? get complete {
    final v = value;
    return v.year > 0 && v.month > 0 && v.day > 0
        ? DateTime.utc(v.year, v.month, v.day)
        : null;
  }
}

class _EntryDate extends StatelessWidget {
  const _EntryDate(this.label, this.fields, this.onChanged);
  final String label;
  final _DateFields fields;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget part(TextEditingController controller, String name, int flex) =>
        Expanded(
          flex: flex,
          child: _EntryNumber(
            label: '$label · $name',
            controller: controller,
            hint: name,
            onChanged: onChanged,
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(label, style: text.labelLarge),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NouveauButton(
                  variant: NouveauButtonVariant.text,
                  onPressed: onChanged == null
                      ? null
                      : () {
                          final today = DateTime.now();
                          fields.set(
                            AniListDate(
                              year: today.year,
                              month: today.month,
                              day: today.day,
                            ),
                          );
                          onChanged!();
                        },
                  label: Text(context.tr('今天', 'Today')),
                ),
                NouveauIconButton(
                  tooltip: context.isChinese
                      ? '清除$label'
                      : 'Clear ${label.toLowerCase()}',
                  icon: const Icon(Icons.close_rounded, size: 17),
                  onPressed: onChanged == null || fields.empty
                      ? null
                      : () {
                          fields.set(const AniListDate());
                          onChanged!();
                        },
                ),
              ],
            ),
          ],
        ),
        Row(
          children: [
            part(fields.year, context.tr('年', 'YYYY'), 4),
            const SizedBox(width: 6),
            part(fields.month, context.tr('月', 'MM'), 3),
            const SizedBox(width: 6),
            part(fields.day, context.tr('日', 'DD'), 3),
          ],
        ),
        if (!fields.valid && fields.changed)
          NouveauFormMessage.error(context.tr('请核对日期', 'Check this date')),
      ],
    );
  }
}

typedef _ListOptions = ({List<String> lists, List<String> dimensions});

class _EntryExtras {
  _EntryExtras(this.entry)
    : started = _DateFields(entry?.startedAt),
      finished = _DateFields(entry?.completedAt),
      priority = TextEditingController(text: '${entry?.priority ?? 0}'),
      hidden = entry?.hiddenFromStatusLists ?? false,
      groups = {...?entry?.customLists},
      scores = {...?entry?.advancedScores};

  final AniListMediaListEntry? entry;
  final _DateFields started;
  final _DateFields finished;
  final TextEditingController priority;
  final Set<String> groups;
  bool hidden;
  Map<String, double> scores;

  void dispose() {
    started.dispose();
    finished.dispose();
    priority.dispose();
  }

  bool get changed =>
      started.changed ||
      finished.changed ||
      hidden != (entry?.hiddenFromStatusLists ?? false) ||
      (priority.wholeNumber != (entry?.priority ?? 0)) ||
      !setEquals(groups, entry?.customLists ?? const <String>{}) ||
      !mapEquals(scores, entry?.advancedScores ?? const <String, double>{});

  String? error(BuildContext context) {
    final rank = priority.wholeNumber;
    if (rank == null || rank > 255) {
      return context.tr(
        '优先级请填 0 到 255 之间的整数',
        'Enter a whole number from 0 to 255 for priority.',
      );
    }
    if (started.changed || finished.changed) {
      if (!started.valid || !finished.valid) {
        return context.tr('请核对起止日期', 'Check the start and finish dates.');
      }
      final first = started.complete;
      final last = finished.complete;
      if (first != null && last != null && first.isAfter(last)) {
        return context.tr(
          '完成日期不能早于开始日期',
          'The finish date must be on or after the start date.',
        );
      }
    }
    if (hidden &&
        groups.isEmpty &&
        (entry?.hiddenFromStatusLists != true ||
            entry!.customLists.isNotEmpty)) {
      return context.tr(
        '隐藏前请至少选择一个自定义列表。',
        'Choose a custom list before hiding this entry.',
      );
    }
    return null;
  }
}

class _CustomListsAndScores extends StatelessWidget {
  const _CustomListsAndScores({
    required this.options,
    required this.extras,
    required this.scale,
    required this.onCreate,
    required this.onChanged,
    required this.onAverage,
  });
  final _ListOptions options;
  final _EntryExtras extras;
  final AniListScoreScale scale;
  final VoidCallback? onCreate;
  final VoidCallback? onChanged;
  final ValueChanged<double>? onAverage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final sub = theme.bodySmall?.copyWith(
      color: context.nouveau.scheme.onSurfaceVariant,
    );
    final dimensions = options.dimensions;
    final groups = extras.groups;
    final scores = extras.scores;
    final canEditGroups = groups.every(options.lists.contains);
    final canEditScores =
        scale.supportsBreakdown &&
        scores.keys.every(dimensions.contains) &&
        scores.values.every((value) => value >= 0 && value <= scale.max);
    final rated = scores.values.where((s) => s > 0);
    final mean = rated.isEmpty
        ? 0.0
        : scale.snap(rated.reduce((a, b) => a + b) / rated.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(context.tr('自定义列表', 'Custom lists'), style: theme.labelLarge),
            if (canEditGroups)
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: onCreate,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(context.tr('新建分组', 'New group')),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (!canEditGroups)
          Text(
            context.tr(
              '分组已变更，请刷新作品后重试。',
              'Lists changed. Refresh this title to edit its groups.',
            ),
            style: sub,
          )
        else ...[
          Text(
            context.tr(
              '新分组会立即保存到 AniList，即使取消编辑也会保留。',
              'New groups are saved on AniList even if you cancel this edit.',
            ),
            style: sub,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final group in options.lists)
                NouveauTooltip(
                  message: group,
                  child: NouveauSelectablePill(
                    enabled: onChanged != null,
                    label: group,
                    selected: groups.contains(group),
                    icon: groups.contains(group) ? Icons.check_rounded : null,
                    onTap: () {
                      if (onChanged == null) return;
                      if (!groups.remove(group)) groups.add(group);
                      onChanged!();
                    },
                  ),
                ),
            ],
          ),
        ],
        if ((canEditGroups && options.lists.isNotEmpty) || extras.hidden)
          PrismListRow(
            padding: const EdgeInsets.symmetric(vertical: 12),
            title: context.tr('从常规列表隐藏', 'Hide from status lists'),
            subtitle: context.tr(
              '保留在自定义列表中。隐私仍由「私密记录」控制。',
              'Keep in custom lists. Use Private entry to limit visibility.',
            ),
            trailing: NouveauSwitch(
              value: extras.hidden,
              onChanged: onChanged == null || (groups.isEmpty && !extras.hidden)
                  ? null
                  : (v) {
                      extras.hidden = v;
                      onChanged!();
                    },
            ),
          ),
        if (dimensions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(context.tr('分项评分', 'Advanced scores'), style: theme.labelLarge),
          const SizedBox(height: 8),
          if (!canEditScores)
            Text(
              context.tr(
                '请在 AniList 核对评分制和评分项目，原有分数将保留。',
                'Check the scale and categories on AniList. Existing scores are preserved.',
              ),
              style: sub,
            )
          else ...[
            for (final name in dimensions)
              AniListTrackingScore(
                scale: scale,
                title: name,
                value: scores[name] ?? 0,
                onChanged: onChanged == null
                    ? null
                    : (value) {
                        // Send the entire array in the order declared by the user,
                        // even if the entry returned a differently ordered map.
                        extras.scores = {
                          for (final key in dimensions)
                            key: key == name ? value : (scores[key] ?? 0),
                        };
                        onChanged!();
                      },
              ),
            if (mean > 0)
              NouveauButton(
                variant: NouveauButtonVariant.text,
                icon: const Icon(Icons.calculate_outlined, size: 18),
                label: Text(
                  '${context.tr('采用分项平均分', 'Use average')} · ${scale.label(context, mean)}',
                ),
                onPressed: onAverage == null ? null : () => onAverage!(mean),
              ),
          ],
        ],
      ],
    );
  }
}
