import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:rfc8785/src/es6_number.dart';
import 'package:rfc8785/src/exception.dart';
import 'package:rfc8785/src/property_sort.dart';
import 'package:test/test.dart';

/// The 168 static IEEE-754 binary64 bit patterns from RFC 8785 Appendix I
/// (`cyberphone/json-canonicalization/testdata/numgen.go`), stored as 32-bit
/// `(hi32, lo32)` word pairs so `chrome:dart2js` never encounters 64-bit integer
/// literals.
const List<int> _kStaticHiLo32 = [
  // Row 1:
  0x00000000, 0x00000000, 0x80000000, 0x00000000,
  0x00000000, 0x00000001, 0x80000000, 0x00000001,
  // Row 2:
  0xc4669669, 0x5dbd1cc3, 0xc43211ed, 0xe4974a35,
  0xc3fce97c, 0xa0f21056, 0xc3c72130, 0x80c1a6ac,
  // Row 3:
  0xc39280f3, 0x9a348556, 0xc35d9b1f, 0x5d20d557,
  0xc327af4c, 0x4a80aaac, 0xc2f2f2a3, 0x6ecd5556,
  // Row 4:
  0xc2be5105, 0x7e155558, 0xc28840d1, 0x31aaaaac,
  0xc253670d, 0xc1555557, 0xc21f0b49, 0x35555557,
  // Row 5:
  0xc1e8d5d4, 0x2aaaaaac, 0xc1b3de43, 0x55555556,
  0xc17fca05, 0x55555556, 0xc1496e6a, 0xaaaaaaab,
  // Row 6:
  0xc1145855, 0x55555555, 0xc0e046aa, 0xaaaaaaab,
  0xc0aa0aaa, 0xaaaaaaaa, 0xc074d555, 0x55555555,
  // Row 7:
  0xc040aaaa, 0xaaaaaaab, 0xc00aaaaa, 0xaaaaaaab,
  0xbfd55555, 0x55555555, 0xbfa11111, 0x11111111,
  // Row 8:
  0xbf6b4e81, 0xb4e81b4f, 0xbf35d867, 0xc3ece2a5,
  0xbf0179ec, 0x9cbd821e, 0xbecbf647, 0x612f3696,
  // Row 9:
  0xbe965e9f, 0x80f29212, 0xbe61e54c, 0x672874db,
  0xbe2ca213, 0xd840baf8, 0xbdf6e80f, 0xe033c8c6,
  // Row 10:
  0xbdc2533f, 0xe68fd3d2, 0xbd8d51ff, 0xd74c861c,
  0xbd5774cc, 0xac3d3817, 0xbd22c3d6, 0xf030f9ac,
  // Row 11:
  0xbcee0624, 0xb3818f79, 0xbcb804ea, 0x293472c7,
  0xbc833721, 0xba905bd3, 0xbc4ebe9c, 0x5db3c61e,
  // Row 12:
  0xbc18987d, 0x17c304e5, 0xbbe3ad30, 0xdfcf371d,
  0xbbaf7b81, 0x6618582f, 0xbb792f9a, 0xb81379bf,
  // Row 13:
  0xbb442615, 0x600f9499, 0xbb101e77, 0x800c76e1,
  0xbad9ca58, 0xcce0be35, 0xbaa4a1e0, 0xa3e6fe90,
  // Row 14:
  0xba708180, 0x831f320d, 0xba3a68cd, 0x9e985016,
  0x44669669, 0x5dbd1cc3, 0x443211ed, 0xe4974a35,
  // Row 15:
  0x43fce97c, 0xa0f21056, 0x43c72130, 0x80c1a6ac,
  0x439280f3, 0x9a348556, 0x435d9b1f, 0x5d20d557,
  // Row 16:
  0x4327af4c, 0x4a80aaac, 0x42f2f2a3, 0x6ecd5556,
  0x42be5105, 0x7e155558, 0x428840d1, 0x31aaaaac,
  // Row 17:
  0x4253670d, 0xc1555557, 0x421f0b49, 0x35555557,
  0x41e8d5d4, 0x2aaaaaac, 0x41b3de43, 0x55555556,
  // Row 18:
  0x417fca05, 0x55555556, 0x41496e6a, 0xaaaaaaab,
  0x41145855, 0x55555555, 0x40e046aa, 0xaaaaaaab,
  // Row 19:
  0x40aa0aaa, 0xaaaaaaaa, 0x4074d555, 0x55555555,
  0x4040aaaa, 0xaaaaaaab, 0x400aaaaa, 0xaaaaaaab,
  // Row 20:
  0x3fd55555, 0x55555555, 0x3fa11111, 0x11111111,
  0x3f6b4e81, 0xb4e81b4f, 0x3f35d867, 0xc3ece2a5,
  // Row 21:
  0x3f0179ec, 0x9cbd821e, 0x3ecbf647, 0x612f3696,
  0x3e965e9f, 0x80f29212, 0x3e61e54c, 0x672874db,
  // Row 22:
  0x3e2ca213, 0xd840baf8, 0x3df6e80f, 0xe033c8c6,
  0x3dc2533f, 0xe68fd3d2, 0x3d8d51ff, 0xd74c861c,
  // Row 23:
  0x3d5774cc, 0xac3d3817, 0x3d22c3d6, 0xf030f9ac,
  0x3cee0624, 0xb3818f79, 0x3cb804ea, 0x293472c7,
  // Row 24:
  0x3c833721, 0xba905bd3, 0x3c4ebe9c, 0x5db3c61e,
  0x3c18987d, 0x17c304e5, 0x3be3ad30, 0xdfcf371d,
  // Row 25:
  0x3baf7b81, 0x6618582f, 0x3b792f9a, 0xb81379bf,
  0x3b442615, 0x600f9499, 0x3b101e77, 0x800c76e1,
  // Row 26:
  0x3ad9ca58, 0xcce0be35, 0x3aa4a1e0, 0xa3e6fe90,
  0x3a708180, 0x831f320d, 0x3a3a68cd, 0x9e985016,
  // Row 27:
  0x40240000, 0x00000000, 0x40140000, 0x00000000,
  0x3fe00000, 0x00000000, 0x3fa99999, 0x9999999a,
  // Row 28:
  0x3f747ae1, 0x47ae147b, 0x3f40624d, 0xd2f1a9fc,
  0x3f0a36e2, 0xeb1c432d, 0x3ed4f8b5, 0x88e368f1,
  // Row 29:
  0x3ea0c6f7, 0xa0b5ed8d, 0x3e6ad7f2, 0x9abcaf48,
  0x3e35798e, 0xe2308c3a, 0x3ed53922, 0x3589fa95,
  // Row 30:
  0x3ed4ff26, 0xcd5a7781, 0x3ed4f95a, 0x762283ff,
  0x3ed4f8c6, 0x0703520c, 0x3ed4f8b7, 0x2f19cd0d,
  // Row 31:
  0x3ed4f8b5, 0xb31c0c8d, 0x3ed4f8b5, 0x8d1c461a,
  0x3ed4f8b5, 0x894f7f0e, 0x3ed4f8b5, 0x88ee37f3,
  // Row 32:
  0x3ed4f8b5, 0x88e47da4, 0x3ed4f8b5, 0x88e3849c,
  0x3ed4f8b5, 0x88e36bb5, 0x3ed4f8b5, 0x88e36937,
  // Row 33:
  0x3ed4f8b5, 0x88e368f8, 0x3ed4f8b5, 0x88e368f1,
  0x3ff00000, 0x00000000, 0xbff00000, 0x00000000,
  // Row 34:
  0xbfefffff, 0xfffffffa, 0xbfefffff, 0xfffffffb,
  0x3fefffff, 0xfffffffa, 0x3fefffff, 0xfffffffb,
  // Row 35:
  0x3fefffff, 0xfffffffc, 0x3fefffff, 0xfffffffe,
  0xbfefffff, 0xffffffff, 0xbfefffff, 0xffffffff,
  // Row 36:
  0x3fefffff, 0xffffffff, 0x3fefffff, 0xffffffff,
  0x3fd33333, 0x33333332, 0x3fd33333, 0x33333333,
  // Row 37:
  0x3fd33333, 0x33333334, 0x00100000, 0x00000000,
  0x000fffff, 0xfffffffd, 0x000fffff, 0xffffffff,
  // Row 38:
  0x7fefffff, 0xffffffff, 0xffefffff, 0xffffffff,
  0x43400000, 0x00000000, 0xc3400000, 0x00000000,
  // Row 39:
  0x44300000, 0x00000000, 0x44b52d02, 0xc7e14af5,
  0x44b52d02, 0xc7e14af6, 0x44b52d02, 0xc7e14af7,
  // Row 40:
  0x444b1ae4, 0xd6e2ef4e, 0x444b1ae4, 0xd6e2ef4f,
  0x444b1ae4, 0xd6e2ef50, 0x3eb0c6f7, 0xa0b5ed8c,
  // Row 41:
  0x3eb0c6f7, 0xa0b5ed8d, 0x41b3de43, 0x55555553,
  0x41b3de43, 0x55555554, 0x41b3de43, 0x55555555,
  // Row 42:
  0x41b3de43, 0x55555556, 0x41b3de43, 0x55555557,
  0xbecbf647, 0x612f3696, 0x43143ff3, 0xc1cb0959,
];

