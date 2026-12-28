import 'package:test/test.dart';
import 'package:xsd/xsd.dart';

void main() {
  group('XsdDuration, duration, yearMonthDuration & dayTimeDuration', () {
    test('normalizes carry rules without carrying days >= 30 into months', () {
      expect(XsdDatatypes.duration.tryCanonicalize('P0Y0M0DT0H0M0.0S'), 'PT0S');
      expect(XsdDatatypes.duration.tryCanonicalize('-P0Y'), 'PT0S');
      expect(XsdDatatypes.duration.tryCanonicalize('P14M'), 'P1Y2M');
      expect(XsdDatatypes.duration.tryCanonicalize('-P26M'), '-P2Y2M');
      expect(XsdDatatypes.duration.tryCanonicalize('PT3600S'), 'PT1H');
      expect(XsdDatatypes.duration.tryCanonicalize('PT86400S'), 'P1D');
      expect(XsdDatatypes.duration.tryCanonicalize('P45D'), 'P45D');
      expect(
        XsdDatatypes.duration.tryCanonicalize('PT90061.500S'),
        'P1DT1H1M1.5S',
      );
      expect(XsdDatatypes.duration.tryCanonicalize('PT0.050S'), 'PT0.05S');
    });

    test('enforces subtype lexical patterns [^DT]* and [^YM]*(T.*)?', () {
      final ym = XsdDatatypes.yearMonthDuration;
      final dt = XsdDatatypes.dayTimeDuration;

      expect(ym.tryCanonicalize('P0Y'), 'P0M');
      expect(ym.tryCanonicalize('-P0M'), 'P0M');
      expect(ym.tryCanonicalize('P2Y3M'), 'P2Y3M');

      // "PT0S" and "P1Y0D" have seconds == 0, yet violate yearMonthDuration's
      // lexical pattern facet [^DT]*!
      expect(ym.isValidLexical('PT0S'), isFalse);
      expect(ym.isValidLexical('P1Y0D'), isFalse);
      expect(ym.tryDecode('PT0S'), isNull);

      expect(dt.tryCanonicalize('PT0S'), 'PT0S');
      expect(dt.tryCanonicalize('P0D'), 'PT0S');
      expect(dt.tryCanonicalize('P2DT12H'), 'P2DT12H');

      // "P0Y" and "P0M1D" have months == 0, yet violate dayTimeDuration's
      // lexical pattern facet [^YM]*(T.*)?!
      expect(dt.isValidLexical('P0Y'), isFalse);
      expect(dt.isValidLexical('P0M'), isFalse);
      expect(dt.isValidLexical('P0M1D'), isFalse);

      // Zero duration across yearMonthDuration and dayTimeDuration shares the
      // exact same XsdDuration and XsdValueKey!
      final zeroYm = ym.decode('P0Y');
      final zeroDt = dt.decode('PT0S');
      expect(zeroYm, equals(zeroDt));
      expect(ym.valueKey(zeroYm), equals(dt.valueKey(zeroDt)));
      expect(ym.encode(XsdDuration.zero), 'P0M');
      expect(dt.encode(XsdDuration.zero), 'PT0S');

      // Domain checks on encode / valueKey.
      expect(() => ym.encode(XsdDuration.parse('PT1S')), throwsFormatException);
      expect(() => dt.encode(XsdDuration.parse('P1M')), throwsFormatException);
      expect(
        () => dt.valueKey(XsdDuration.parse('P1M')),
        throwsFormatException,
      );
    });

    test(
      'rejects malformed durations, du-sign violations, and lossy bridges',
      () {
        for (final bad in [
          '',
          'P',
          '-P',
          '+P1Y',
          'P1YT',
          'PT',
          'P1M2Y',
          'PT1S2M',
          'P1.5Y',
          'PT1.5H',
          'PT5.S',
          'PT.5S',
          ' P1Y',
        ]) {
          expect(
            XsdDatatypes.duration.isValidLexical(bad),
            isFalse,
            reason: bad,
          );
          expect(XsdDuration.tryParse(bad), isNull, reason: bad);
          expect(() => XsdDuration.parse(bad), throwsFormatException);
        }

        // Opposite non-zero signs throw ArgumentError in programmatic constructor.
        expect(
          () => XsdDuration(months: 1, seconds: XsdDecimal.parse('-1')),
          throwsArgumentError,
        );
        expect(
          () => XsdDuration(months: -1, seconds: XsdDecimal.parse('1')),
          throwsArgumentError,
        );

        // Guarded Dart Duration bridges.
        final d = const Duration(hours: 2, minutes: 3, microseconds: 500);
        final xsdD = XsdDuration.fromDartDuration(d);
        expect(xsdD.toString(), 'PT2H3M0.0005S');
        expect(xsdD.toDartDuration(), equals(d));

        final withMonths = XsdDuration.parse('P1M');
        expect(withMonths.tryToDartDuration(), isNull);
        expect(() => withMonths.toDartDuration(), throwsUnsupportedError);

        final nanoSec = XsdDuration.parse('PT0.000000001S');
        expect(nanoSec.tryToDartDuration(), isNull);
        expect(() => nanoSec.toDartDuration(), throwsUnsupportedError);
      },
    );
  });

  group('XsdDateTime, dateTime & dateTimeStamp', () {
    test('enforces proleptic Gregorian year 0000, 24:00:00 rollover, and 7-property ==', () {
      // Astronomical year 0000 (= 1 BCE) is a leap year!
      final leapBce = XsdDatatypes.dateTime.decode('0000-02-29T12:00:00Z');
      expect(leapBce.year, 0);
      expect(leapBce.month, 2);
      expect(leapBce.day, 29);
      expect(leapBce.timezoneOffsetMinutes, 0);
      expect(leapBce.toString(), '0000-02-29T12:00:00Z');

      // Non-leap century -0100 rejects Feb 29; leap century -0400 accepts Feb 29.
      expect(
        XsdDatatypes.dateTime.isValidLexical('-0100-02-29T00:00:00'),
        isFalse,
      );
      expect(
        XsdDatatypes.dateTime.isValidLexical('-0400-02-29T00:00:00'),
        isTrue,
      );

      // End-of-day 24:00:00(.0*) rolls to next day 00:00:00 at construction & parse!
      expect(
        XsdDatatypes.dateTime.tryCanonicalize('2026-12-31T24:00:00.00-05:00'),
        '2027-01-01T00:00:00-05:00',
      );
      expect(XsdDateTime(2024, 2, 28, 24, 0).toString(), '2024-02-29T00:00:00');

      // ±00:00 normalizes to Z (0), while -05:00, Z, and unzoned stay distinct
      // under XSD 1.1 7-property value identity!
      final ny = XsdDatatypes.dateTime.decode('2026-11-16T07:00:00-05:00');
      final utc = XsdDatatypes.dateTime.decode('2026-11-16T12:00:00+00:00');
      final unzoned = XsdDatatypes.dateTime.decode('2026-11-16T12:00:00');
      expect(utc.toString(), '2026-11-16T12:00:00Z');
      expect(ny, isNot(equals(utc)));
      expect(utc, isNot(equals(unzoned)));
      expect(
        XsdDatatypes.dateTime.valueKey(ny),
        isNot(equals(XsdDatatypes.dateTime.valueKey(utc))),
      );

      // dateTimeStamp requires timezoneOffsetMinutes != null.
      expect(
        XsdDatatypes.dateTimeStamp.isValidLexical('2026-11-16T12:00:00Z'),
        isTrue,
      );
      expect(
        XsdDatatypes.dateTimeStamp.isValidLexical('2026-11-16T12:00:00'),
        isFalse,
      );
      expect(
        () => XsdDatatypes.dateTimeStamp.encode(unzoned),
        throwsFormatException,
      );
      expect(
        XsdDatatypes.dateTimeStamp.valueKey(utc),
        equals(XsdDatatypes.dateTime.valueKey(utc)),
      );
    });

    test(
      'rejects -0000, +year, >4-digit leading zero, leap second 60, and bad tz',
      () {
        for (final bad in [
          '-0000-01-01T00:00:00Z',
          '+2026-01-01T00:00:00Z',
          '999-01-01T00:00:00Z',
          '010000-01-01T00:00:00Z',
          '2026-02-29T00:00:00Z',
          '2026-11-16T24:00:00.1Z',
          '2026-11-16T24:01:00Z',
          '2026-11-16T23:59:60Z', // leap second 60 disallowed in XSD 1.1
          '2026-11-16T12:00:00.',
          '2026-11-16T12:00:00+00:60', // minute >= 60 disallowed even if 60 <= 840!
          '2026-11-16T12:00:00+14:01',
          '2026-11-16T12:00:00-15:00',
        ]) {
          expect(
            XsdDatatypes.dateTime.isValidLexical(bad),
            isFalse,
            reason: bad,
          );
          expect(XsdDateTime.tryParse(bad), isNull, reason: bad);
          expect(() => XsdDateTime.parse(bad), throwsFormatException);
        }
      },
    );

    test('converts cleanly to/from dart:core DateTime with runtime precision guards', () {
      final ny = XsdDateTime.parse('2026-11-16T07:00:00.125-05:00');
      final utcDt = ny.toUtcDateTime();
      expect(utcDt.isUtc, isTrue);
      expect(utcDt, DateTime.utc(2026, 11, 16, 12, 0, 0, 125));

      final roundTripped = XsdDateTime.fromDateTime(utcDt);
      expect(roundTripped.toString(), '2026-11-16T12:00:00.125Z');

      // Unzoned XsdDateTime cannot convert to UTC DateTime.
      final unzoned = XsdDateTime.parse('2026-11-16T12:00:00');
      expect(unzoned.tryToUtcDateTime(), isNull);
      expect(() => unzoned.toUtcDateTime(), throwsUnsupportedError);

      // Sub-millisecond microseconds: supported on VM/Wasm, rejected on dart2js!
      final microTs = XsdDateTime.parse('2026-11-16T12:00:00.000500Z');
      if (identical(1, 1.0)) {
        expect(microTs.tryToUtcDateTime(), isNull);
      } else {
        expect(microTs.tryToUtcDateTime()!.microsecond, 500);
      }

      // Nanosecond precision exceeds DateTime on all runtimes.
      final nanoTs = XsdDateTime.parse('2026-11-16T12:00:00.000000001Z');
      expect(nanoTs.tryToUtcDateTime(), isNull);

      // Astronomical year beyond ±100,000,000 days (~±273,790 years) parses in
      // XsdDateTime up to ±(2^53 - 1) while tryToUtcDateTime returns null.
      final farFuture = XsdDateTime.parse('9007199254740991-12-31T23:59:59Z');
      expect(farFuture.year, XsdDateTime.maxSafeYear);
      expect(farFuture.tryToUtcDateTime(), isNull);
    });
  });

  group('Partial Calendar Types (date, time, gYear, gYearMonth, gMonth, gMonthDay, gDay)', () {
    test(
      'parses, canonicalizes, and enforces field invariants across all 7 types',
      () {
        expect(
          XsdDatatypes.date.tryCanonicalize('2026-11-16+00:00'),
          '2026-11-16Z',
        );
        expect(XsdDatatypes.date.decode('-0044-03-15').year, -44);
        expect(XsdDatatypes.date.isValidLexical('2026-02-29'), isFalse);

        // xsd:time wraps 24:00:00 to 00:00:00!
        expect(
          XsdDatatypes.time.tryCanonicalize('24:00:00.00-05:00'),
          '00:00:00-05:00',
        );
        expect(XsdTime(24, 0).toString(), '00:00:00');
        expect(() => XsdTime(24, 1), throwsRangeError);

        expect(XsdDatatypes.gYear.tryCanonicalize('0000-00:00'), '0000Z');
        expect(XsdDatatypes.gYear.decode('12345').year, 12345);
        expect(XsdDatatypes.gYear.isValidLexical('+2026'), isFalse);

        expect(
          XsdDatatypes.gYearMonth.tryCanonicalize('2026-11+02:00'),
          '2026-11+02:00',
        );
        expect(XsdDatatypes.gYearMonth.isValidLexical('2026-13'), isFalse);

        expect(XsdDatatypes.gMonth.tryCanonicalize('--02-00:00'), '--02Z');
        expect(XsdDatatypes.gMonth.isValidLexical('--00'), isFalse);
        expect(XsdDatatypes.gMonth.isValidLexical('--02--'), isFalse);

        // xsd:gMonthDay validates against leap year 1972 (--02-29 valid, --02-30 invalid).
        expect(XsdDatatypes.gMonthDay.tryCanonicalize('--02-29Z'), '--02-29Z');
        expect(XsdDatatypes.gMonthDay.isValidLexical('--02-30'), isFalse);
        expect(XsdDatatypes.gMonthDay.isValidLexical('--04-31'), isFalse);
        expect(() => XsdGMonthDay(2, 30), throwsRangeError);

        expect(XsdDatatypes.gDay.tryCanonicalize('---31+14:00'), '---31+14:00');
        expect(XsdDatatypes.gDay.isValidLexical('---00'), isFalse);
        expect(XsdDatatypes.gDay.isValidLexical('---32'), isFalse);
      },
    );

    test('exercises constructors, parse/tryParse, getters, ==, hashCode, and error branches across all calendar & duration types', () {
      // XsdDate
      final d1 = XsdDate(2026, 11, 16, timezoneOffsetMinutes: -300);
      final d2 = XsdDate.parse('2026-11-16-05:00');
      expect(d1, equals(d2));
      expect(d1.hashCode, equals(d2.hashCode));
      expect(d1.year, 2026);
      expect(d1.month, 11);
      expect(d1.day, 16);
      expect(d1.timezoneOffsetMinutes, -300);
      expect(XsdDate.tryParse('bad'), isNull);
      expect(() => XsdDate.parse('bad'), throwsFormatException);
      expect(
        () => XsdDatatypes.date.decode('2026-00-01'),
        throwsFormatException,
      );
      expect(XsdDatatypes.date.encode(d1), '2026-11-16-05:00');
      expect(XsdDatatypes.date.isValidValue(d1), isTrue);
      expect(XsdDatatypes.date.isValidValue('2026-11-16'), isFalse);
      expect(
        XsdDatatypes.date.valueKey(d1),
        equals(XsdDatatypes.date.valueKey(d2)),
      );

      // XsdTime
      final t1 = XsdTime(14, 30, XsdDecimal.parse('5.25'), 0);
      final t2 = XsdTime.parse('14:30:05.250Z');
      expect(t1, equals(t2));
      expect(t1.hashCode, equals(t2.hashCode));
      expect(t1.hour, 14);
      expect(t1.minute, 30);
      expect(t1.second, XsdDecimal.parse('5.25'));
      expect(t1.timezoneOffsetMinutes, 0);
      expect(XsdTime.tryParse('bad'), isNull);
      expect(() => XsdTime.parse('bad'), throwsFormatException);
      expect(() => XsdTime(0, 0, XsdDecimal.fromInt(60)), throwsRangeError);
      expect(XsdDatatypes.time.encode(t1), '14:30:05.25Z');
      expect(
        XsdDatatypes.time.valueKey(t1),
        equals(XsdDatatypes.time.valueKey(t2)),
      );

      // XsdGYear
      final gy1 = XsdGYear(-44, timezoneOffsetMinutes: 120);
      final gy2 = XsdGYear.parse('-0044+02:00');
      expect(gy1, equals(gy2));
      expect(gy1.hashCode, equals(gy2.hashCode));
      expect(gy1.year, -44);
      expect(gy1.timezoneOffsetMinutes, 120);
      expect(XsdGYear.tryParse('bad'), isNull);
      expect(() => XsdGYear.parse('bad'), throwsFormatException);
      expect(XsdDatatypes.gYear.encode(gy1), '-0044+02:00');
      expect(
        XsdDatatypes.gYear.valueKey(gy1),
        equals(XsdDatatypes.gYear.valueKey(gy2)),
      );

      // XsdGYearMonth
      final gym1 = XsdGYearMonth(2026, 4);
      final gym2 = XsdGYearMonth.parse('2026-04');
      expect(gym1, equals(gym2));
      expect(gym1.hashCode, equals(gym2.hashCode));
      expect(gym1.year, 2026);
      expect(gym1.month, 4);
      expect(gym1.timezoneOffsetMinutes, isNull);
      expect(XsdGYearMonth.tryParse('2026'), isNull);
      expect(() => XsdGYearMonth.parse('2026'), throwsFormatException);
      expect(XsdDatatypes.gYearMonth.encode(gym1), '2026-04');
      expect(
        XsdDatatypes.gYearMonth.valueKey(gym1),
        equals(XsdDatatypes.gYearMonth.valueKey(gym2)),
      );

      // XsdGMonth
      final gm1 = XsdGMonth(11, timezoneOffsetMinutes: 0);
      final gm2 = XsdGMonth.parse('--11Z');
      expect(gm1, equals(gm2));
      expect(gm1.hashCode, equals(gm2.hashCode));
      expect(gm1.month, 11);
      expect(gm1.timezoneOffsetMinutes, 0);
      expect(XsdGMonth.tryParse('11'), isNull);
      expect(() => XsdGMonth.parse('11'), throwsFormatException);
      expect(XsdDatatypes.gMonth.encode(gm1), '--11Z');
      expect(
        XsdDatatypes.gMonth.valueKey(gm1),
        equals(XsdDatatypes.gMonth.valueKey(gm2)),
      );

      // XsdGMonthDay
      final gmd1 = XsdGMonthDay(2, 29, timezoneOffsetMinutes: -480);
      final gmd2 = XsdGMonthDay.parse('--02-29-08:00');
      expect(gmd1, equals(gmd2));
      expect(gmd1.hashCode, equals(gmd2.hashCode));
      expect(gmd1.month, 2);
      expect(gmd1.day, 29);
      expect(gmd1.timezoneOffsetMinutes, -480);
      expect(XsdGMonthDay.tryParse('--02'), isNull);
      expect(() => XsdGMonthDay.parse('--02'), throwsFormatException);
      expect(XsdDatatypes.gMonthDay.encode(gmd1), '--02-29-08:00');
      expect(
        XsdDatatypes.gMonthDay.valueKey(gmd1),
        equals(XsdDatatypes.gMonthDay.valueKey(gmd2)),
      );

      // XsdGDay
      final gd1 = XsdGDay(31);
      final gd2 = XsdGDay.parse('---31');
      expect(gd1, equals(gd2));
      expect(gd1.hashCode, equals(gd2.hashCode));
      expect(gd1.day, 31);
      expect(gd1.timezoneOffsetMinutes, isNull);
      expect(XsdGDay.tryParse('--31'), isNull);
      expect(() => XsdGDay.parse('--31'), throwsFormatException);
      expect(XsdDatatypes.gDay.encode(gd1), '---31');
      expect(
        XsdDatatypes.gDay.valueKey(gd1),
        equals(XsdDatatypes.gDay.valueKey(gd2)),
      );

      // Local DateTime round-trip, XsdDateTime error branches & duration edge cases.
      final dtA = XsdDateTime.parse('2026-11-16T07:00:00-05:00');
      final dtB = XsdDateTime.parse('2026-11-16T07:00:00-05:00');
      expect(dtA, equals(dtB));
      expect(dtA.hashCode, equals(dtB.hashCode));
      expect(dtA, isNot(equals(XsdDateTime(2025, 11, 16, 7, 0, null, -300))));
      expect(dtA, isNot(equals(XsdDateTime(2026, 10, 16, 7, 0, null, -300))));
      expect(dtA, isNot(equals(XsdDateTime(2026, 11, 15, 7, 0, null, -300))));
      expect(dtA, isNot(equals(XsdDateTime(2026, 11, 16, 8, 0, null, -300))));
      expect(dtA, isNot(equals(XsdDateTime(2026, 11, 16, 7, 1, null, -300))));
      expect(
        dtA,
        isNot(
          equals(XsdDateTime(2026, 11, 16, 7, 0, XsdDecimal.fromInt(1), -300)),
        ),
      );
      expect(
        d1,
        isNot(equals(XsdDate(2026, 11, 17, timezoneOffsetMinutes: -300))),
      );
      expect(t1, isNot(equals(XsdTime(14, 31, XsdDecimal.parse('5.25'), 0))));
      expect(gy1, isNot(equals(XsdGYear(-45, timezoneOffsetMinutes: 120))));
      expect(gym1, isNot(equals(XsdGYearMonth(2026, 5))));
      expect(gm1, isNot(equals(XsdGMonth(10, timezoneOffsetMinutes: 0))));
      expect(
        gmd1,
        isNot(equals(XsdGMonthDay(2, 28, timezoneOffsetMinutes: -480))),
      );
      expect(gd1, isNot(equals(XsdGDay(30))));

      for (final badCal in [
        '2026-04-31',
        '12:60:00',
        '25:00:00',
        '2026-00',
        '--13-01',
      ]) {
        expect(XsdDate.tryParse(badCal), isNull);
        expect(XsdTime.tryParse(badCal), isNull);
        expect(XsdGYearMonth.tryParse(badCal), isNull);
        expect(XsdGMonthDay.tryParse(badCal), isNull);
      }

      final localNow = DateTime(2026, 6, 15, 10, 20, 30);
      if (localNow.timeZoneOffset.inSeconds % 60 == 0 &&
          localNow.timeZoneOffset.inMinutes.abs() <= 840) {
        final fromLocal = XsdDateTime.fromDateTime(localNow);
        expect(fromLocal.toUtcDateTime(), equals(localNow.toUtc()));
      }
      expect(() => XsdDateTime(2026, 1, 1, 25), throwsRangeError);
      expect(() => XsdDateTime(2026, 1, 1, 24, 1), throwsRangeError);
      expect(
        () => XsdDateTime(2026, 1, 1, 0, 0, XsdDecimal.fromInt(60)),
        throwsRangeError,
      );
      expect(
        () => XsdDateTime(XsdDateTime.maxSafeYear, 12, 31, 24, 0),
        throwsRangeError,
      );
      expect(
        XsdDatatypes.dateTime.isValidLexical(
          '9007199254740991-12-31T24:00:00Z',
        ),
        isFalse,
      );
      expect(
        XsdDatatypes.dateTime.isValidLexical(
          '9007199254740992-01-01T00:00:00Z',
        ),
        isFalse,
      );
      expect(
        XsdDatatypes.dateTime.isValidLexical(
          '9007199254740990-01-01T00:00:00Z',
        ),
        isTrue,
      );
      expect(
        XsdDatatypes.dateTimeStamp.isValidValue(XsdDateTime(2026, 1, 1)),
        isFalse,
      );
      expect(
        XsdDatatypes.dateTimeStamp.isValidValue(
          XsdDateTime(2026, 1, 1, 0, 0, null, 0),
        ),
        isTrue,
      );
      expect(
        () => XsdDatatypes.dateTimeStamp.valueKey(XsdDateTime(2026, 1, 1)),
        throwsFormatException,
      );
      expect(() => XsdDatatypes.dateTime.decode('bad'), throwsFormatException);
      expect(
        XsdDatatypes.dateTime.isValidLexical('2026-11-16T12:00:00Zextra'),
        isFalse,
      );
      expect(
        XsdDatatypes.dateTime.isValidLexical('2026-11-16T12:00:00?00:00'),
        isFalse,
      );
      expect(XsdDatatypes.time.isValidLexical('24:00:00'), isTrue);
      expect(XsdGYear.tryParse(''), isNull);
      expect(XsdGYear.parse('8000000000000000').year, 8000000000000000);
      expect(XsdGYear.parse('9007199254740991').year, 9007199254740991);
      expect(XsdGYear.tryParse('9007199254740992'), isNull);
      expect(XsdDate.tryParse('2026-11-16+99:00'), isNull);
      expect(XsdTime.tryParse('12:00:00+99:00'), isNull);
      expect(XsdGYear.tryParse('2026+99:00'), isNull);
      expect(XsdGYearMonth.tryParse('2026-11+99:00'), isNull);
      expect(XsdGMonth.tryParse('--11+99:00'), isNull);
      expect(XsdGMonthDay.tryParse('--02-29+99:00'), isNull);
      expect(XsdGDay.tryParse('---15+99:00'), isNull);

      // Duration edge branches.
      expect(
        XsdDuration(months: 0, seconds: XsdDecimal.zero),
        same(XsdDuration.zero),
      );
      expect(
        XsdDuration.fromDartDuration(Duration.zero),
        same(XsdDuration.zero),
      );
      expect(XsdDuration.zero.toDartDuration(), Duration.zero);
      expect(XsdDatatypes.duration.isValidLexical('P0Y'), isTrue);
      expect(
        XsdDuration.parse('P0DT0H0M0.5S').seconds,
        XsdDecimal.parse('0.5'),
      );
      final negDur = XsdDuration.parse('-P1Y2M3DT4H5M6.7S');
      expect(
        negDur.hashCode,
        equals(XsdDuration.parse('-P14M3DT4H5M6.70S').hashCode),
      );
      expect(
        XsdDuration.parse('P750599937895082Y').months,
        750599937895082 * 12,
      );
      expect(XsdDuration.tryParse('P750599937895083Y'), isNull);
      expect(
        XsdDuration.parse('PT999999999999999999999S').tryToDartDuration(),
        isNull,
      );
      expect(
        () => XsdDuration(months: XsdDuration.maxSafeMonths + 1),
        throwsRangeError,
      );
      expect(XsdDatatypes.duration.isValidValue(XsdDuration.zero), isTrue);
      expect(XsdDatatypes.duration.isValidValue('PT0S'), isFalse);
      expect(() => XsdDatatypes.duration.decode('bad'), throwsFormatException);

      // Exact 4,096-significant-digit boundary checks across D, H, M, and S.
      for (final validBoundary in [
        'P1${'0' * 4091}D', // 8.64 * 10^4095 seconds (4,096 digits)
        'PT1${'0' * 4092}H', // 3.60 * 10^4095 seconds (4,096 digits)
        'PT1${'0' * 4094}M', // 6.00 * 10^4095 seconds (4,096 digits)
        'PT${'9' * 4096}S', // 10^4096 - 1 seconds (4,096 digits)
      ]) {
        expect(
          XsdDatatypes.duration.isValidLexical(validBoundary),
          isTrue,
          reason: validBoundary,
        );
        expect(XsdDuration.tryParse(validBoundary), isNotNull);
      }

      for (final badDur in [
        '-',
        'P',
        'PT',
        'P1YT',
        'P12',
        'P1Y1Y',
        'P1M1M',
        'P1D1D',
        'P1X',
        'PT1H1H',
        'PT1M1M',
        'PT1S1S',
        'PT1X',
        'PT12',
        'PT1.S',
        'PT1.5H',
        'P99999999999999999Y',
        'P99999999999999999M',
        'P2${'0' * 4091}D',
        'P${'9' * 4093}D',
        'PT3${'0' * 4092}H',
        'PT${'9' * 4094}H',
        'PT2${'0' * 4094}M',
        'PT${'9' * 4096}M',
        'PT${'9' * 4097}S',
        'PT1S.${'9' * 4096}',
        'PT1.${'9' * 4096}S',
        'P${'9' * 4091}DT${'9' * 4096}S',
        'PT1M${'9' * 4096}S',
      ]) {
        expect(
          XsdDatatypes.duration.isValidLexical(badDur),
          isFalse,
          reason: badDur,
        );
        expect(XsdDuration.tryParse(badDur), isNull, reason: badDur);
      }
    });
  });

  group('W3C XSD 1.1 Part 2 Partial & Timeline Ordering (1.2.0)', () {
    test('exposes XsdOrdering convenience getters and keeps partial types non-Comparable', () {
      expect(XsdOrdering.less.isLess, isTrue);
      expect(XsdOrdering.less.isLessOrEqual, isTrue);
      expect(XsdOrdering.less.isEqual, isFalse);
      expect(XsdOrdering.less.isGreater, isFalse);
      expect(XsdOrdering.less.isGreaterOrEqual, isFalse);
      expect(XsdOrdering.less.isDeterminate, isTrue);
      expect(XsdOrdering.less.isIndeterminate, isFalse);

      expect(XsdOrdering.equal.isLess, isFalse);
      expect(XsdOrdering.equal.isLessOrEqual, isTrue);
      expect(XsdOrdering.equal.isEqual, isTrue);
      expect(XsdOrdering.equal.isGreater, isFalse);
      expect(XsdOrdering.equal.isGreaterOrEqual, isTrue);
      expect(XsdOrdering.equal.isDeterminate, isTrue);
      expect(XsdOrdering.equal.isIndeterminate, isFalse);

      expect(XsdOrdering.greater.isLess, isFalse);
      expect(XsdOrdering.greater.isLessOrEqual, isFalse);
      expect(XsdOrdering.greater.isEqual, isFalse);
      expect(XsdOrdering.greater.isGreater, isTrue);
      expect(XsdOrdering.greater.isGreaterOrEqual, isTrue);
      expect(XsdOrdering.greater.isDeterminate, isTrue);
      expect(XsdOrdering.greater.isIndeterminate, isFalse);

      expect(XsdOrdering.indeterminate.isLess, isFalse);
      expect(XsdOrdering.indeterminate.isLessOrEqual, isFalse);
      expect(XsdOrdering.indeterminate.isEqual, isFalse);
      expect(XsdOrdering.indeterminate.isGreater, isFalse);
      expect(XsdOrdering.indeterminate.isGreaterOrEqual, isFalse);
      expect(XsdOrdering.indeterminate.isDeterminate, isFalse);
      expect(XsdOrdering.indeterminate.isIndeterminate, isTrue);

      final nonComparableInstances = <Object>[
        XsdDateTime.parse('2002-10-10T12:00:00Z'),
        XsdDate.parse('2002-10-10Z'),
        XsdTime.parse('12:00:00Z'),
        XsdGYear.parse('2002Z'),
        XsdGYearMonth.parse('2002-10Z'),
        XsdGMonth.parse('--10Z'),
        XsdGMonthDay.parse('--10-10Z'),
        XsdGDay.parse('---10Z'),
        XsdDuration.parse('P1Y'),
      ];
      for (final instance in nonComparableInstances) {
        expect(instance is Comparable<Object?>, isFalse);
      }
    });

    test('orders XsdDateTime across timezones, ±14:00 cushions, and 53-bit years while preserving 7-property ==', () {
      final utc = XsdDateTime.parse('2002-10-10T17:00:00Z');
      final ny = XsdDateTime.parse('2002-10-10T12:00:00-05:00');
      expect(utc, isNot(equals(ny)));
      expect(
        XsdDatatypes.dateTime.valueKey(utc),
        isNot(equals(XsdDatatypes.dateTime.valueKey(ny))),
      );
      expect(utc.compareTimelineTo(ny), XsdOrdering.equal);
      expect(ny.compareTimelineTo(utc), XsdOrdering.equal);
      expect(utc.compareTimelineTo(utc), XsdOrdering.equal);

      // Year-boundary cross-timezone equality (|yearA - yearB| == 1).
      final nye = XsdDateTime.parse('2024-12-31T21:00:00-05:00');
      final nyDay = XsdDateTime.parse('2025-01-01T02:00:00Z');
      expect(nye.compareTimelineTo(nyDay), XsdOrdering.equal);

      // Identical-timezone fast path (both unzoned & fractional scale 4096).
      final unzA = XsdDateTime.parse('2002-10-10T12:00:00.${'0' * 4095}1');
      final unzB = XsdDateTime.parse('2002-10-10T12:00:00.${'0' * 4095}2');
      expect(unzA.compareTimelineTo(unzB), XsdOrdering.less);
      expect(unzB.compareTimelineTo(unzA), XsdOrdering.greater);

      // ±14:00 (±840 min) indeterminate cushion vs ±14:00:01 / sub-second determinate edges.
      final unzNoon = XsdDateTime.parse('2002-10-10T12:00:00');
      final minus14h = XsdDateTime.parse('2002-10-09T22:00:00Z');
      final minus14h1s = XsdDateTime.parse('2002-10-09T21:59:59Z');
      final plus14h = XsdDateTime.parse('2002-10-11T02:00:00Z');
      final plus14h1s = XsdDateTime.parse('2002-10-11T02:00:01Z');
      final plus14hNano = XsdDateTime.parse('2002-10-11T02:00:00.000000001Z');

      expect(unzNoon.compareTimelineTo(minus14h), XsdOrdering.indeterminate);
      expect(minus14h.compareTimelineTo(unzNoon), XsdOrdering.indeterminate);
      expect(unzNoon.compareTimelineTo(minus14h1s), XsdOrdering.greater);
      expect(minus14h1s.compareTimelineTo(unzNoon), XsdOrdering.less);

      expect(unzNoon.compareTimelineTo(plus14h), XsdOrdering.indeterminate);
      expect(plus14h.compareTimelineTo(unzNoon), XsdOrdering.indeterminate);
      expect(unzNoon.compareTimelineTo(plus14h1s), XsdOrdering.less);
      expect(plus14h1s.compareTimelineTo(unzNoon), XsdOrdering.greater);
      expect(unzNoon.compareTimelineTo(plus14hNano), XsdOrdering.less);
      expect(plus14hNano.compareTimelineTo(unzNoon), XsdOrdering.greater);

      final unzPlusNano = XsdDateTime.parse('2002-10-10T12:00:00.000000001');
      final zonedPlus14 = XsdDateTime.parse('2002-10-10T12:00:00+14:00');
      expect(unzPlusNano.compareTimelineTo(zonedPlus14), XsdOrdering.greater);
      expect(zonedPlus14.compareTimelineTo(unzPlusNano), XsdOrdering.less);

      // Year-gap fast path up to ±(2^53 - 1).
      final minYear = XsdDateTime.parse('-9007199254740991-12-31T23:59:59');
      final maxYear = XsdDateTime.parse('9007199254740991-01-01T00:00:00Z');
      final nearMaxYear = XsdDateTime.parse('9007199254740989-12-31T23:59:59');
      expect(minYear.compareTimelineTo(maxYear), XsdOrdering.less);
      expect(maxYear.compareTimelineTo(minYear), XsdOrdering.greater);
      expect(nearMaxYear.compareTimelineTo(maxYear), XsdOrdering.less);
    });

    test('orders XsdDate, XsdTime, and XsdG* with 1972-02-29 leap baseline and zoned month-end clamping', () {
      // XsdDate cross-timezone equality & ±14:00 boundaries.
      final dA = XsdDate.parse('2002-10-10-14:00');
      final dB = XsdDate.parse('2002-10-11+10:00');
      expect(dA, isNot(equals(dB)));
      expect(dA.compareTimelineTo(dB), XsdOrdering.equal);

      final dUnz = XsdDate.parse('2002-10-10');
      expect(dUnz.compareTimelineTo(dB), XsdOrdering.indeterminate);
      expect(
        dUnz.compareTimelineTo(XsdDate.parse('2002-10-11+09:59')),
        XsdOrdering.less,
      );
      expect(
        dUnz.compareTimelineTo(XsdDate.parse('2002-10-10+14:00')),
        XsdOrdering.indeterminate,
      );
      expect(
        dUnz.compareTimelineTo(XsdDate.parse('2002-10-09-00:01')),
        XsdOrdering.greater,
      );

      // XsdTime: W3C XSD 1.1 §3.3.8.1 linear 1972-12-31 baseline (no 24h modulo wrap).
      final tEqA = XsdTime.parse('05:00:00-03:00');
      final tEqB = XsdTime.parse('10:00:00+02:00');
      expect(tEqA, isNot(equals(tEqB)));
      expect(tEqA.compareTimelineTo(tEqB), XsdOrdering.equal);

      final tLate = XsdTime.parse('23:00:00-03:00');
      final tEarlyUtc = XsdTime.parse('02:00:00Z');
      expect(tLate.compareTimelineTo(tEarlyUtc), XsdOrdering.greater);
      expect(tEarlyUtc.compareTimelineTo(tLate), XsdOrdering.less);

      final tUnz = XsdTime.parse('20:00:00');
      expect(
        tUnz.compareTimelineTo(XsdTime.parse('06:00:00Z')),
        XsdOrdering.indeterminate,
      );
      expect(
        tUnz.compareTimelineTo(XsdTime.parse('05:59:59Z')),
        XsdOrdering.greater,
      );

      // XsdGYear: fills month = 12, day = 31.
      expect(
        XsdGYear.parse('2025Z').compareTimelineTo(XsdGYear.parse('2025-05:00')),
        XsdOrdering.less,
      );
      expect(
        XsdGYear.parse('2025').compareTimelineTo(XsdGYear.parse('2025Z')),
        XsdOrdering.indeterminate,
      );
      expect(
        XsdGYear.parse('2025').compareTimelineTo(XsdGYear.parse('2027Z')),
        XsdOrdering.less,
      );

      // XsdGYearMonth: zoned month-end clamping via daysInCalendarMonth(year, month).
      expect(
        XsdGYearMonth.parse('2023-02Z')
            .compareTimelineTo(XsdGYearMonth.parse('2023-02-05:00')),
        XsdOrdering.less,
      );
      expect(
        XsdGYearMonth.parse('2024-02-14:00')
            .compareTimelineTo(XsdGYearMonth.parse('2024-02+14:00')),
        XsdOrdering.greater,
      );
      expect(
        XsdGYearMonth.parse('2026-04Z')
            .compareTimelineTo(XsdGYearMonth.parse('2026-04+00:00')),
        XsdOrdering.equal,
      );
      expect(
        XsdGYearMonth.parse('2026-04')
            .compareTimelineTo(XsdGYearMonth.parse('2026-04+14:00')),
        XsdOrdering.indeterminate,
      );
      expect(
        XsdGYearMonth.parse('2026-04')
            .compareTimelineTo(XsdGYearMonth.parse('2026-05Z')),
        XsdOrdering.less,
      );

      // XsdGMonth: zoned month-end clamping in leap year 1972 (--02 -> 29, --04 -> 30).
      expect(
        XsdGMonth.parse('--02Z')
            .compareTimelineTo(XsdGMonth.parse('--02-05:00')),
        XsdOrdering.less,
      );
      expect(
        XsdGMonth.parse('--04-14:00')
            .compareTimelineTo(XsdGMonth.parse('--04+14:00')),
        XsdOrdering.greater,
      );
      expect(
        XsdGMonth.parse('--02').compareTimelineTo(XsdGMonth.parse('--02Z')),
        XsdOrdering.indeterminate,
      );
      expect(
        XsdGMonth.parse('--02').compareTimelineTo(XsdGMonth.parse('--03Z')),
        XsdOrdering.less,
      );

      // XsdGMonthDay: 1972-02-29 leap-day ordering and cross-day timezone shifts.
      expect(
        XsdGMonthDay.parse('--02-28Z')
            .compareTimelineTo(XsdGMonthDay.parse('--02-29Z')),
        XsdOrdering.less,
      );
      expect(
        XsdGMonthDay.parse('--02-29Z')
            .compareTimelineTo(XsdGMonthDay.parse('--03-01Z')),
        XsdOrdering.less,
      );
      // 1972-02-28T00:00-14:00 (1972-02-28T14:00Z) > 1972-02-29T00:00+14:00 (1972-02-28T10:00Z),
      // yet < 1972-03-01T00:00+14:00 (1972-02-29T10:00Z) because 1972-02-29 intervenes!
      expect(
        XsdGMonthDay.parse('--02-28-14:00')
            .compareTimelineTo(XsdGMonthDay.parse('--02-29+14:00')),
        XsdOrdering.greater,
      );
      expect(
        XsdGMonthDay.parse('--02-28-14:00')
            .compareTimelineTo(XsdGMonthDay.parse('--03-01+14:00')),
        XsdOrdering.less,
      );

      // XsdGDay: 1972-12-DD reference timeline.
      expect(
        XsdGDay.parse('---15-12:00')
            .compareTimelineTo(XsdGDay.parse('---16+12:00')),
        XsdOrdering.equal,
      );
      expect(
        XsdGDay.parse('---15-14:00')
            .compareTimelineTo(XsdGDay.parse('---16+14:00')),
        XsdOrdering.greater,
      );
      expect(
        XsdGDay.parse('---15').compareTimelineTo(XsdGDay.parse('---15Z')),
        XsdOrdering.indeterminate,
      );
      expect(
        XsdGDay.parse('---15').compareTimelineTo(XsdGDay.parse('---17Z')),
        XsdOrdering.less,
      );
    });

    test('partially orders XsdDuration across 4 W3C baselines and ±maxSafeMonths with 4,096-scale seconds', () {
      // Total-order fast paths.
      expect(
        XsdDuration.parse('P1Y').partialCompareTo(XsdDuration.parse('P12M')),
        XsdOrdering.equal,
      );
      expect(
        XsdDuration.parse('-P2M').partialCompareTo(XsdDuration.parse('P1M')),
        XsdOrdering.less,
      );
      expect(
        XsdDuration.parse('P1MT30S')
            .partialCompareTo(XsdDuration.parse('P1MT1M')),
        XsdOrdering.less,
      );

      // P1M vs P28D..P31D indeterminate window, determinate outside.
      final p1m = XsdDuration.parse('P1M');
      expect(
        p1m.partialCompareTo(XsdDuration.parse('P27DT23H59M59.999S')),
        XsdOrdering.greater,
      );
      for (final d in ['P28D', 'P29D', 'P30D', 'P31D']) {
        expect(
          p1m.partialCompareTo(XsdDuration.parse(d)),
          XsdOrdering.indeterminate,
          reason: 'P1M vs $d',
        );
      }
      expect(
        p1m.partialCompareTo(XsdDuration.parse('P31DT0.001S')),
        XsdOrdering.less,
      );

      // P1Y vs P365D / P366D indeterminate window, determinate outside.
      final p1y = XsdDuration.parse('P1Y');
      expect(
        p1y.partialCompareTo(XsdDuration.parse('P364DT23H59M59S')),
        XsdOrdering.greater,
      );
      expect(
        p1y.partialCompareTo(XsdDuration.parse('P365D')),
        XsdOrdering.indeterminate,
      );
      expect(
        p1y.partialCompareTo(XsdDuration.parse('P366D')),
        XsdOrdering.indeterminate,
      );
      expect(
        p1y.partialCompareTo(XsdDuration.parse('P366DT1S')),
        XsdOrdering.less,
      );

      // Non-linear month-to-day baseline comparisons (P2M vs P1M + P31D / P30D).
      final p2m = XsdDuration.parse('P2M');
      expect(
        p2m.partialCompareTo(XsdDuration.parse('P1M31D')),
        XsdOrdering.indeterminate,
      );
      expect(
        p2m.partialCompareTo(XsdDuration.parse('P1M30D')),
        XsdOrdering.indeterminate,
      );
      expect(
        p2m.partialCompareTo(XsdDuration.parse('P1M32D')),
        XsdOrdering.less,
      );
      expect(
        p2m.partialCompareTo(XsdDuration.parse('P1M28DT23H59M59S')),
        XsdOrdering.greater,
      );

      // Negative mixed durations across BCE / negative fractional floor splitting.
      final neg1m = XsdDuration.parse('-P1M');
      expect(
        neg1m.partialCompareTo(XsdDuration.parse('-P28D')),
        XsdOrdering.indeterminate,
      );
      expect(
        neg1m.partialCompareTo(XsdDuration.parse('-P27DT23H59M59.999S')),
        XsdOrdering.less,
      );
      expect(
        neg1m.partialCompareTo(XsdDuration.parse('-P32D')),
        XsdOrdering.greater,
      );

      // Extreme ±maxSafeMonths (2^53 - 1) combined with 4,096-scale fractional seconds
      // without 53-bit overflow on dart2js or XsdDecimal 4,096-digit RangeError.
      final tinyPosSec = XsdDecimal.parse('0.${'0' * 4095}1');
      final tinyNegSec = XsdDecimal.parse('-0.${'0' * 4095}1');
      final maxDur = XsdDuration(
        months: XsdDuration.maxSafeMonths,
        seconds: tinyPosSec,
      );
      final almostMaxDur = XsdDuration(
        months: XsdDuration.maxSafeMonths - 1,
        seconds: XsdDecimal.fromInt(31 * 86400),
      );
      // Depending on baseline month length (28..31 days), maxMonths - 1 + 31D + 0s
      // vs maxMonths + 10^-4096s is strictly less or strictly greater? Wait:
      // At a 31-day month, (maxMonths - 1) + 31D equals maxMonths + 0s < maxMonths + 10^-4096s!
      // At a 28/30-day month, (maxMonths - 1) + 31D > maxMonths + 10^-4096s!
      // So across the 4 baselines they disagree -> indeterminate!
      final maxVsAlmost = maxDur.partialCompareTo(almostMaxDur);
      expect(maxVsAlmost, XsdOrdering.indeterminate);

      final clearlySmallerMax = XsdDuration(
        months: XsdDuration.maxSafeMonths - 1,
        seconds: XsdDecimal.fromInt(27 * 86400),
      );
      expect(maxDur.partialCompareTo(clearlySmallerMax), XsdOrdering.greater);

      final minDur = XsdDuration(
        months: -XsdDuration.maxSafeMonths,
        seconds: tinyNegSec,
      );
      final lessNegDur = XsdDuration(
        months: -(XsdDuration.maxSafeMonths - 1),
        seconds: XsdDecimal.fromInt(-27 * 86400),
      );
      expect(minDur.partialCompareTo(lessNegDur), XsdOrdering.less);
    });
  });
}
