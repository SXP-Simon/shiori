import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

import 'date_formats.g.dart';

const frameworkLocales = [Locale('en'), Locale('zh')];

/// Use Flutter's original translations and formatters, while allowing AOT
/// to discard language bundles outside MaterialApp.supportedLocales.
/// Pass the selected app language to DateFormat. The device locale may
/// need date symbols that the app does not register.
List<LocalizationsDelegate<dynamic>> createFrameworkDelegates() {
  registerAppDates();
  return List.unmodifiable([
    _AppDelegate<CupertinoLocalizations>(_cupertino),
    _AppDelegate<MaterialLocalizations>(_material),
    _AppDelegate<WidgetsLocalizations>(_widgets),
  ]);
}

class _AppDelegate<T> extends LocalizationsDelegate<T> {
  _AppDelegate(this._create);

  final T Function(String) _create;
  final _translations = <Locale, Future<T>>{};

  @override
  bool isSupported(Locale locale) => frameworkLocales.contains(locale);

  @override
  Future<T> load(Locale locale) {
    assert(isSupported(locale));
    return _translations.putIfAbsent(
      locale,
      () => SynchronousFuture(_create(locale.languageCode)),
    );
  }

  @override
  bool shouldReload(_AppDelegate<T> old) => false;
}

WidgetsLocalizations _widgets(String language) => language == 'zh'
    ? const WidgetsLocalizationZh()
    : const WidgetsLocalizationEn();

MaterialLocalizations _material(String language) {
  final create = language == 'zh'
      ? MaterialLocalizationZh.new
      : MaterialLocalizationEn.new;
  return create(
    fullYearFormat: DateFormat.y(language),
    compactDateFormat: DateFormat.yMd(language),
    shortDateFormat: DateFormat.yMMMd(language),
    mediumDateFormat: DateFormat.MMMEd(language),
    longDateFormat: DateFormat.yMMMMEEEEd(language),
    yearMonthFormat: DateFormat.yMMMM(language),
    shortMonthDayFormat: DateFormat.MMMd(language),
    decimalFormat: NumberFormat.decimalPattern(language),
    twoDigitZeroPaddedFormat: NumberFormat('00', language),
  );
}

CupertinoLocalizations _cupertino(String language) {
  final create = language == 'zh'
      ? CupertinoLocalizationZh.new
      : CupertinoLocalizationEn.new;
  return create(
    fullYearFormat: DateFormat.y(language),
    dayFormat: DateFormat.d(language),
    weekdayFormat: DateFormat.E(language),
    mediumDateFormat: DateFormat.MMMEd(language),
    singleDigitHourFormat: DateFormat('HH', language),
    singleDigitMinuteFormat: DateFormat.m(language),
    doubleDigitMinuteFormat: DateFormat('mm', language),
    singleDigitSecondFormat: DateFormat.s(language),
    decimalFormat: NumberFormat.decimalPattern(language),
  );
}