const int _kHexChars = 16;
const String _kHexAlphabet = '0123456789abcdef';

final class _DigestCollector implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}
}

double _float64FromWords(ByteData scratch, int hi32, int lo32) {
  scratch.setUint32(0, hi32, Endian.big);
  scratch.setUint32(4, lo32, Endian.big);
  return scratch.getFloat64(0, Endian.big);
}

int _appendHexU64(Uint8List buf, int pos, int hi32, int lo32) {
  var out = pos;
  if (hi32 == 0) {
    if (lo32 == 0) {
      buf[out++] = 0x30;
      return out;
    }
    var started = false;
    for (var shift = 28; shift >= 0; shift -= 4) {
      final nibble = (lo32 >>> shift) & 0xF;
      if (nibble != 0 || started) {
        buf[out++] = _kHexAlphabet.codeUnitAt(nibble);
        started = true;
      }
    }
    return out;
  }

  var started = false;
  for (var shift = 28; shift >= 0; shift -= 4) {
    final nibble = (hi32 >>> shift) & 0xF;
    if (nibble != 0 || started) {
      buf[out++] = _kHexAlphabet.codeUnitAt(nibble);
      started = true;
    }
  }
  for (var shift = 28; shift >= 0; shift -= 4) {
    final nibble = (lo32 >>> shift) & 0xF;
    buf[out++] = _kHexAlphabet.codeUnitAt(nibble);
  }
  return out;
}

