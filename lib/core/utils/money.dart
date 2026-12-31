/// Money as whole minor units (cents): typed amounts are read digit by
/// digit and never pass through a `double`, so 0.29 stays 29 cents.
library;

/// The largest amount kept, in minor units (fifteen digits): well inside
/// what an `int` and SQLite hold, with room for a month's totals.
const maxMinor = 999999999999999;

/// Currencies whose amounts have no decimals (ISO 4217).
const _zeroDecimals = {
  'BIF', 'CLP', 'DJF', 'GNF', 'ISK', 'JPY', 'KMF', 'KRW', //
  'PYG', 'RWF', 'UGX', 'VND', 'VUV', 'XAF', 'XOF', 'XPF',
};

/// Currencies whose amounts have three decimals (ISO 4217).
const _threeDecimals = {'BHD', 'IQD', 'JOD', 'KWD', 'LYD', 'OMR', 'TND'};

/// How many decimals amounts in [currency] have: 0 for the yen, the won
/// and the other whole-unit currencies, 3 for the dinars and the rial
/// listed above, 2 for every other code.
int currencyDecimals(String currency) {
  final code = currency.toUpperCase();
  if (_zeroDecimals.contains(code)) return 0;
  if (_threeDecimals.contains(code)) return 3;
  return 2;
}

/// [text] as a currency code (three letters, in capitals), or null when it
/// isn't one.
String? normalizeCurrency(String text) {
  final code = text.trim().toUpperCase();
  return RegExp(r'^[A-Z]{3}$').hasMatch(code) ? code : null;
}

final _plain = RegExp(r'^[0-9]+$');
final _grouped = RegExp(r'^[0-9]{1,3}(,[0-9]{3})+$');

/// A typed amount in minor units: "12", "12.5", "1,234.56", ".5". Null when
/// it isn't a plain amount: empty, negative, letters, more than [decimals]
/// decimals, commas that aren't thousands, more than [maxMinor], or (with
/// three decimals) thousands commas without a point.
int? parseMinor(String text, {int decimals = 2}) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final parts = t.split('.');
  if (parts.length > 2) return null;
  final whole = parts[0];
  final fraction = parts.length == 2 ? parts[1] : '';
  if (whole.isEmpty && fraction.isEmpty) return null;
  // With three decimals, "1,500" may well mean one and a half: a comma
  // only counts as a thousands mark once a point says where decimals are.
  if (decimals == 3 && parts.length == 1 && whole.contains(',')) return null;
  if (fraction.length > decimals) return null;
  if (fraction.isNotEmpty && !_plain.hasMatch(fraction)) return null;
  if (whole.isNotEmpty &&
      !_plain.hasMatch(whole) &&
      !_grouped.hasMatch(whole)) {
    return null;
  }
  final digits =
      '${whole.replaceAll(',', '')}${fraction.padRight(decimals, '0')}'
          .replaceFirst(RegExp('^0+'), '');
  if (digits.isEmpty) return 0;
  if (digits.length > maxMinor.toString().length) return null;
  final minor = int.parse(digits);
  return minor > maxMinor ? null : minor;
}

/// [minor] as "1,234.56 USD": thousands separated, [decimals] decimals,
/// the code after the figure, and a minus sign when it's below zero.
String formatMinor(int minor, String currency, {int decimals = 2}) =>
    '${formatFigure(minor, decimals: decimals)} $currency';

/// [minor] as "1,234.56" (see [formatMinor]) without the currency code.
String formatFigure(int minor, {int decimals = 2}) {
  final negative = minor < 0;
  final digits = minor.abs().toString().padLeft(decimals + 1, '0');
  final whole = digits.substring(0, digits.length - decimals);
  final fraction = digits.substring(digits.length - decimals);
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(',');
    grouped.write(whole[i]);
  }
  final figure = decimals == 0 ? '$grouped' : '$grouped.$fraction';
  return '${negative ? '-' : ''}$figure';
}

/// A typed amount in [currency]'s minor units (see [parseMinor]).
int? parseAmount(String text, String currency) =>
    parseMinor(text, decimals: currencyDecimals(currency));

/// [minor] of [currency], with that currency's decimals (see
/// [formatMinor]).
String formatAmount(int minor, String currency) =>
    formatMinor(minor, currency, decimals: currencyDecimals(currency));

/// [minor] of [currency] as it's typed into an amount field: 123450 cents
/// is "1234.50", without separators, sign or code.
String editableAmount(int minor, String currency) {
  final decimals = currencyDecimals(currency);
  final digits = minor.abs().toString().padLeft(decimals + 1, '0');
  final whole = digits.substring(0, digits.length - decimals);
  return decimals == 0
      ? whole
      : '$whole.${digits.substring(digits.length - decimals)}';
}
