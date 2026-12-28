import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Kazumi-style Year / Season & Custom Date-Range picker sheet shared across
/// Mainland (Bangumi) and English (AniList) schedule screens.
Future<SchedulePeriod?> showSchedulePeriodPicker(
  BuildContext context, {
  required SchedulePeriod current,
  required DateTime today,
  bool allowCustomRange = true,
}) {
  return showNouveauGlassBottomSheet<SchedulePeriod>(
    context: context,
    title: context.tr('选择番剧时间段', 'Select schedule period'),
    titleIcon: Icons.calendar_month_rounded,
    child: _SchedulePeriodSheetBody(
      initial: current,
      today: today,
      allowCustomRange: allowCustomRange,
    ),
  );
}

enum _PickerMode { season, fullYear, custom }

class _SchedulePeriodSheetBody extends StatefulWidget {
  const _SchedulePeriodSheetBody({
    required this.initial,
    required this.today,
    required this.allowCustomRange,
  });

  final SchedulePeriod initial;
  final DateTime today;
  final bool allowCustomRange;

  @override
  State<_SchedulePeriodSheetBody> createState() =>
      _SchedulePeriodSheetBodyState();
}

class _SchedulePeriodSheetBodyState extends State<_SchedulePeriodSheetBody> {
  late _PickerMode _mode = widget.initial.season != null
      ? _PickerMode.season
      : (widget.initial.fullYear && widget.allowCustomRange)
      ? _PickerMode.fullYear
      : widget.allowCustomRange
      ? _PickerMode.custom
      : _PickerMode.season;

  late int _year = widget.initial.startYear;
  late AnimeSeason _season =
      widget.initial.season ?? AnimeSeason.fromMonth(widget.initial.startMonth);

  late int _startYear = widget.initial.startYear;
  late int _startMonth = widget.initial.startMonth;
  late int _endYear = widget.initial.endYear;
  late int _endMonth = widget.initial.endMonth;

  int get _maxYear => widget.today.year + 1;
  static const int _minYear = 2000;

  List<int> get _years => [for (var y = _maxYear; y >= _minYear; y--) y];

  SchedulePeriod _buildResult() => switch (_mode) {
    _PickerMode.season => SchedulePeriod.season(_year, _season),
    _PickerMode.fullYear => SchedulePeriod.year(_year),
    _PickerMode.custom => SchedulePeriod.custom(
      startYear: _startYear,
      startMonth: _startMonth,
      endYear: _endYear,
      endMonth: _endMonth,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final zh = context.isChinese;

    Widget dropdown<T>({
      required T value,
      required List<DropdownMenuItem<T>> items,
      required ValueChanged<T?> onChanged,
    }) => DropdownButtonFormField<T>(
      initialValue: value,
      isDense: true,
      decoration: const InputDecoration(
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      items: items,
      onChanged: onChanged,
    );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.allowCustomRange) ...[
            PrismSegmentedPill<_PickerMode>(
              compact: true,
              selected: _mode,
              onChanged: (v) => setState(() => _mode = v),
              options: [
                PillOption(
                  value: _PickerMode.season,
                  label: context.tr('按季度', 'Season'),
                ),
                PillOption(
                  value: _PickerMode.fullYear,
                  label: context.tr('按全年', 'Full year'),
                ),
                PillOption(
                  value: _PickerMode.custom,
                  label: context.tr('自定义', 'Custom'),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          if (_mode == _PickerMode.season || _mode == _PickerMode.fullYear) ...[
            Text(
              context.tr('年份', 'Year'),
              style: textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _years.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final y = _years[i];
                  return NouveauSelectablePill(
                    label: '$y',
                    selected: y == _year,
                    onTap: () => setState(() => _year = y),
                  );
                },
              ),
            ),
            if (_mode == _PickerMode.season) ...[
              const SizedBox(height: 16),
              Text(
                context.tr('季度', 'Season'),
                style: textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in AnimeSeason.values)
                    NouveauSelectablePill(
                      label: s.label(chinese: zh),
                      selected: s == _season,
                      onTap: () => setState(() => _season = s),
                    ),
                ],
              ),
            ],
          ] else ...[
            Text(
              context.tr('起始年月', 'Start month'),
              style: textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: dropdown<int>(
                    value: _startYear,
                    items: [
                      for (final y in _years)
                        DropdownMenuItem(value: y, child: Text('$y')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _startYear = v);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: dropdown<int>(
                    value: _startMonth,
                    items: [
                      for (var m = 1; m <= 12; m++)
                        DropdownMenuItem(
                          value: m,
                          child: Text(zh ? '$m 月' : '$m'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _startMonth = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              context.tr('结束年月', 'End month'),
              style: textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: dropdown<int>(
                    value: _endYear,
                    items: [
                      for (final y in _years)
                        DropdownMenuItem(value: y, child: Text('$y')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _endYear = v);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: dropdown<int>(
                    value: _endMonth,
                    items: [
                      for (var m = 1; m <= 12; m++)
                        DropdownMenuItem(
                          value: m,
                          child: Text(zh ? '$m 月' : '$m'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _endMonth = v);
                    },
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).pop(SchedulePeriod.current(widget.today)),
                child: Text(context.tr('回到本季', 'Current season')),
              ),
              const Spacer(),
              FilledButton(
                key: const ValueKey('schedule-period-confirm'),
                onPressed: () => Navigator.of(context).pop(_buildResult()),
                child: Text(context.tr('查看排期', 'Apply')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