Map<int, String> _runEs6OracleCheckpoints(List<int> checkpoints) {
  final maxLines = checkpoints.last;
  final collectors = <_DigestCollector>[
    for (var i = 0; i < checkpoints.length; i++) _DigestCollector(),
  ];
  final sinks = [for (final c in collectors) sha256.startChunkedConversion(c)];

  final wordScratch = ByteData(8);
  var block = Uint8List(32);
  var blockView = ByteData.sublistView(block);
  var blockOffset =
      32; // Triggers initial sha256(Uint8List(32)) on first PRNG read.

  const staticCount = 168;
  const serialCount = 2000;
  var stateIdx = 0;

  final chunkBuf = Uint8List(65536);
  var chunkLen = 0;
  var activeSinkStart = 0;

  void flushChunk() {
    if (chunkLen == 0) {
      return;
    }
    final slice = Uint8List.sublistView(chunkBuf, 0, chunkLen);
    for (var s = activeSinkStart; s < sinks.length; s++) {
      sinks[s].add(slice);
    }
    chunkLen = 0;
  }

  final results = <int, String>{};

  for (var line = 1; line <= maxLines; line++) {
    int hi32;
    int lo32;
    double value;

    if (stateIdx < staticCount) {
      final pairIdx = stateIdx * 2;
      hi32 = _kStaticHiLo32[pairIdx];
      lo32 = _kStaticHiLo32[pairIdx + 1];
      value = _float64FromWords(wordScratch, hi32, lo32);
    } else if (stateIdx < staticCount + serialCount) {
      hi32 = 0x00100000;
      lo32 = stateIdx - staticCount;
      value = _float64FromWords(wordScratch, hi32, lo32);
    } else {
      do {
        if (blockOffset >= 32) {
          block = Uint8List.fromList(sha256.convert(block).bytes);
          blockView = ByteData.sublistView(block);
          blockOffset = 0;
        }
        lo32 = blockView.getUint32(blockOffset, Endian.little);
        hi32 = blockView.getUint32(blockOffset + 4, Endian.little);
        value = blockView.getFloat64(blockOffset, Endian.little);
        blockOffset += 8;
      } while (value == 0.0 || !value.isFinite);
    }
    stateIdx++;

    final formatted = formatEs6Number(value)!;
    if (chunkLen + _kHexChars + formatted.length + 2 > chunkBuf.length) {
      flushChunk();
    }

    chunkLen = _appendHexU64(chunkBuf, chunkLen, hi32, lo32);
    chunkBuf[chunkLen++] = 0x2C; // ','
    for (var c = 0; c < formatted.length; c++) {
      chunkBuf[chunkLen++] = formatted.codeUnitAt(c);
    }
    chunkBuf[chunkLen++] = 0x0A; // '\n'

    if (activeSinkStart < checkpoints.length &&
        line == checkpoints[activeSinkStart]) {
      flushChunk();
      sinks[activeSinkStart].close();
      results[line] = collectors[activeSinkStart].digest.toString();
      activeSinkStart++;
    }
  }

  return results;
}

