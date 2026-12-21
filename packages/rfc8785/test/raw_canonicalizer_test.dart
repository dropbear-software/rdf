import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rfc8785/rfc8785.dart';
import 'package:test/test.dart';

/// Custom `List<int>` that mutates returned values after the first full pass
/// to verify one-pass private `Uint8List` snapshotting.
final class _MutatingByteList extends ListBase<int> {
  final List<int> _firstPass;
  final List<int> _secondPass;
  int _reads = 0;

  _MutatingByteList(this._firstPass, this._secondPass);

  @override
  int get length => _firstPass.length;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  int operator [](int index) {
    final list = _reads < _firstPass.length ? _firstPass : _secondPass;
    _reads++;
    return list[index];
  }

  @override
  void operator []=(int index, int value) => throw UnsupportedError('readonly');
}

List<int> _all66Noncharacters() => <int>[
  for (var cp = 0xFDD0; cp <= 0xFDEF; cp++) cp,
  for (var plane = 0; plane <= 16; plane++) ...<int>[
    (plane * 0x10000) + 0xFFFE,
    (plane * 0x10000) + 0xFFFF,
  ],
];

void _expectValidRaw(
  String rawJson,
  String expected, {
  JcsCanonicalizer instance = jcs,
}) {
  final expectedBytes = utf8.encode(expected);
  final rawBytes = utf8.encode(rawJson);
  final rawIntList = List<int>.of(rawBytes);

  expect(instance.canonicalize(rawJson), equals(expected));
  expect(instance.canonicalizeUtf8(rawJson), equals(expectedBytes));
  expect(instance.tryCanonicalize(rawJson), equals(expected));
  expect(instance.tryCanonicalizeUtf8(rawJson), equals(expectedBytes));

  expect(instance.canonicalizeBytes(rawBytes), equals(expected));
  expect(instance.canonicalizeBytesUtf8(rawBytes), equals(expectedBytes));
  expect(instance.tryCanonicalizeBytes(rawBytes), equals(expected));
  expect(instance.tryCanonicalizeBytesUtf8(rawBytes), equals(expectedBytes));

  expect(instance.canonicalizeBytes(rawIntList), equals(expected));
  expect(instance.tryCanonicalizeBytes(rawIntList), equals(expected));
}

JcsException _expectInvalidString(
  String rawJson,
  JcsErrorReason expectedReason,
  int expectedOffset, {
  int start = 0,
  int? end,
  JcsCanonicalizer instance = jcs,
}) {
  expect(instance.tryCanonicalize(rawJson, start, end), isNull);
  expect(instance.tryCanonicalizeUtf8(rawJson, start, end), isNull);

  late JcsException caught;
  expect(
    () => instance.canonicalize(rawJson, start, end),
    throwsA(
      isA<JcsException>().having(
        (e) {
          caught = e;
          return e.reason;
        },
        'reason',
        expectedReason,
      ),
    ),
  );
  expect(
    () => instance.canonicalizeUtf8(rawJson, start, end),
    throwsA(isA<JcsException>()),
  );
  expect(caught.offset, equals(expectedOffset));
  expect(caught.source, isNull);
  expect(caught.message, contains('UTF-16 code-unit offset'));
  return caught;
}

JcsException _expectInvalidBytes(
  List<int> utf8Json,
  JcsErrorReason expectedReason,
  int expectedByteOffset, {
  int start = 0,
  int? end,
  JcsCanonicalizer instance = jcs,
}) {
  expect(instance.tryCanonicalizeBytes(utf8Json, start, end), isNull);
  expect(instance.tryCanonicalizeBytesUtf8(utf8Json, start, end), isNull);

  late JcsException caught;
  expect(
    () => instance.canonicalizeBytes(utf8Json, start, end),
    throwsA(
      isA<JcsException>().having(
        (e) {
          caught = e;
          return e.reason;
        },
        'reason',
        expectedReason,
      ),
    ),
  );
  expect(
    () => instance.canonicalizeBytesUtf8(utf8Json, start, end),
    throwsA(isA<JcsException>()),
  );
  expect(caught.offset, equals(expectedByteOffset));
  expect(caught.source, isNull);
  expect(caught.message, contains('UTF-8 byte offset'));
  return caught;
}

