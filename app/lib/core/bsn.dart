/// Parses the AT5 pairing code (SDK guide §3.2.2).
///
/// - QR text: "a45221041971"
/// - NFC text: "zha45221041971" (language prefix "zh")
/// - Typed by the user: the 12-character code, or just the 10 digits after "a4".
///
/// Returns the 10-digit pair name ("5221041971") that the transmitter advertises as "Anytime5221041971".
class Bsn {
  static final RegExp _code = RegExp(r'a4[0-9](0[1-9]|[1-4][0-9]|5[0-4])[1-9][0-9]{6}');
  static final RegExp _digits = RegExp(r'^[0-9](0[1-9]|[1-4][0-9]|5[0-4])[1-9][0-9]{6}$');

  static String? parse(String raw) {
    final s = raw.trim().toLowerCase().replaceAll(RegExp(r'\s'), '');
    if (_digits.hasMatch(s)) return s;
    final m = _code.firstMatch(s);
    if (m == null) return null;
    return m.group(0)!.substring(2);
  }
}
