/// Locale-aware date/time formatting for en / ar / ckb without depending on intl locale data
/// (intl has no Sorani Kurdish data). Iraqi month names are used for Arabic.
class Fmt {
  const Fmt(this.lang, {this.use24h = false});
  final String lang;
  final bool use24h;

  static const _months = {
    'en': ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
    'ar': ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'],
    'ckb': ['کانوونی دووەم', 'شوبات', 'ئازار', 'نیسان', 'ئایار', 'حوزەیران', 'تەممووز', 'ئاب', 'ئەیلوول', 'تشرینی یەکەم', 'تشرینی دووەم', 'کانوونی یەکەم'],
  };

  // Index 0 = Monday (DateTime.weekday - 1).
  static const _days = {
    'en': ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
    'ar': ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'],
    'ckb': ['دووشەممە', 'سێشەممە', 'چوارشەممە', 'پێنجشەممە', 'هەینی', 'شەممە', 'یەکشەممە'],
  };

  static const _ampm = {
    'en': ['AM', 'PM'],
    'ar': ['ص', 'م'],
    'ckb': ['پ.ن', 'د.ن'],
  };

  List<String> get _m => _months[lang] ?? _months['en']!;
  List<String> get _d => _days[lang] ?? _days['en']!;
  List<String> get _ap => _ampm[lang] ?? _ampm['en']!;

  String two(int v) => v.toString().padLeft(2, '0');

  /// "8:05 PM" / "20:05".
  String time(DateTime t) {
    if (use24h) return '${two(t.hour)}:${two(t.minute)}';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${two(t.minute)} ${_ap[t.hour < 12 ? 0 : 1]}';
  }

  /// Short hour label for chart axes: "8 PM" / "20".
  String hour(DateTime t) {
    if (use24h) return two(t.hour);
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h ${_ap[t.hour < 12 ? 0 : 1]}';
  }

  /// "6 Nov" / "6 تشرين الثاني".
  String day(DateTime t) => '${t.day} ${_m[t.month - 1]}';

  /// "Thu 6 Nov".
  String weekdayDay(DateTime t) => '${_d[t.weekday - 1]} ${day(t)}';

  String weekday(DateTime t) => _d[t.weekday - 1];

  /// "6 Nov – 19 Nov".
  String range(DateTime a, DateTime b) => '${day(a)} – ${day(b)}';
}