void main() {
  group('JcsCanonicalizer raw String and UTF-8 slicing and offsets', () {
    test('canonicalizes root primitives, nested containers, and zero-copy [start, end) slices', () {
      _expectValidRaw(' null ', 'null');
      _expectValidRaw('\t\r\ntrue\n', 'true');
      _expectValidRaw('false', 'false');
      _expectValidRaw('-0.0e+0', '0');
      _expectValidRaw(r'"\/"', '"/"');
      _expectValidRaw('{"b":1,"a":2}', '{"a":2,"b":1}');
      _expectValidRaw('[ 1 , 2 , [ ] , { } ]', '[1,2,[],{}]');

      // Zero-copy slice ignores surrounding BOM, lone surrogates, and invalid tokens.
      final framed =
          '\uFEFF${String.fromCharCode(0xD800)}{ "z" : 1 , "a" : -0 }TRAILING';
      const sliceStart = 2;
      final sliceEnd = framed.length - 'TRAILING'.length;
      expect(
        jcs.canonicalize(framed, sliceStart, sliceEnd),
        equals('{"a":0,"z":1}'),
      );
      expect(
        jcs.tryCanonicalize(framed, sliceStart, sliceEnd),
        equals('{"a":0,"z":1}'),
      );

      final bytePrefix = <int>[0xFF, 0xEF, 0xBB, 0xBF];
      final payloadBytes = utf8.encode('{ "b" : "€" , "a" : "😀" }');
      final byteSuffix = <int>[0xC0, 0xAF];
      final framedBytes = Uint8List.fromList(<int>[
        ...bytePrefix,
        ...payloadBytes,
        ...byteSuffix,
      ]);
      expect(
        jcs.canonicalizeBytes(
          framedBytes,
          bytePrefix.length,
          bytePrefix.length + payloadBytes.length,
        ),
        equals('{"a":"😀","b":"€"}'),
      );
    });

    test('enforces slice boundary isolation and maps multi-byte UTF-16 offsets back to exact UTF-8 byte offsets', () {
      // Empty slice `start == end` reports `syntaxError` at `end` even when `buffer[end]` is U+FEFF.
      _expectInvalidString(
        '\uFEFF0',
        JcsErrorReason.syntaxError,
        0,
        start: 0,
        end: 0,
      );
      _expectInvalidBytes(
        Uint8List.fromList(const <int>[0xEF, 0xBB, 0xBF, 0x30]),
        JcsErrorReason.syntaxError,
        1,
        start: 1,
        end: 1,
      );

      // High surrogate at `actualEnd - 1` fails even when `buffer[actualEnd]` is a valid low surrogate.
      // `'"😀"'` has code units: `[0x22, 0xD83D, 0xDE00, 0x22]`.
      const emojiQuoted = '"😀"';
      _expectInvalidString(
        emojiQuoted,
        JcsErrorReason.loneSurrogate,
        1,
        start: 0,
        end: 2,
      );

      // Unexpected EOF reports `actualEnd` across String and UTF-8 slices.
      _expectInvalidString('   ', JcsErrorReason.syntaxError, 3);
      _expectInvalidString('{"a":1', JcsErrorReason.syntaxError, 6);
      _expectInvalidString('[1,2', JcsErrorReason.syntaxError, 4);
      _expectInvalidString('"abc', JcsErrorReason.syntaxError, 4);
      _expectInvalidString('tru', JcsErrorReason.syntaxError, 3);
      _expectInvalidString('1.', JcsErrorReason.syntaxError, 2);
      _expectInvalidString('1e+', JcsErrorReason.syntaxError, 3);

      // Multi-byte UTF-8 byte-offset translation:
      // Prefix `[0xFF, 0xFF]` (2 bytes, start = 2), followed by `{"😀":"€","a":1e400}`:
      // `{` (1) + `"😀"` (6: `"` + 4 + `"`) + `:` (1) + `"€"` (5: `"` + 3 + `"`) + `,` (1) + `"a"` (3) + `:` (1) = 18 bytes -> `1e400` starts at byte 2 + 18 = 20!
      // In UTF-16: `{` (1) + `"😀"` (4) + `:` (1) + `"€"` (3) + `,` (1) + `"a"` (3) + `:` (1) = 14 code units.
      const multiJson = '{"😀":"€","a":1e400}';
      _expectInvalidString(multiJson, JcsErrorReason.nonFiniteNumber, 14);
      final paddedMultiBytes = Uint8List.fromList(<int>[
        0xFF,
        0xFF,
        ...utf8.encode(multiJson),
      ]);
      _expectInvalidBytes(
        paddedMultiBytes,
        JcsErrorReason.nonFiniteNumber,
        20,
        start: 2,
      );

      // Raw 4-byte supplementary noncharacter U+1FFFE (`0xF0 0x9F 0xBF 0xBE`)
      // after `"x` (2 bytes) at start=3 -> lead byte offset is 3 + 2 = 5!
      final suppNoncharStr = '"x${String.fromCharCode(0x1FFFE)}y"';
      _expectInvalidString(
        suppNoncharStr,
        JcsErrorReason.disallowedNoncharacter,
        2,
        instance: jcsIJson,
      );
      final suppNoncharBytes = Uint8List.fromList(<int>[
        0xAA,
        0xBB,
        0xCC,
        ...utf8.encode(suppNoncharStr),
      ]);
      _expectInvalidBytes(
        suppNoncharBytes,
        JcsErrorReason.disallowedNoncharacter,
        5,
        start: 3,
        instance: jcsIJson,
      );
    });
  });

  group(
    'UTF-8, BOM, custom List<int> isolation, and RFC 8259 grammar rejections',
    () {
      test('rejects leading BOMs while permitting quoted U+FEFF', () {
        _expectInvalidString('\uFEFF{}', JcsErrorReason.leadingBom, 0);
        _expectInvalidString(
          'xx\uFEFF{}',
          JcsErrorReason.leadingBom,
          2,
          start: 2,
        );
        _expectInvalidBytes(
          Uint8List.fromList(const <int>[0xEF, 0xBB, 0xBF, 0x7B, 0x7D]),
          JcsErrorReason.leadingBom,
          0,
        );
        _expectInvalidBytes(
          Uint8List.fromList(const <int>[0x00, 0xEF, 0xBB, 0xBF, 0x30]),
          JcsErrorReason.leadingBom,
          1,
          start: 1,
        );

        // Mid-stream unquoted U+FEFF is a syntaxError, not leadingBom.
        _expectInvalidString(' \uFEFF0', JcsErrorReason.syntaxError, 1);

        // Quoted U+FEFF is valid in both jcs and jcsIJson.
        _expectValidRaw('"\uFEFF"', '"\uFEFF"', instance: jcs);
        _expectValidRaw('"\uFEFF"', '"\uFEFF"', instance: jcsIJson);
      });

      test('rejects ill-formed UTF-8 sequences and out-of-range List<int> elements with exact byte offsets', () {
        final badUtf8Cases = <(List<int>, int)>[
          (<int>[0x22, 0xC0, 0xAF, 0x22], 1), // Overlong 2-byte
          (<int>[0x22, 0xE0, 0x80, 0xAF, 0x22], 1), // Overlong 3-byte
          (<int>[0x22, 0xF0, 0x80, 0x80, 0xAF, 0x22], 1), // Overlong 4-byte
          (<int>[0x22, 0xED, 0xA0, 0x80, 0x22], 1), // UTF-8 surrogate U+D800
          (<int>[0x22, 0xED, 0xBF, 0xBF, 0x22], 1), // UTF-8 surrogate U+DFFF
          (<int>[0x22, 0xF4, 0x90, 0x80, 0x80, 0x22], 1), // > U+10FFFF
          (<int>[0x22, 0xF5, 0x80, 0x80, 0x80, 0x22], 1), // Invalid 0xF5 lead
          (<int>[0x22, 0x61, 0x80, 0x22], 2), // Lone continuation byte
          (<int>[0x22, 0xC2], 1), // Truncated 2-byte at EOF
          (<int>[0x22, 0xE2, 0x82], 1), // Truncated 3-byte at EOF
          (<int>[0x22, 0xF0, 0x9F, 0x98], 1), // Truncated 4-byte at EOF
        ];

        for (final (seq, expectedOffset) in badUtf8Cases) {
          _expectInvalidBytes(
            Uint8List.fromList(seq),
            JcsErrorReason.invalidUtf8,
            expectedOffset,
          );
          _expectInvalidBytes(seq, JcsErrorReason.invalidUtf8, expectedOffset);
        }

        // Out-of-range non-Uint8List integers (`-1`, `256`, and `0x100000022` which aliases `0x22` under 32-bit `& 0xFF` on dart2js).
        var highWord = 0x10000;
        if (highWord < 0) {
          highWord = 0;
        }
        final aliasedQuote = (highWord * 0x10000) + 0x22; // 0x100000022
        _expectInvalidBytes(
          <int>[0x22, -1, 0x22],
          JcsErrorReason.invalidUtf8,
          1,
        );
        _expectInvalidBytes(
          <int>[0x22, 256, 0x22],
          JcsErrorReason.invalidUtf8,
          1,
        );
        _expectInvalidBytes(
          <int>[aliasedQuote, 0x61, 0x22],
          JcsErrorReason.invalidUtf8,
          0,
        );
      });

      test('isolates stateful custom ListBase<int> without leaking FormatException.source', () {
        // First pass returns `"ok"`, second pass returns invalid UTF-8 `[0xFF, ...]`.
        // Because non-Uint8List inputs are snapshotted once, `"ok"` succeeds deterministically!
        final mutating = _MutatingByteList(utf8.encode('"ok"'), const <int>[
          0xFF,
          0xFF,
          0xFF,
          0xFF,
        ]);
        expect(jcs.canonicalizeBytes(mutating), equals('"ok"'));

        // First pass returns invalid UTF-8 `[0x22, 0xFF, 0x22]`, second pass returns
        // valid ASCII `"a"`—one-pass snapshot still reports `invalidUtf8` at byte 1
        // with `source == null` and `tryCanonicalizeBytes` returns `null`.
        final mutatingBadTry = _MutatingByteList(const <int>[
          0x22,
          0xFF,
          0x22,
        ], utf8.encode('"a"'));
        expect(jcs.tryCanonicalizeBytes(mutatingBadTry), isNull);

        final mutatingBadThrow = _MutatingByteList(const <int>[
          0x22,
          0xFF,
          0x22,
        ], utf8.encode('"a"'));
        expect(
          () => jcs.canonicalizeBytes(mutatingBadThrow),
          throwsA(
            isA<JcsException>()
                .having((e) => e.reason, 'reason', JcsErrorReason.invalidUtf8)
                .having((e) => e.offset, 'offset', 1)
                .having((e) => e.source, 'source', isNull),
          ),
        );
      });

      test('rejects invalid RFC 8259 grammar, trailing tokens, and malformed literals', () {
        _expectInvalidString('true false', JcsErrorReason.syntaxError, 5);
        _expectInvalidString('[1,]', JcsErrorReason.syntaxError, 3);
        _expectInvalidString('{"a":1,}', JcsErrorReason.syntaxError, 7);
        _expectInvalidString('{1:2}', JcsErrorReason.syntaxError, 1);
        _expectInvalidString('{"a" 1}', JcsErrorReason.syntaxError, 5);
        _expectInvalidString('truX', JcsErrorReason.syntaxError, 3);
        _expectInvalidString('falsX', JcsErrorReason.syntaxError, 4);
        _expectInvalidString('nulX', JcsErrorReason.syntaxError, 3);
        _expectInvalidString('+1', JcsErrorReason.syntaxError, 0);
        _expectInvalidString('01', JcsErrorReason.syntaxError, 1);
        _expectInvalidString('-00', JcsErrorReason.syntaxError, 2);
        _expectInvalidString('"\n"', JcsErrorReason.syntaxError, 1);
      });
    },
  );

  group('Duplicate keys, intra-string escape offsets, surrogates, noncharacters, and quotas', () {
    test('detects duplicate decoded keys and reports the earliest duplicate key offset in document order', () {
      _expectInvalidString(
        r'{"\u20ac":1,"€":2}',
        JcsErrorReason.duplicateObjectKey,
        12,
      );
      _expectInvalidString(
        r'{"\uD83D\uDE00":1,"😀":2}',
        JcsErrorReason.duplicateObjectKey,
        18,
      );
      // Both "z" and "a" are duplicated; second "z" at index 7 precedes second "a" at index 21.
      _expectInvalidString(
        '{"z":1,"z":2,"a":3,"a":4}',
        JcsErrorReason.duplicateObjectKey,
        7,
      );
    });

    test('reports exact leading-backslash offsets on invalid escapes, surrogates, and all 66 noncharacters', () {
      _expectInvalidString(r'"\x"', JcsErrorReason.syntaxError, 1);
      _expectInvalidString(r'"\u12"', JcsErrorReason.syntaxError, 1);
      _expectInvalidString(r'"abc\', JcsErrorReason.syntaxError, 4);
      _expectInvalidString(r'"abc\"', JcsErrorReason.syntaxError, 6);
      // Escaped high surrogate followed by malformed `\uZZZZ` or `\x` reports the SECOND `\`:
      _expectInvalidString(r'"\uD800\uZZZZ"', JcsErrorReason.syntaxError, 7);
      _expectInvalidString(r'"\uD800\x"', JcsErrorReason.syntaxError, 7);
      // Escaped high surrogate followed by valid `\n` or non-surrogate `\u0041` reports `loneSurrogate` at FIRST `\`:
      _expectInvalidString(r'"\uD800\n"', JcsErrorReason.loneSurrogate, 1);
      _expectInvalidString(r'"\uD800\u0041"', JcsErrorReason.loneSurrogate, 1);
      _expectInvalidString(r'"\uD800"', JcsErrorReason.loneSurrogate, 1);
      _expectInvalidString(r'"\uDC00"', JcsErrorReason.loneSurrogate, 1);

      // Valid escaped surrogate pair `\uD83D\uDE00` -> `"😀"`.
      _expectValidRaw(r'"\uD83D\uDE00"', '"😀"');

      // All 66 Unicode noncharacters (raw and `\uXXXX`-escaped):
      for (final cp in _all66Noncharacters()) {
        final rawChar = String.fromCharCode(cp);
        final String escaped;
        if (cp <= 0xFFFF) {
          escaped = '\\u${cp.toRadixString(16).padLeft(4, '0')}';
        } else {
          final offset = cp - 0x10000;
          final hi = 0xD800 + (offset >> 10);
          final lo = 0xDC00 + (offset & 0x3FF);
          escaped =
              '\\u${hi.toRadixString(16).padLeft(4, '0')}'
              '\\u${lo.toRadixString(16).padLeft(4, '0')}';
        }

        _expectValidRaw('"$rawChar"', '"$rawChar"', instance: jcs);
        _expectValidRaw('"$escaped"', '"$rawChar"', instance: jcs);

        _expectInvalidString(
          '"$rawChar"',
          JcsErrorReason.disallowedNoncharacter,
          1,
          instance: jcsIJson,
        );
        _expectInvalidString(
          '"$escaped"',
          JcsErrorReason.disallowedNoncharacter,
          1,
          instance: jcsIJson,
        );
      }
    });

    test('enforces Pass-1 maxDepth and maxOutputBytes quotas and RangeError preconditions', () {
      const depth1 = JcsCanonicalizer(maxDepth: 1);
      _expectValidRaw('[1,2,3]', '[1,2,3]', instance: depth1);
      _expectInvalidString(
        '[[]]',
        JcsErrorReason.quotaExceeded,
        1,
        instance: depth1,
      );

      // Upfront `+2` container charging rejects `{}` at offset 0 under maxOutputBytes: 1.
      const out1 = JcsCanonicalizer(maxOutputBytes: 1);
      _expectValidRaw('0', '0', instance: out1);
      _expectInvalidString(
        '{}',
        JcsErrorReason.quotaExceeded,
        0,
        instance: out1,
      );

      // Numeric `5.25x` expansion: `1e20` (4 chars) -> `100000000000000000000` (21 chars).
      // `[1e20,1e20]` = 2 + 21 + 1 + 21 = 45 bytes; under maxOutputBytes: 30, second `1e20` at offset 6 trips!
      const out30 = JcsCanonicalizer(maxOutputBytes: 30);
      _expectInvalidString(
        '[1e20,1e20]',
        JcsErrorReason.quotaExceeded,
        6,
        instance: out30,
      );

      // Inline Pass-1 giant string quota abort reports the string's opening `"` offset.
      const out64 = JcsCanonicalizer(maxOutputBytes: 64);
      final giantJson = '  "${'a' * 100000}"';
      _expectInvalidString(
        giantJson,
        JcsErrorReason.quotaExceeded,
        2,
        instance: out64,
      );

      // Invalid slice bounds and invalid quotas throw RangeError on all 8 raw methods.
      final sampleBytes = Uint8List.fromList(const <int>[0x30]);
      expect(() => jcs.canonicalize('0', -1, 1), throwsRangeError);
      expect(() => jcs.canonicalizeUtf8('0', 0, 2), throwsRangeError);
      expect(() => jcs.tryCanonicalize('0', 1, 0), throwsRangeError);
      expect(() => jcs.tryCanonicalizeUtf8('0', 0, 5), throwsRangeError);
      expect(() => jcs.canonicalizeBytes(sampleBytes, -1, 1), throwsRangeError);
      expect(
        () => jcs.canonicalizeBytesUtf8(sampleBytes, 0, 2),
        throwsRangeError,
      );
      expect(
        () => jcs.tryCanonicalizeBytes(sampleBytes, 1, 0),
        throwsRangeError,
      );
      expect(
        () => jcs.tryCanonicalizeBytesUtf8(sampleBytes, 0, 5),
        throwsRangeError,
      );

      const badQuota = JcsCanonicalizer(maxOutputBytes: 0);
      expect(() => badQuota.tryCanonicalize('0'), throwsRangeError);
      expect(
        () => badQuota.tryCanonicalizeBytes(sampleBytes),
        throwsRangeError,
      );
    });
  });
}
