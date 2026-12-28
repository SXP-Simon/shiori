// Seasonal & custom date-range schedule period model shared across Mainland
// (Bangumi) and English (AniList) airing schedule screens.

enum AnimeSeason {
  winter(1, 3, 'WINTER'),
  spring(4, 6, 'SPRING'),
  summer(7, 9, 'SUMMER'),
  fall(10, 12, 'FALL');

  const AnimeSeason(this.startMonth, this.endMonth, this.aniListName);

  final int startMonth;
  final int endMonth;
  final String aniListName;

  static AnimeSeason fromMonth(int month) {
    if (month <= 3) return AnimeSeason.winter;
    if (month <= 6) return AnimeSeason.spring;
    if (month <= 9) return AnimeSeason.summer;
    return AnimeSeason.fall;
  }

  String label({required bool chinese}) => switch (this) {
    AnimeSeason.winter => chinese ? '冬 · 1月' : 'Winter',
    AnimeSeason.spring => chinese ? '春 · 4月' : 'Spring',
    AnimeSeason.summer => chinese ? '夏 · 7月' : 'Summer',
    AnimeSeason.fall => chinese ? '秋 · 10月' : 'Fall',
  };

  String shortLabel({required bool chinese}) => switch (this) {
    AnimeSeason.winter => chinese ? '1月冬' : 'Winter',
    AnimeSeason.spring => chinese ? '4月春' : 'Spring',
    AnimeSeason.summer => chinese ? '7月夏' : 'Summer',
    AnimeSeason.fall => chinese ? '10月秋' : 'Fall',
  };
}

class SchedulePeriod {
  const SchedulePeriod._({
    required this.startYear,
    required this.startMonth,
    required this.endYear,
    required this.endMonth,
    this.season,
    this.fullYear = false,
  });

  factory SchedulePeriod.season(int year, AnimeSeason season) =>
      SchedulePeriod._(
        startYear: year,
        startMonth: season.startMonth,
        endYear: year,
        endMonth: season.endMonth,
        season: season,
      );

  factory SchedulePeriod.year(int year) => SchedulePeriod._(
    startYear: year,
    startMonth: 1,
    endYear: year,
    endMonth: 12,
    fullYear: true,
  );

  factory SchedulePeriod.custom({
    required int startYear,
    required int startMonth,
    required int endYear,
    required int endMonth,
  }) {
    final sMonth = startMonth.clamp(1, 12);
    final eMonth = endMonth.clamp(1, 12);
    final startKey = startYear * 12 + sMonth;
    final endKey = endYear * 12 + eMonth;
    if (startKey <= endKey) {
      return SchedulePeriod._(
        startYear: startYear,
        startMonth: sMonth,
        endYear: endYear,
        endMonth: eMonth,
      );
    }
    return SchedulePeriod._(
      startYear: endYear,
      startMonth: eMonth,
      endYear: startYear,
      endMonth: sMonth,
    );
  }

  factory SchedulePeriod.current(DateTime date) =>
      SchedulePeriod.season(date.year, AnimeSeason.fromMonth(date.month));

  final int startYear;
  final int startMonth;
  final int endYear;
  final int endMonth;
  final AnimeSeason? season;
  final bool fullYear;

  bool get isCustom => season == null && !fullYear;

  static int _daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  static String _iso(int year, int month, int day) =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  /// Inclusive ISO start date (`YYYY-MM-DD`).
  String get startDate => _iso(startYear, startMonth, 1);

  /// Inclusive ISO end date (`YYYY-MM-DD`).
  String get endDate =>
      _iso(endYear, endMonth, _daysInMonth(endYear, endMonth));

  SchedulePeriod previous() {
    if (season case final s?) {
      final idx = AnimeSeason.values.indexOf(s);
      if (idx == 0) {
        return SchedulePeriod.season(startYear - 1, AnimeSeason.fall);
      }
      return SchedulePeriod.season(startYear, AnimeSeason.values[idx - 1]);
    }
    if (fullYear) {
      return SchedulePeriod.year(startYear - 1);
    }
    final span = (endYear - startYear) * 12 + (endMonth - startMonth) + 1;
    final newStart = startYear * 12 + (startMonth - 1) - span;
    final newEnd = newStart + span - 1;
    return SchedulePeriod.custom(
      startYear: newStart ~/ 12,
      startMonth: newStart % 12 + 1,
      endYear: newEnd ~/ 12,
      endMonth: newEnd % 12 + 1,
    );
  }

  SchedulePeriod next() {
    if (season case final s?) {
      final idx = AnimeSeason.values.indexOf(s);
      if (idx == AnimeSeason.values.length - 1) {
        return SchedulePeriod.season(startYear + 1, AnimeSeason.winter);
      }
      return SchedulePeriod.season(startYear, AnimeSeason.values[idx + 1]);
    }
    if (fullYear) {
      return SchedulePeriod.year(startYear + 1);
    }
    final span = (endYear - startYear) * 12 + (endMonth - startMonth) + 1;
    final newStart = endYear * 12 + (endMonth - 1) + 1;
    final newEnd = newStart + span - 1;
    return SchedulePeriod.custom(
      startYear: newStart ~/ 12,
      startMonth: newStart % 12 + 1,
      endYear: newEnd ~/ 12,
      endMonth: newEnd % 12 + 1,
    );
  }

  String label({required bool chinese}) {
    if (season case final s?) {
      return chinese
          ? '$startYear年${s.shortLabel(chinese: true)}'
          : '${s.label(chinese: false)} $startYear';
    }
    if (fullYear) {
      return chinese ? '$startYear 全年' : '$startYear (All year)';
    }
    final sM = startMonth.toString().padLeft(2, '0');
    final eM = endMonth.toString().padLeft(2, '0');
    if (startYear == endYear) {
      return chinese
          ? '$startYear年$startMonth月–$endMonth月'
          : '$startYear/$sM–$eM';
    }
    return '$startYear/$sM–$endYear/$eM';
  }

  @override
  bool operator ==(Object other) =>
      other is SchedulePeriod &&
      other.startYear == startYear &&
      other.startMonth == startMonth &&
      other.endYear == endYear &&
      other.endMonth == endMonth &&
      other.season == season &&
      other.fullYear == fullYear;

  @override
  int get hashCode =>
      Object.hash(startYear, startMonth, endYear, endMonth, season, fullYear);
}
