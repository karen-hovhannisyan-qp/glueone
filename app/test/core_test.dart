import 'package:flutter_test/flutter_test.dart';
import 'package:gluone/core/bsn.dart';
import 'package:gluone/core/glucose.dart';
import 'package:gluone/core/stats.dart';
import 'package:gluone/l10n/ar.dart';
import 'package:gluone/l10n/ckb.dart';
import 'package:gluone/l10n/en.dart';

void main() {
  group('Bsn (SDK guide §3.2.2)', () {
    test('QR text', () => expect(Bsn.parse('a45221041971'), '5221041971'));
    test('NFC text with zh prefix', () => expect(Bsn.parse('zha45221041971'), '5221041971'));
    test('typed 10 digits', () => expect(Bsn.parse(' 5221041971 '), '5221041971'));
    test('uppercase / spaces', () => expect(Bsn.parse('A4 5221 041971'), '5221041971'));
    test('rejects bad week number', () => expect(Bsn.parse('a45551041971'), isNull));
    test('rejects garbage', () => expect(Bsn.parse('hello'), isNull));
  });

  group('stats', () {
    final t0 = DateTime(2026, 11, 6);
    List<GPoint> series(List<int> v) => [for (var i = 0; i < v.length; i++) GPoint(t0.add(Duration(minutes: 3 * i)), v[i])];

    test('time in ranges add up to 100 %', () {
      final s = GlucoseStats.of(series([50, 60, 100, 150, 200, 300]), const Targets());
      expect(s.veryLow + s.low + s.inRange + s.high + s.veryHigh, closeTo(100, 1e-9));
      expect(s.inRange, closeTo(200 / 6, 1e-9));
    });

    test('GMI formula', () {
      final s = GlucoseStats.of(series(List.filled(10, 154)), const Targets());
      expect(s.gmi, closeTo(3.31 + 0.02392 * 154, 1e-9));
      expect(s.cv, 0);
    });

    test('meal response', () {
      final pts = series([100, 100, 100, 100, 100, 100, 100, 120, 150, 170, 160, 140, 120, 110]);
      final meal = t0.add(const Duration(minutes: 18));
      final r = MealResponse.of(pts, meal, t0.add(const Duration(hours: 5)))!;
      expect(r.baseline, 100);
      expect(r.peak, 170);
      expect(r.rise, 70);
      expect(r.grade, MealGrade.spike);
      expect(r.complete, isTrue);
    });

    test('balance score is 0–100 and rewards stability', () {
      final steady = GlucoseStats.of(series(List.filled(100, 110)), const Targets());
      expect(balanceScore(steady, 0), 100);
      final swingy = GlucoseStats.of(series([for (var i = 0; i < 100; i++) i.isEven ? 60 : 260]), const Targets());
      expect(balanceScore(swingy, 5), lessThan(20));
    });

    test('spike counting', () {
      expect(countSpikes(series([100, 110, 130, 160, 170, 140, 110, 100])), 1);
    });
  });

  test('units', () {
    expect(const Units(true).value(180), '10.0');
    expect(const Units(false).delta(42), '+42');
  });

  test('every language has every key', () {
    expect(ar.keys.toSet(), en.keys.toSet());
    expect(ckb.keys.toSet(), en.keys.toSet());
  });
}
