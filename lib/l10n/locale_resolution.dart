// Locale resolution for the app (O11).
//
// The zh_TW / zh_HK / zh_MO ARB files were removed: they were
// byte-identical to `app_zh_Hant.arb` apart from the `@@locale` line,
// so the generated delegate no longer carries separate TW/HK/MO
// tables. This callback maps those device locales to `zh_Hant` so a
// Traditional-Chinese user on Taiwan / Hong Kong / Macau still gets
// the Traditional strings instead of silently falling back to
// Simplified.
//
// Shared here (not inlined in `main.dart`) so the resolution strategy is
// testable: `test/widgets/locale_zh_hant_resolution_test.dart` drives
// the exact same callback the real app uses.
import 'dart:ui';

import 'generated/app_localizations.dart';

/// A [LocaleListResolutionCallback] that maps zh-TW / zh-HK / zh-MO to
/// `zh_Hant`. Any other locale falls through (returns null) so
/// MaterialApp applies its default resolution.
Locale? resolveAppLocale(
  Iterable<Locale>? locales,
  Iterable<Locale>? supportedLocales,
) {
  final candidates = locales?.toList() ?? const <Locale>[];
  for (final l in candidates) {
    final lang = l.languageCode;
    final cc = l.countryCode;
    if (lang == 'zh' && (cc == 'TW' || cc == 'HK' || cc == 'MO')) {
      return Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    }
  }
  return null;
}

/// Resolves [AppLocalizations] outside a BuildContext — foreground
/// notification text and launcher-shortcut titles have no context to
/// read. [preferred] is the user's in-app locale choice (null =
/// follow the system); the system locale list is tried next, mapped
/// through the same zh_TW / zh_HK / zh_MO → zh_Hant rule MaterialApp
/// uses. Unsupported languages fall back to English, matching
/// MaterialApp's default resolution (review 2026-12-11).
AppLocalizations lookupAppLocalizationsFor(Locale? preferred) {
  final candidates = <Locale>[
    if (preferred != null) preferred,
    ...PlatformDispatcher.instance.locales,
  ];
  for (final candidate in candidates) {
    final resolved = _supportedLocale(candidate);
    if (resolved != null) return lookupAppLocalizations(resolved);
  }
  return lookupAppLocalizations(const Locale('en'));
}

/// The shipped locale matching [locale], or null when its language
/// is not shipped. Traditional-Chinese signals (Hant script, or a
/// TW / HK / MO country) resolve to the zh_Hant table.
Locale? _supportedLocale(Locale locale) {
  switch (locale.languageCode) {
    case 'en':
    case 'ja':
    case 'ko':
      return Locale(locale.languageCode);
    case 'zh':
      final country = locale.countryCode;
      if (locale.scriptCode == 'Hant' ||
          country == 'TW' ||
          country == 'HK' ||
          country == 'MO') {
        return Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      }
      return const Locale('zh');
    default:
      return null;
  }
}
