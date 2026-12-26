import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show dateTimeSymbolMap;
import 'package:intl/date_time_patterns.dart';
import 'package:intl/intl.dart';
import 'package:shiori/l10n/app_language.dart';

void main() {
  test(
    'generated symbols and formats match intl for all supported locales',
    () {
      // Initialize through the production entry point, before loading any
      // of Flutter's global delegates that would register every locale.
      expect(AppLanguage.localizationsDelegates, isNotEmpty);
      final symbols = dateTimeSymbolMap();
      final patterns = dateTimePatternMap();
      for (final locale in AppLanguage.supportedLocales) {
        final id = locale.toString();
        expect(
          DateFormat.y(id).dateSymbols.serializeToMap(),
          symbols[id]!.serializeToMap(),
        );
        for (final entry in patterns[id]!.entries) {
          expect(
            DateFormat(entry.key, id).pattern,
            entry.value,
            reason: '$id ${entry.key}',
          );
        }
      }
    },
  );

  test(
    'every selectable language uses the stock Flutter translations',
    () async {
      // Exercise a host locale with different digits and no bundled dates.
      final previousLocale = Intl.defaultLocale;
      addTearDown(() => Intl.defaultLocale = previousLocale);
      Intl.defaultLocale = 'ar_EG';

      final app = AppLanguage.localizationsDelegates;
      const stock = GlobalMaterialLocalizations.delegates;
      final locales = AppLanguage.values.map((value) => value.locale);
      expect(AppLanguage.supportedLocales, orderedEquals(locales));
      expect(
        app.map((item) => item.type),
        unorderedEquals(stock.map((item) => item.type)),
      );

      // Evaluate the app in isolation first. Flutter's global delegates register
      // every date symbol and could otherwise hide missing entries in our set.
      Future<List<Object?>> samples(
        List<LocalizationsDelegate<dynamic>> delegates,
        Locale locale,
      ) async {
        Future<T> load<T>() async {
          final delegate = delegates.singleWhere((item) => item.type == T);
          expect(delegate.isSupported(locale), isTrue);
          final result = await delegate.load(locale);
          expect(await delegate.load(locale), same(result));
          return result as T;
        }

        final m = await load<MaterialLocalizations>();
        final c = await load<CupertinoLocalizations>();
        final w = await load<WidgetsLocalizations>();
        return [
          m.runtimeType,
          c.runtimeType,
          w.runtimeType,
          w.textDirection,
          w.copyButtonLabel,
          m.backButtonTooltip,
          m.narrowWeekdays,
          m.firstDayOfWeekIndex,
          m.formatDecimal(1234567),
          for (final count in [0, 1, 2, 15]) m.selectedRowCountTitle(count),
          for (final date in [
            DateTime(2024, 2, 29),
            DateTime(2026, 12, 7),
          ]) ...[
            m.formatYear(date),
            m.formatCompactDate(date),
            m.parseCompactDate(m.formatCompactDate(date)),
            m.formatShortDate(date),
            m.formatMediumDate(date),
            m.formatFullDate(date),
            m.formatMonthYear(date),
            m.formatShortMonthDay(date),
            c.datePickerYear(date.year),
            c.datePickerMonth(date.month),
            c.datePickerDayOfMonth(date.day, date.weekday),
            c.datePickerMediumDate(date),
          ],
          for (final hour in [0, 7, 12, 23]) ...[
            for (final use24 in [false, true])
              m.formatTimeOfDay(
                TimeOfDay(hour: hour, minute: 5),
                alwaysUse24HourFormat: use24,
              ),
            c.datePickerHour(hour),
            c.datePickerMinute(hour),
            c.timerPickerSecond(hour),
          ],
          c.tabSemanticsLabel(tabIndex: 2, tabCount: 5),
        ];
      }

      final actual = {
        for (final locale in locales) locale: await samples(app, locale),
      };
      for (final locale in locales) {
        expect(
          actual[locale],
          await samples(stock, locale),
          reason: locale.toString(),
        );
      }
    },
  );
}