void main() {
  group('RFC 8785 Appendix B Table 1 IEEE-754 vectors', () {
    final scratch = ByteData(8);

    const validVectors = <(int, int, String)>[
      (0x00000000, 0x00000000, '0'),
      (0x80000000, 0x00000000, '0'),
      (0x00000000, 0x00000001, '5e-324'),
      (0x80000000, 0x00000001, '-5e-324'),
      (0x7fefffff, 0xffffffff, '1.7976931348623157e+308'),
      (0xffefffff, 0xffffffff, '-1.7976931348623157e+308'),
      (0x43400000, 0x00000000, '9007199254740992'),
      (0xc3400000, 0x00000000, '-9007199254740992'),
      (0x44300000, 0x00000000, '295147905179352830000'),
      (0x44b52d02, 0xc7e14af5, '9.999999999999997e+22'),
      (0x44b52d02, 0xc7e14af6, '1e+23'),
      (0x44b52d02, 0xc7e14af7, '1.0000000000000001e+23'),
      (0x444b1ae4, 0xd6e2ef4e, '999999999999999700000'),
      (0x444b1ae4, 0xd6e2ef4f, '999999999999999900000'),
      (0x444b1ae4, 0xd6e2ef50, '1e+21'),
      (0x3eb0c6f7, 0xa0b5ed8c, '9.999999999999997e-7'),
      (0x3eb0c6f7, 0xa0b5ed8d, '0.000001'),
      (0x41b3de43, 0x55555553, '333333333.3333332'),
      (0x41b3de43, 0x55555554, '333333333.33333325'),
      (0x41b3de43, 0x55555555, '333333333.3333333'),
      (0x41b3de43, 0x55555556, '333333333.3333334'),
      (0x41b3de43, 0x55555557, '333333333.33333343'),
      (0xbecbf647, 0x612f3696, '-0.0000033333333333333333'),
      (0x43143ff3, 0xc1cb0959, '1424953923781206.2'),
    ];

    test('formats all 24 finite Appendix B Table 1 samples', () {
      expect(_kStaticHiLo32.length, equals(336));
      for (final (hi, lo, expected) in validVectors) {
        final v = _float64FromWords(scratch, hi, lo);
        expect(
          formatEs6Number(v),
          equals(expected),
          reason:
              '0x${hi.toRadixString(16).padLeft(8, '0')}'
              '${lo.toRadixString(16).padLeft(8, '0')}',
        );
      }
    });

    test('rejects NaN, +Infinity, and -Infinity by returning null', () {
      const nonFiniteWords = <(int, int)>[
        (0x7fffffff, 0xffffffff), // NaN (Table 1)
        (0x7ff00000, 0x00000000), // +Infinity (Table 1)
        (0xfff00000, 0x00000000), // -Infinity
      ];
      for (final (hi, lo) in nonFiniteWords) {
        final v = _float64FromWords(scratch, hi, lo);
        expect(formatEs6Number(v), isNull);
      }
    });
  });

  group('Deterministic SHA-256 ES6 number oracle', () {
    test(
      'matches progressive 1,000, 10,000, and 100,000-line SHA-256 digests',
      () {
        final digests = _runEs6OracleCheckpoints(const [1000, 10000, 100000]);
        expect(
          digests[1000],
          equals(
            'be18b62b6f69cdab33a7e0dae0d9cfa869fda80ddc712221570f9f40a5878687',
          ),
          reason: 'Mismatch within lines 1..1,000',
        );
        expect(
          digests[10000],
          equals(
            'b9f7a8e75ef22a835685a52ccba7f7d6bdc99e34b010992cbc5864cd12be6892',
          ),
          reason: 'Mismatch within lines 1,001..10,000',
        );
        expect(
          digests[100000],
          equals(
            '22776e6d4b49fa294a0d0f349268e5c28808fe7e0cb2bcbe28f63894e494d4c7',
          ),
          reason: 'Mismatch within lines 10,001..100,000',
        );
      },
    );

    test('matches 1,000,000-line SHA-256 digest', () {
      final digests = _runEs6OracleCheckpoints(const [1000000]);
      expect(
        digests[1000000],
        equals(
          '49415fee2c56c77864931bd3624faad425c3c577d6d74e89a83bc725506dad16',
        ),
      );
    }, tags: const ['stress']);
  });

  group('RFC 8259 Section 6 number scanner and binary64 reader', () {
    test(
      'formats valid edge cases, fractional zeros, and long sticky tokens',
      () {
        const cases = <(String, String)>[
          ('0', '0'),
          ('-0', '0'),
          ('-0.0', '0'),
          ('0e999999999999999999999999', '0'),
          ('-0.000e+999999999999999999', '0'),
          ('-1e-999999', '0'),
          ('0.5', '0.5'),
          ('0.0001', '0.0001'),
          ('0.000001', '0.000001'),
          ('1e-6', '0.000001'),
          ('1e-7', '1e-7'),
          ('4.50', '4.5'),
          ('1e20', '100000000000000000000'),
          ('1e21', '1e+21'),
          ('1.23456789012345e-10', '1.23456789012345e-10'),
        ];
        for (final (raw, expected) in cases) {
          final res = scanAndFormatJsonNumber(raw, 0, raw.length);
          expect(res.failure, isNull, reason: raw);
          expect(res.canonical, equals(expected), reason: raw);
          expect(res.tokenEnd, equals(raw.length), reason: raw);
        }

        // > 1,000-digit mantissa canceled by negative exponent (`== 1.0`).
        final longExactOne = '1${'0' * 2500}e-2500';
        final longRes = scanAndFormatJsonNumber(
          longExactOne,
          0,
          longExactOne.length,
        );
        expect(longRes.failure, isNull);
        expect(longRes.canonical, equals('1'));

        // > 1,000-digit midpoint (`0.5 + 10^-1200` > 0.5, sticky '1' rounds correctly).
        final longSticky = '1.${'0' * 1200}1';
        final stickyRes = scanAndFormatJsonNumber(
          longSticky,
          0,
          longSticky.length,
        );
        expect(stickyRes.failure, isNull);
        expect(stickyRes.canonical, equals('1'));
      },
    );

    test('rejects invalid RFC 8259 syntax and binary64 overflow with exact offsets', () {
      const syntaxFailures = <(String, int)>[
        ('', 0),
        ('-', 1),
        ('+1', 0),
        ('.5', 0),
        ('01', 1),
        ('-00', 2),
        ('1.', 2),
        ('1.e2', 2),
        ('1e', 2),
        ('1e+', 3),
        ('1ea', 2),
        ('12a', 2),
      ];
      for (final (raw, expectedOffset) in syntaxFailures) {
        final res = scanAndFormatJsonNumber(raw, 0, raw.length);
        expect(res.failure, isNotNull, reason: raw);
        expect(
          res.failure!.reason,
          equals(JcsErrorReason.syntaxError),
          reason: raw,
        );
        expect(res.failure!.offset, equals(expectedOffset), reason: raw);
      }

      const overflowTokens = <String>[
        '1e309',
        '-1e400',
        '1.7976931348623159e+308',
      ];
      for (final raw in overflowTokens) {
        final padded = '  $raw ';
        final res = scanAndFormatJsonNumber(padded, 2, padded.length);
        expect(res.failure, isNotNull, reason: raw);
        expect(res.failure!.reason, equals(JcsErrorReason.nonFiniteNumber));
        expect(res.failure!.offset, equals(2));
      }
    });
  });

  group('sortPropertiesByUtf16 and JcsException diagnostics', () {
    test('sorts UTF-16 keys stably in place across odd and even pass counts', () {
      for (final count in const [0, 1, 2, 5, 8, 9, 1024]) {
        final items = <(String, int)>[
          for (var i = 0; i < count; i++) ('k${(count - i) % 17}', i),
        ];
        sortPropertiesByUtf16<(String, int)>(items, (e) => e.$1);
        for (var i = 1; i < items.length; i++) {
          final cmp = items[i - 1].$1.compareTo(items[i].$1);
          expect(cmp, lessThanOrEqualTo(0), reason: 'count=$count at $i');
          if (cmp == 0) {
            expect(
              items[i - 1].$2,
              lessThan(items[i].$2),
              reason: 'stability count=$count at $i',
            );
          }
        }
      }

      // Supplementary U+1F602 (0xD83D 0xDE02) sorts before BMP U+FB33 (0xFB33).
      final pair = <String>['\uFB33', '\u{1F602}'];
      sortPropertiesByUtf16<String>(pair, (s) => s);
      expect(pair, equals(<String>['\u{1F602}', '\uFB33']));
    });

    test('formats JcsException location once and redacts source', () {
      final rawEx = const JcsFailure.raw(
        JcsErrorReason.duplicateObjectKey,
        14,
      ).toException(overrideOffset: 18, isByteOffset: true);
      expect(rawEx.source, isNull);
      expect(rawEx.offset, equals(18));
      expect(rawEx.message, contains('UTF-8 byte offset'));
      expect(rawEx.message, isNot(contains('18')));
      expect(
        rawEx.toString(),
        equals(
          'JcsException(duplicateObjectKey, offset: 18): ${rawEx.message}',
        ),
      );

      final valEx = JcsFailure.value(
        JcsErrorReason.unsupportedObjectType,
        depth: 2,
        listIndex: 3,
        rejectedType: BigInt,
        unsupportedKind: UnsupportedObjectKind.bigInt,
      ).toException();
      expect(valEx.source, isNull);
      expect(valEx.offset, isNull);
      expect(valEx.message, contains('at depth 2, list index 3'));
      expect(valEx.message, contains('RFC 8785 Appendix D'));
      expect(
        valEx.toString(),
        equals('JcsException(unsupportedObjectType): ${valEx.message}'),
      );
    });
  });
}
