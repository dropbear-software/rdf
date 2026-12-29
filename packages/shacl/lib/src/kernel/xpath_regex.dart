/// Linear-time W3C XPath 3.1 regular-expression matching (`fn:matches`) and
/// string replacement (`fn:replace`) engines for SHACL patterns and SPARQL
/// string functions.
///
/// This library provides two separate execution paths over a shared XPath 3.1 /
/// XSD 1.1 regular-expression parser:
///
/// * [CompiledXPathRegex] evaluates boolean substring matching (`sh:pattern`
///   and `sparql:regex`) with a zero-capture Thompson Non-Deterministic Finite
///   Automaton (NFA) simulator.
/// * [CompiledXPathReplacer] and [evaluateXPathReplace] evaluate capturing
///   string substitution (`sparql:replace`) with a linear-time PikeVM register
///   simulator and Knuth-Morris-Pratt literal fast paths. Keeping
///   [CompiledXPathRegex] unlinked from [evaluateXPathReplace] allows
///   Core-only builds to omit the capturing replacement engine.
///
/// This module avoids delegating arbitrary patterns directly to `dart:core`
/// [RegExp] for two reasons:
///
/// 1. **Denial-of-Service safety:** Backtracking regex engines exhibit
///    exponential or polynomial worst-case runtime on nested or overlapping
///    quantifiers (`^(a+)+$`, `a+a+a+b`). [_ThompsonNfaExecutor] and
///    [_PikeVmExecutor] advance active state sets step-by-step over Unicode
///    scalar code points in linear time (`0` backtracking), bounded by
///    [ShaclQuotas.maxRegexStates] and metered against
///    [ShaclQuotas.maxEvaluationSteps].
/// 2. **W3C XPath 3.1 §5.6.1 / XSD 1.1 Appendix G dialect fidelity:**
///    Implements `q` literal mode, `x` free-spacing outside `[...]`, `#x0A`-only
///    (`\n`) `m`-mode `^`/`$` anchors, nested `[A-[B]]` character-class
///    subtraction, XML `\i`/`\c` name escapes, closed 36-code `IsCategory`
///    validation (excluding UTF-16 surrogates `0xD800..0xDFFF` from `\p{C}`),
///    strict `[a-zA-Z0-9-]+` `\p{Is...}` Unicode block intervals, and XPath 3.1
///    `case-variant` `i`-folding patches (`'ı'` <-> `'i'`/`'I'`, `'ſ'` <->
///    `'s'`/`'S'`, `U+212A` <-> `'k'`/`'K'`, `'ϑ'` `!=` `'ϴ'`, and polytonic
///    Greek `prosgegrammeni` pairs).
library;

import 'dart:typed_data';

import 'package:rdf_dart/rdf_dart.dart';

import '../exception.dart';
import '../quotas.dart';

/// Closed `36`-code W3C XSD 1.1 Part 2 §G.4.2.3 `IsCategory` catalog.
///
/// Excludes `Cs` (surrogate code points are absent from XML/XPath scalar
/// strings) and ECMA-262-only property names such as `ASCII` or `Emoji`.
const Set<String> _kXsdCategoryCodes = <String>{
  'L',
  'Lu',
  'Ll',
  'Lt',
  'Lm',
  'Lo',
  'M',
  'Mn',
  'Mc',
  'Me',
  'N',
  'Nd',
  'Nl',
  'No',
  'P',
  'Pc',
  'Pd',
  'Ps',
  'Pe',
  'Pi',
  'Pf',
  'Po',
  'Z',
  'Zs',
  'Zl',
  'Zp',
  'S',
  'Sm',
  'Sc',
  'Sk',
  'So',
  'C',
  'Cc',
  'Cf',
  'Co',
  'Cn',
};

/// Quantifier-free 1-character Unicode `General_Category` probes keyed by
/// [_kXsdCategoryCodes].
///
/// Used strictly on single non-surrogate scalar code points (`0..0xD7FF`,
/// `0xE000..0x10FFFF`) so `package:shacl` ships `0 KB` of bundled Unicode
/// `General_Category` lookup tables while avoiding regex backtracking.
final Map<String, RegExp> _kXsdCategoryRegexes = <String, RegExp>{
  for (final code in _kXsdCategoryCodes)
    code: RegExp('^\\p{$code}\$', unicode: true),
};

/// Cached `\p{Nd}` probe backing XPath `\d` / `\D`.
final RegExp _kDecimalDigitCategory = _kXsdCategoryRegexes['Nd']!;

/// Cached `\p{P}` probe backing XPath `\w` / `\W` punctuation exclusion.
final RegExp _kPunctCategory = _kXsdCategoryRegexes['P']!;

/// Cached `\p{Z}` probe backing XPath `\w` / `\W` separator exclusion.
final RegExp _kSeparatorCategory = _kXsdCategoryRegexes['Z']!;

/// Cached `\p{C}` probe backing XPath `\w` / `\W` control/other exclusion.
final RegExp _kOtherCategory = _kXsdCategoryRegexes['C']!;

/// Compiled W3C XPath 3.1 regular expression (`sh:pattern` and optional
/// `sh:flags`) backed by a linear-time Thompson NFA simulator.
final class CompiledXPathRegex {
  const CompiledXPathRegex._(
    this._executor, {
    required this.pattern,
    required this.flags,
  });

  /// Original `sh:pattern` string.
  final String pattern;

  /// Original `sh:flags` string (`''` when omitted).
  final String flags;

  /// Compiled execution backend (`q` KMP, `qi` literal probe, or Thompson NFA).
  final _RegexExecutor _executor;

  /// Approximate NFA or literal state count charged on dynamic regex cache
  /// misses.
  int get estimatedStateCount => switch (_executor) {
    _ThompsonNfaExecutor(:final _states) => _states.length,
    _LiteralExactExecutor(:final _needle) => _needle.length + 1,
    _LiteralCaseInsensitiveExecutor(:final _needleRunes) =>
      _needleRunes.length + 1,
  };

  /// Parses and compiles [pattern] with XPath 3.1 [flags] (`{s, m, i, x, q}`).
  ///
  /// Enforces [quotas] across pattern length, nesting depth, compiled NFA state
  /// count, and backreference prohibition (`limit: 0` on
  /// [ShaclQuotaKind.regexBackreference]).
  ///
  /// Throws a [ShaclIllFormedShapesGraphException] (`syntaxRuleId:
  /// 'pattern-regex'`) on unknown flags, malformed XPath 3.1 / XSD 1.1 syntax,
  /// unknown Unicode categories or blocks, inverted `{m,n}` or `[c1-c2]`
  /// ranges, or forward / unclosed capture backreferences.
  ///
  /// Throws a [ShaclQuotaException] when a compile-time regex ceiling or closed
  /// backreference is encountered.
  static CompiledXPathRegex compile(
    String pattern, {
    String flags = '',
    ShaclQuotas quotas = ShaclQuotas.defaults,
    RdfTerm? subject,
    Iri? predicate,
  }) {
    var dotAll = false;
    var multiline = false;
    var ignoreCase = false;
    var freeSpacing = false;
    var literalMode = false;

    for (var i = 0; i < flags.length; i++) {
      switch (flags.codeUnitAt(i)) {
        case 0x73: // 's'
          dotAll = true;
        case 0x6D: // 'm'
          multiline = true;
        case 0x69: // 'i'
          ignoreCase = true;
        case 0x78: // 'x'
          freeSpacing = true;
        case 0x71: // 'q'
          literalMode = true;
        default:
          throw ShaclIllFormedShapesGraphException(
            'Unsupported XPath 3.1 regex flag in "$flags".',
            syntaxRuleId: 'pattern-regex',
            subject: subject,
            predicate: predicate,
          );
      }
    }

    if (findUnpairedSurrogateOffset(pattern) >= 0) {
      throw ShaclIllFormedShapesGraphException(
        'Unpaired UTF-16 surrogate in sh:pattern.',
        syntaxRuleId: 'pattern-regex',
        subject: subject,
        predicate: predicate,
      );
    }

    final rawRunes = _toScalarRunes(pattern);
    if (rawRunes.length > quotas.maxRegexPatternLength) {
      throw ShaclQuotaException(
        'sh:pattern length (${rawRunes.length}) exceeds '
        'maxRegexPatternLength (${quotas.maxRegexPatternLength}).',
        kind: ShaclQuotaKind.maxRegexPatternLength,
        limit: quotas.maxRegexPatternLength,
        observed: rawRunes.length,
      );
    }

    if (literalMode) {
      final exec = ignoreCase
          ? _LiteralCaseInsensitiveExecutor(pattern, rawRunes)
          : _LiteralExactExecutor(rawRunes);
      return CompiledXPathRegex._(exec, pattern: pattern, flags: flags);
    }

    final effectiveRunes = freeSpacing
        ? _stripXPathFreeSpacing(rawRunes)
        : rawRunes;

    final parser = _XPathRegexParser(
      effectiveRunes,
      dotAll: dotAll,
      multiline: multiline,
      ignoreCase: ignoreCase,
      quotas: quotas,
      subject: subject,
      predicate: predicate,
    );
    final ast = parser.parseRoot();
    final nfa = _ThompsonNfaBuilder(quotas: quotas).build(ast);
    return CompiledXPathRegex._(nfa, pattern: pattern, flags: flags);
  }

  /// Evaluates whether [input] matches this compiled XPath 3.1 pattern.
  ///
  /// Enforces [ShaclQuotas.maxRegexInputLength] on [quotas] and charges
  /// per-character and per-state transitions to [chargeSteps] (or to a local
  /// [ShaclQuotas.maxEvaluationSteps] counter when [chargeSteps] is omitted).
  bool hasMatch(
    String input, {
    ShaclQuotas quotas = ShaclQuotas.defaults,
    void Function(int steps)? chargeSteps,
  }) {
    final runes = _toScalarRunes(input);
    if (runes.length > quotas.maxRegexInputLength) {
      throw ShaclQuotaException(
        'sh:pattern input length (${runes.length}) exceeds '
        'maxRegexInputLength (${quotas.maxRegexInputLength}).',
        kind: ShaclQuotaKind.maxRegexInputLength,
        limit: quotas.maxRegexInputLength,
        observed: runes.length,
      );
    }

    var localSteps = 0;
    final stepCharger =
        chargeSteps ??
        (int delta) {
          localSteps += delta;
          if (localSteps > quotas.maxEvaluationSteps) {
            throw ShaclQuotaException(
              'Regex evaluation exceeded maxEvaluationSteps '
              '(${quotas.maxEvaluationSteps}).',
              kind: ShaclQuotaKind.maxEvaluationSteps,
              limit: quotas.maxEvaluationSteps,
              observed: localSteps,
            );
          }
        };

    return _executor.matches(input, runes, stepCharger);
  }
}

/// Execution strategy behind a [CompiledXPathRegex].
sealed class _RegexExecutor {
  /// Whether [rawInput] (decoded to Unicode scalar code points [inputRunes])
  /// matches this pattern, charging work units via [chargeSteps].
  bool matches(
    String rawInput,
    Int32List inputRunes,
    void Function(int steps) chargeSteps,
  );
}

/// `q` mode (`!i`): exact `O(|input| + |pattern|)` Knuth-Morris-Pratt rune
/// substring search.
final class _LiteralExactExecutor implements _RegexExecutor {
  _LiteralExactExecutor(this._needle) : _lps = _buildKmpLps(_needle);

  /// Literal pattern decoded into Unicode scalar code points.
  final Int32List _needle;

  /// Precomputed KMP longest-proper-prefix-also-suffix failure table for
  /// [_needle].
  final Int32List _lps;

  /// Builds the `O(|needle|)` KMP failure table for [needle].
  static Int32List _buildKmpLps(Int32List needle) {
    final m = needle.length;
    final lps = Int32List(m);
    var len = 0;
    var i = 1;
    while (i < m) {
      if (needle[i] == needle[len]) {
        len++;
        lps[i] = len;
        i++;
      } else if (len != 0) {
        len = lps[len - 1];
      } else {
        lps[i] = 0;
        i++;
      }
    }
    return lps;
  }

  @override
  bool matches(
    String rawInput,
    Int32List inputRunes,
    void Function(int steps) chargeSteps,
  ) {
    final m = _needle.length;
    if (m == 0) {
      chargeSteps(1);
      return true;
    }
    final n = inputRunes.length;
    if (n < m) {
      chargeSteps(1);
      return false;
    }
    var i = 0;
    var j = 0;
    while (i < n) {
      chargeSteps(1);
      if (inputRunes[i] == _needle[j]) {
        i++;
        j++;
        if (j == m) {
          return true;
        }
      } else if (j != 0) {
        j = _lps[j - 1];
      } else {
        i++;
      }
    }
    return false;
  }
}

/// `qi` mode (`q` + `i`): instance-scoped ECMA-262 case-insensitive probe
/// patched by the XPath 3.1 `case-variant` delta rules (`'ı'` <-> `'i'`/`'I'`
/// and `'ϑ'` `!=` `'ϴ'`).
final class _LiteralCaseInsensitiveExecutor implements _RegexExecutor {
  _LiteralCaseInsensitiveExecutor(String rawPattern, this._needleRunes)
    : _hasGreekThetaVariant = _containsThetaVariant(_needleRunes),
      _probe = RegExp(
        _buildEscapedQiPattern(rawPattern, _needleRunes),
        unicode: true,
        caseSensitive: false,
      );

  /// Literal pattern decoded into Unicode scalar code points.
  final Int32List _needleRunes;

  /// Whether [_needleRunes] contains `U+03D1` (`'ϑ'`) or `U+03F4` (`'ϴ'`),
  /// requiring post-match rejection of ECMA-262's transitive Greek folding.
  final bool _hasGreekThetaVariant;

  /// Instance-scoped escaped case-insensitive probe (`0` global regex cache).
  final RegExp _probe;

  /// Whether [runes] contains either non-transitive Greek theta symbol.
  static bool _containsThetaVariant(Int32List runes) {
    for (var i = 0; i < runes.length; i++) {
      final cp = runes[i];
      if (cp == 0x03D1 || cp == 0x03F4) {
        return true;
      }
    }
    return false;
  }

  /// Escapes [rawPattern] for literal matching while expanding `'I'`, `'i'`,
  /// and `'ı'` (`U+0131`) to `[Ii\u0131]` per XPath 3.1 `fn:lower-case`
  /// `case-variant` rules (since `fn:lower-case('I') == 'i'` and
  /// `fn:upper-case('ı') == 'I'`).
  static String _buildEscapedQiPattern(String rawPattern, Int32List runes) {
    var hasDotlessI = false;
    for (var i = 0; i < runes.length; i++) {
      final cp = runes[i];
      if (cp == 0x49 || cp == 0x69 || cp == 0x0131) {
        hasDotlessI = true;
        break;
      }
    }
    if (!hasDotlessI) {
      return RegExp.escape(rawPattern);
    }
    final buf = StringBuffer();
    for (var i = 0; i < runes.length; i++) {
      final cp = runes[i];
      if (cp == 0x49 || cp == 0x69 || cp == 0x0131) {
        buf.write(r'[Ii\u0131]');
      } else {
        buf.write(RegExp.escape(String.fromCharCode(cp)));
      }
    }
    return buf.toString();
  }

  @override
  bool matches(
    String rawInput,
    Int32List inputRunes,
    void Function(int steps) chargeSteps,
  ) {
    if (_needleRunes.isEmpty) {
      chargeSteps(1);
      return true;
    }
    if (inputRunes.length < _needleRunes.length) {
      chargeSteps(1);
      return false;
    }
    chargeSteps(inputRunes.length);
    if (!_hasGreekThetaVariant) {
      return _probe.hasMatch(rawInput);
    }
    for (final m in _probe.allMatches(rawInput)) {
      final matchSlice = rawInput.substring(m.start, m.end);
      final matchRunes = _toScalarRunes(matchSlice);
      chargeSteps(matchRunes.length);
      if (matchRunes.length != _needleRunes.length) {
        continue;
      }
      var ok = true;
      for (var k = 0; k < matchRunes.length; k++) {
        final a = _needleRunes[k];
        final b = matchRunes[k];
        if ((a == 0x03D1 && b == 0x03F4) || (a == 0x03F4 && b == 0x03D1)) {
          ok = false;
          break;
        }
      }
      if (ok) {
        return true;
      }
    }
    return false;
  }
}

/// Decodes UTF-16 [input] into an exact-length [Int32List] of 21-bit Unicode
/// scalar code points in two allocation-minimal passes.
///
/// Pairing valid UTF-16 surrogate pairs upfront lets the regex parser and NFA
/// simulator index supplementary characters (`U+10000..U+10FFFF`) in `O(1)`
/// without half-surrogate transition states.
Int32List _toScalarRunes(String input) {
  final len = input.length;
  var count = 0;
  var i = 0;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len) {
      final next = input.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        count++;
        i += 2;
        continue;
      }
    }
    count++;
    i++;
  }

  final out = Int32List(count);
  var outIdx = 0;
  i = 0;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len) {
      final next = input.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        out[outIdx++] = 0x10000 + ((cu - 0xD800) << 10) + (next - 0xDC00);
        i += 2;
        continue;
      }
    }
    out[outIdx++] = cu;
    i++;
  }
  return out;
}

/// Strips `#x9`, `#xA`, `#xD`, `#x20` under XPath 3.1 `x` mode strictly outside
/// `[...]` character classes.
Int32List _stripXPathFreeSpacing(Int32List runes) {
  final out = <int>[];
  var classDepth = 0;
  var i = 0;
  while (i < runes.length) {
    final cp = runes[i];
    if (classDepth == 0) {
      if (cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0x20) {
        i++;
        continue;
      }
      if (cp == 0x5C) {
        // '\': preserve escape and next non-whitespace rune without entering
        // `[...]` on `\[`.
        out.add(cp);
        i++;
        while (i < runes.length) {
          final next = runes[i];
          if (next == 0x09 || next == 0x0A || next == 0x0D || next == 0x20) {
            i++;
            continue;
          }
          out.add(next);
          i++;
          break;
        }
        continue;
      }
      if (cp == 0x5B) {
        // '['
        classDepth = 1;
      }
      out.add(cp);
      i++;
    } else {
      // Inside `[...]`: preserve all whitespace verbatim.
      if (cp == 0x5C) {
        out.add(cp);
        i++;
        if (i < runes.length) {
          out.add(runes[i]);
          i++;
        }
        continue;
      }
      if (cp == 0x5B) {
        classDepth++;
      } else if (cp == 0x5D) {
        classDepth--;
      }
      out.add(cp);
      i++;
    }
  }
  return Int32List.fromList(out);
}

// ============================================================================
// 128-Bit Positive-Smi ASCII Bitmask (JS 32-bit bitwise safe)
// ============================================================================

/// Immutable 128-bit membership table for ASCII code points (`0x00..0x7F`),
/// packed into five 30-bit words.
///
/// JavaScript (`dart2js`) truncates bitwise shift operands to signed 32-bit
/// integers (`1 << 31 < 0` and `1 << 32 == 1`). Keeping every word to `<= 30`
/// non-negative bits (`0..29`) guarantees identical `O(1)` Smi bit-test
/// semantics across Dart VM, `dart2js`, and `dart2wasm`.
final class _AsciiBitmask {
  const _AsciiBitmask(this.w0, this.w1, this.w2, this.w3, this.w4);

  /// Bits for ASCII code points `0..29`.
  final int w0;

  /// Bits for ASCII code points `30..59`.
  final int w1;

  /// Bits for ASCII code points `60..89`.
  final int w2;

  /// Bits for ASCII code points `90..119`.
  final int w3;

  /// Bits for ASCII code points `120..127`.
  final int w4;

  /// Whether ASCII code point [cp] (`0 <= cp < 128`) is set in this bitmask.
  bool contains(int cp) {
    if (cp < 60) {
      return cp < 30 ? (w0 & (1 << cp)) != 0 : (w1 & (1 << (cp - 30))) != 0;
    }
    if (cp < 90) {
      return (w2 & (1 << (cp - 60))) != 0;
    }
    return cp < 120
        ? (w3 & (1 << (cp - 90))) != 0
        : (w4 & (1 << (cp - 120))) != 0;
  }
}

/// Mutable accumulator used at regex compile time to construct an
/// [_AsciiBitmask].
final class _AsciiBitmaskBuilder {
  /// Accumulated bits for `0..29`.
  int w0 = 0;

  /// Accumulated bits for `30..59`.
  int w1 = 0;

  /// Accumulated bits for `60..89`.
  int w2 = 0;

  /// Accumulated bits for `90..119`.
  int w3 = 0;

  /// Accumulated bits for `120..127`.
  int w4 = 0;

  /// Sets the bit for [cp] if `0 <= cp < 128`.
  void add(int cp) {
    if (cp < 0 || cp >= 128) {
      return;
    }
    if (cp < 30) {
      w0 |= 1 << cp;
    } else if (cp < 60) {
      w1 |= 1 << (cp - 30);
    } else if (cp < 90) {
      w2 |= 1 << (cp - 60);
    } else if (cp < 120) {
      w3 |= 1 << (cp - 90);
    } else {
      w4 |= 1 << (cp - 120);
    }
  }

  /// Sets [cp] together with its ASCII uppercase/lowercase counterpart when
  /// [cp] is in `'A'..'Z'` or `'a'..'z'`.
  void addCaseFoldedAscii(int cp) {
    add(cp);
    if (cp >= 0x41 && cp <= 0x5A) {
      add(cp + 0x20);
    } else if (cp >= 0x61 && cp <= 0x7A) {
      add(cp - 0x20);
    }
  }

  /// Freezes the accumulated words into an immutable [_AsciiBitmask].
  _AsciiBitmask build() => _AsciiBitmask(w0, w1, w2, w3, w4);
}

// ============================================================================
// Character Predicates (Instance-Scoped, Zero Global Pattern Cache)
// ============================================================================

/// Single-code-point matcher labeling a consuming NFA transition
/// ([_ConsumeNfaState]).
abstract interface class _CharPredicate {
  /// Whether Unicode scalar code point [cp] satisfies this predicate.
  bool matches(int cp);
}

/// XPath `.` wildcard predicate matching any scalar code point when [dotAll]
/// (`s` flag) is `true`, or any scalar code point except `\n` (`0x0A`) and `\r`
/// (`0x0D`) when [dotAll] is `false`.
final class _WildcardPredicate implements _CharPredicate {
  const _WildcardPredicate({required this.dotAll});

  /// Whether `.` also matches `\n` and `\r` (`s` flag).
  final bool dotAll;

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    if (dotAll) {
      return true;
    }
    return cp != 0x0A && cp != 0x0D;
  }
}

/// Single-character atom predicate supporting exact and XPath 3.1 `i`-mode
/// `case-variant` matching.
///
/// Under `i` mode, XPath 3.1 §5.6.1.1 defines `c2` as a `case-variant` of `c1`
/// iff `fn:lower-case(c1) == fn:lower-case(c2)` or
/// `fn:upper-case(c1) == fn:upper-case(c2)`. That relation differs from
/// ECMA-262 `CaseFolding.txt` (`C + S`) on:
/// * Cross-ASCII Kelvin/long-s/dotless-i pairs (`'K'`/`'k'` <-> `U+212A`,
///   `'S'`/`'s'` <-> `U+017F`, `'I'`/`'i'` <-> `U+0131` `'ı'`);
/// * Non-transitive Greek theta symbols (`U+03D1` `'ϑ'` and `U+03F4` `'ϴ'` both
///   fold to `'Θ'`/`'θ'`, yet neither is a direct `fn:lower-case` /
///   `fn:upper-case` variant of the other); and
/// * Polytonic Greek `prosgegrammeni` titlecase/uppercase pairs
///   ([_arePolytonicProsgegrammeniVariants]).
final class _SingleCharPredicate implements _CharPredicate {
  factory _SingleCharPredicate(int target, {required bool ignoreCase}) {
    if (!ignoreCase) {
      return _SingleCharPredicate._exact(target);
    }
    final maskBuilder = _AsciiBitmaskBuilder();
    if (target < 0x80) {
      maskBuilder.addCaseFoldedAscii(target);
    } else if (target == 0x0131) {
      maskBuilder
        ..add(0x49)
        ..add(0x69);
    } else if (target == 0x017F) {
      maskBuilder
        ..add(0x53)
        ..add(0x73);
    } else if (target == 0x212A) {
      maskBuilder
        ..add(0x4B)
        ..add(0x6B);
    }
    final nonAsciiRegex = (target >= 0x80 && target != 0x0131)
        ? RegExp(
            '^${RegExp.escape(String.fromCharCode(target))}\$',
            unicode: true,
            caseSensitive: false,
          )
        : null;
    return _SingleCharPredicate._caseInsensitive(
      target,
      maskBuilder.build(),
      nonAsciiRegex,
    );
  }

  const _SingleCharPredicate._exact(this.target)
    : ignoreCase = false,
      asciiMask = null,
      nonAsciiRegex = null;

  const _SingleCharPredicate._caseInsensitive(
    this.target,
    this.asciiMask,
    this.nonAsciiRegex,
  ) : ignoreCase = true;

  /// Literal target scalar code point from the pattern.
  final int target;

  /// Whether XPath 3.1 `i`-mode `case-variant` matching is active.
  final bool ignoreCase;

  /// Precomputed ASCII fast-path bitmask when [ignoreCase] is `true`.
  final _AsciiBitmask? asciiMask;

  /// Instance-scoped 1-character non-ASCII case-folding probe when [ignoreCase]
  /// is `true` and [target] is non-ASCII (excluding `U+0131`).
  final RegExp? nonAsciiRegex;

  @override
  bool matches(int cp) {
    if (!ignoreCase) {
      return cp == target;
    }
    if (cp < 0x80) {
      return cp >= 0 && asciiMask!.contains(cp);
    }
    if (cp == target) {
      return true;
    }
    if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    if (target < 0x80) {
      if (cp == 0x0131) {
        return target == 0x49 || target == 0x69;
      }
      if (cp == 0x017F) {
        return target == 0x53 || target == 0x73;
      }
      if (cp == 0x212A) {
        return target == 0x4B || target == 0x6B;
      }
      return false;
    }
    // Both target >= 0x80 and cp >= 0x80 (and cp != target):
    if (target == 0x0131 || cp == 0x0131) {
      return false;
    }
    // XPath 3.1 non-transitive Greek symbol patch: U+03D1 ('ϑ') != U+03F4 ('ϴ').
    if ((target == 0x03D1 && cp == 0x03F4) ||
        (target == 0x03F4 && cp == 0x03D1)) {
      return false;
    }
    // Explicit polytonic Greek prosgegrammeni fast check + ECMA-262 fallback.
    if (_arePolytonicProsgegrammeniVariants(target, cp)) {
      return true;
    }
    return nonAsciiRegex!.hasMatch(String.fromCharCode(cp));
  }
}

/// Inclusive character-range predicate (`[c1-c2]`) with precomputed ASCII
/// bitmask and XPath 3.1 `case-variant` delta patches when [ignoreCase] is
/// `true`.
final class _RangeCharPredicate implements _CharPredicate {
  factory _RangeCharPredicate(int start, int end, {required bool ignoreCase}) {
    if (!ignoreCase) {
      return _RangeCharPredicate._exact(start, end);
    }
    final maskBuilder = _AsciiBitmaskBuilder();
    final asciiEnd = end < 0x7F ? end : 0x7F;
    for (var c = start < 0 ? 0 : start; c <= asciiEnd; c++) {
      maskBuilder.addCaseFoldedAscii(c);
    }
    if (start <= 0x0131 && 0x0131 <= end) {
      maskBuilder
        ..add(0x49)
        ..add(0x69);
    }
    if (start <= 0x017F && 0x017F <= end) {
      maskBuilder
        ..add(0x53)
        ..add(0x73);
    }
    if (start <= 0x212A && 0x212A <= end) {
      maskBuilder
        ..add(0x4B)
        ..add(0x6B);
    }

    RegExp? nonAsciiRegex;
    if (end >= 0x80) {
      final effStart = start < 0x80 ? 0x80 : start;
      final patternSrc = _buildSafeNonAsciiRangePattern(effStart, end);
      if (patternSrc != null) {
        nonAsciiRegex = RegExp(patternSrc, unicode: true, caseSensitive: false);
      }
    }
    return _RangeCharPredicate._caseInsensitive(
      start,
      end,
      maskBuilder.build(),
      nonAsciiRegex,
    );
  }

  const _RangeCharPredicate._exact(this.start, this.end)
    : ignoreCase = false,
      asciiMask = null,
      nonAsciiRegex = null;

  const _RangeCharPredicate._caseInsensitive(
    this.start,
    this.end,
    this.asciiMask,
    this.nonAsciiRegex,
  ) : ignoreCase = true;

  /// Inclusive lower scalar code-point bound.
  final int start;

  /// Inclusive upper scalar code-point bound (`start <= end`).
  final int end;

  /// Whether XPath 3.1 `i`-mode `case-variant` matching is active.
  final bool ignoreCase;

  /// Precomputed ASCII bitmask (including ASCII variants of `U+0131`, `U+017F`,
  /// and `U+212A` when inside `start..end`).
  final _AsciiBitmask? asciiMask;

  /// Instance-scoped non-ASCII character-range probe split across `0xD800..0xDFFF`
  /// so surrogate gaps never reject valid BMP-to-astral ranges.
  final RegExp? nonAsciiRegex;

  /// Builds an anchored Unicode character-class regex for `[s..e]` (`s >= 0x80`)
  /// while splitting around the UTF-16 surrogate block `0xD800..0xDFFF`.
  static String? _buildSafeNonAsciiRangePattern(int s, int e) {
    final spans = <(int, int)>[];
    if (s <= 0xD7FF) {
      spans.add((s, e < 0xD7FF ? e : 0xD7FF));
    }
    if (e >= 0xE000) {
      spans.add((s > 0xE000 ? s : 0xE000, e));
    }
    if (spans.isEmpty) {
      return null;
    }
    final buf = StringBuffer('^[');
    for (final (a, b) in spans) {
      buf
        ..write(_escapeCharClassCodePoint(a))
        ..write('-')
        ..write(_escapeCharClassCodePoint(b));
    }
    buf.write(r']$');
    return buf.toString();
  }

  static String _escapeCharClassCodePoint(int cp) =>
      '\\u{${cp.toRadixString(16)}}';

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    if (!ignoreCase) {
      return cp >= start && cp <= end;
    }
    if (cp < 0x80) {
      return asciiMask!.contains(cp);
    }
    if (cp >= start && cp <= end) {
      return true;
    }
    if (cp == 0x0131) {
      return asciiMask!.contains(0x69);
    }
    if (cp == 0x017F) {
      return asciiMask!.contains(0x73);
    }
    if (cp == 0x212A) {
      return asciiMask!.contains(0x6B);
    }
    if (end < 0x80 || nonAsciiRegex == null) {
      return false;
    }
    // Patch non-transitive Greek U+03D1 ('ϑ') and U+03F4 ('ϴ').
    if (cp == 0x03F4) {
      return (start <= 0x0398 && 0x0398 <= end) ||
          (start <= 0x03B8 && 0x03B8 <= end) ||
          (start <= 0x03F4 && 0x03F4 <= end);
    }
    if (cp == 0x03D1) {
      return (start <= 0x0398 && 0x0398 <= end) ||
          (start <= 0x03B8 && 0x03B8 <= end) ||
          (start <= 0x03D1 && 0x03D1 <= end);
    }
    return nonAsciiRegex!.hasMatch(String.fromCharCode(cp));
  }
}

/// Whether [a] and [b] form a polytonic Greek `ypogegrammeni` /
/// `prosgegrammeni` lowercase-titlecase pair (`fn:lower-case(hi) == lo`) that
/// ECMA-262 simple case folding misses because `fn:upper-case` expands to two
/// code points (`... + Ι`).
///
/// In the `Greek Extended` block, `0x1F80..0x1F87`, `0x1F90..0x1F97`, and
/// `0x1FA0..0x1FA7` (bit `0x08` clear) pair 1:1 with titlecase `lo + 8`, plus
/// the three standalone pairs `(0x1FB3, 0x1FBC)`, `(0x1FC3, 0x1FCC)`, and
/// `(0x1FF3, 0x1FFC)`.
bool _arePolytonicProsgegrammeniVariants(int a, int b) {
  final lo = a < b ? a : b;
  final hi = a < b ? b : a;
  if (lo >= 0x1F80 && lo <= 0x1FA7 && (lo & 0x08) == 0) {
    return hi == lo + 8;
  }
  return (lo == 0x1FB3 && hi == 0x1FBC) ||
      (lo == 0x1FC3 && hi == 0x1FCC) ||
      (lo == 0x1FF3 && hi == 0x1FFC);
}

/// Unicode `General_Category` predicate (`\p{L}`, `\p{Lu}`, ...) backed by
/// [_kXsdCategoryRegexes] with explicit surrogate exclusion.
final class _CategoryPredicate implements _CharPredicate {
  _CategoryPredicate(String code) : _regex = _kXsdCategoryRegexes[code]!;
  final RegExp _regex;

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    return _regex.hasMatch(String.fromCharCode(cp));
  }
}

/// Unicode block-escape predicate (`\p{IsBasicLatin}`, `\p{IsPrivateUse}`, ...)
/// backed by flat `[start0, end0, start1, end1, ...]` intervals from
/// [_kXsdUnicodeBlocks].
final class _BlockPredicate implements _CharPredicate {
  const _BlockPredicate(this._intervals);
  final List<int> _intervals;

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    for (var i = 0; i < _intervals.length; i += 2) {
      if (cp >= _intervals[i] && cp <= _intervals[i + 1]) {
        return true;
      }
    }
    return false;
  }
}

/// XSD 1.1 / XML `\s` whitespace predicate (`#x20 | #x9 | #xA | #xD`), which is
/// intentionally narrower than ECMA-262 `\s`.
final class _XmlSpacePredicate implements _CharPredicate {
  const _XmlSpacePredicate();

  @override
  bool matches(int cp) => cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D;
}

/// XSD 1.1 `\d` decimal-digit predicate (`\p{Nd}` across all Unicode scripts,
/// unlike ASCII-only ECMA-262 `\d`).
final class _DecimalDigitPredicate implements _CharPredicate {
  const _DecimalDigitPredicate();

  @override
  bool matches(int cp) {
    if (cp < 0x80) {
      return cp >= 0x30 && cp <= 0x39;
    }
    if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    return _kDecimalDigitCategory.hasMatch(String.fromCharCode(cp));
  }
}

/// XSD 1.1 `\w` word-character predicate
/// (`[#x0000-#x10FFFF-[\p{P}\p{Z}\p{C}]]`).
final class _XPathWordPredicate implements _CharPredicate {
  const _XPathWordPredicate();

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    final s = String.fromCharCode(cp);
    return !_kPunctCategory.hasMatch(s) &&
        !_kSeparatorCategory.hasMatch(s) &&
        !_kOtherCategory.hasMatch(s);
  }
}

/// XML 1.0 Fifth Edition §2.3 `\i` (`NameStartChar`) predicate.
final class _XmlNameStartPredicate implements _CharPredicate {
  const _XmlNameStartPredicate();

  @override
  bool matches(int cp) => _isXmlNameStartChar(cp);
}

/// XML 1.0 Fifth Edition §2.3 `\c` (`NameChar`) predicate.
final class _XmlNameCharPredicate implements _CharPredicate {
  const _XmlNameCharPredicate();

  @override
  bool matches(int cp) =>
      _isXmlNameStartChar(cp) ||
      cp == 0x2D ||
      cp == 0x2E ||
      (cp >= 0x30 && cp <= 0x39) ||
      cp == 0xB7 ||
      (cp >= 0x0300 && cp <= 0x036F) ||
      (cp >= 0x203F && cp <= 0x2040);
}

/// Whether [cp] matches XML 1.0 Fifth Edition `[4] NameStartChar` (including
/// astral `[#x10000-#xEFFFF]`).
bool _isXmlNameStartChar(int cp) =>
    cp == 0x3A ||
    (cp >= 0x41 && cp <= 0x5A) ||
    cp == 0x5F ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xC0 && cp <= 0xD6) ||
    (cp >= 0xD8 && cp <= 0xF6) ||
    (cp >= 0xF8 && cp <= 0x2FF) ||
    (cp >= 0x370 && cp <= 0x37D) ||
    (cp >= 0x37F && cp <= 0x1FFF) ||
    (cp >= 0x200C && cp <= 0x200D) ||
    (cp >= 0x2070 && cp <= 0x218F) ||
    (cp >= 0x2C00 && cp <= 0x2FEF) ||
    (cp >= 0x3001 && cp <= 0xD7FF) ||
    (cp >= 0xF900 && cp <= 0xFDCF) ||
    (cp >= 0xFDF0 && cp <= 0xFFFD) ||
    (cp >= 0x10000 && cp <= 0xEFFFF);

/// Disjunction over positive character-class atoms (`[abc0-9]`).
final class _UnionPredicate implements _CharPredicate {
  const _UnionPredicate(this._members);
  final List<_CharPredicate> _members;

  @override
  bool matches(int cp) {
    for (var i = 0; i < _members.length; i++) {
      if (_members[i].matches(cp)) {
        return true;
      }
    }
    return false;
  }
}

/// Negated character-class or `\P{...}` / `\S` / `\D` / `\W` / `\I` / `\C`
/// complement over valid Unicode scalar code points.
final class _ComplementPredicate implements _CharPredicate {
  const _ComplementPredicate(this._inner);
  final _CharPredicate _inner;

  @override
  bool matches(int cp) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    return !_inner.matches(cp);
  }
}

/// XSD 1.1 character-class subtraction predicate (`[base-[excluded]]`).
final class _SubtractPredicate implements _CharPredicate {
  const _SubtractPredicate(this._base, this._excluded);
  final _CharPredicate _base;
  final _CharPredicate _excluded;

  @override
  bool matches(int cp) => _base.matches(cp) && !_excluded.matches(cp);
}

// ============================================================================
// XPath 3.1 / XSD 1.1 Regex AST & Parser
// ============================================================================

/// Parsed XPath 3.1 regular-expression AST node carrying its pre-unroll
/// [estimatedStates] upper bound.
sealed class _RegexAst {
  const _RegexAst(this.estimatedStates);

  /// Conservative [BigInt] NFA state-count estimate checked against
  /// [ShaclQuotas.maxRegexStates] *before* unrolling `{m,n}` repetitions.
  final BigInt estimatedStates;
}

/// Epsilon (`""`) branch AST node.
final class _EmptyAst extends _RegexAst {
  _EmptyAst() : super(BigInt.one);
}

/// Start-of-input (`!multiline`) or start-of-`#x0A`-line (`multiline`) `^`
/// zero-width assertion.
final class _AnchorStartAst extends _RegexAst {
  _AnchorStartAst({required this.multiline}) : super(BigInt.one);
  final bool multiline;
}

/// End-of-input (`!multiline`) or before-`#x0A`-newline (`multiline`) `$`
/// zero-width assertion.
final class _AnchorEndAst extends _RegexAst {
  _AnchorEndAst({required this.multiline}) : super(BigInt.one);
  final bool multiline;
}

/// Single-rune consuming AST node labeled with [predicate].
final class _ConsumeAst extends _RegexAst {
  _ConsumeAst(this.predicate) : super(BigInt.one);
  final _CharPredicate predicate;
}

/// Concatenation (`p_0 p_1 ... p_k`) AST node.
final class _SequenceAst extends _RegexAst {
  _SequenceAst(this.parts, BigInt cost) : super(cost);

  /// Ordered sub-expressions matched sequentially.
  final List<_RegexAst> parts;
}

/// Disjunction (`b_0 | b_1 | ... | b_k`) AST node.
final class _AlternationAst extends _RegexAst {
  _AlternationAst(this.branches, BigInt cost) : super(cost);

  /// Ordered alternative branches tried left to right.
  final List<_RegexAst> branches;
}

/// Bounded (`{min,max}`, `?`) or unbounded (`*`, `+`, `{min,}`) quantifier AST
/// node.
final class _RepeatAst extends _RegexAst {
  const _RepeatAst({
    required this.body,
    required this.min,
    required this.max,
    required this.isReluctant,
    required BigInt cost,
  }) : super(cost);

  /// Quantified sub-expression.
  final _RegexAst body;

  /// Minimum required repetitions (`>= 0`).
  final int min;

  /// Maximum permitted repetitions, or `null` when unbounded (`{min,}`).
  final int? max;

  /// Whether a trailing `?` modifier makes this quantifier reluctant.
  final bool isReluctant;
}

/// Numbered capturing group `( ... )` AST node emitted when `emitCaptures` is
/// `true` (`+ 2` capture-boundary `_SaveNfaState`s).
final class _CaptureGroupAst extends _RegexAst {
  const _CaptureGroupAst({
    required this.captureId,
    required this.body,
    required BigInt cost,
  }) : super(cost);

  /// 1-based capturing group index.
  final int captureId;

  /// Inner group AST.
  final _RegexAst body;
}

/// Recursive-descent W3C XPath 3.1 §5.6.1 / XSD 1.1 Appendix G parser enforcing
/// [ShaclQuotas.maxCompileDepth], [ShaclQuotas.maxRegexStates], and `limit: 0`
/// [ShaclQuotaKind.regexBackreference].
final class _XPathRegexParser {
  _XPathRegexParser(
    this._runes, {
    required this.dotAll,
    required this.multiline,
    required this.ignoreCase,
    required this.quotas,
    required this.subject,
    required this.predicate,
    this.emitCaptures = false,
  }) : _maxStatesBig = BigInt.from(quotas.maxRegexStates);

  /// Pattern code points (already stripped of free-spacing whitespace when `x`
  /// mode was specified).
  final Int32List _runes;

  /// Whether `s` (`dotAll`) flag is active.
  final bool dotAll;

  /// Whether `m` (`multiline`) flag is active.
  final bool multiline;

  /// Whether `i` (`ignoreCase`) flag is active.
  final bool ignoreCase;

  /// Compile-time ceilings (`maxCompileDepth` and `maxRegexStates`).
  final ShaclQuotas quotas;

  /// Optional shapes-graph subject attached to diagnostic exceptions.
  final RdfTerm? subject;

  /// Optional shapes-graph predicate attached to diagnostic exceptions.
  final Iri? predicate;

  /// Whether numbered capturing `(...)` groups emit [_CaptureGroupAst] wrappers
  /// (`+ 2` capture-boundary NFA states per group).
  final bool emitCaptures;

  /// [ShaclQuotas.maxRegexStates] cached as a [BigInt] for overflow-free
  /// `{m,n}` pre-unroll multiplication.
  final BigInt _maxStatesBig;

  /// Current 0-based cursor into [_runes].
  int _pos = 0;

  /// Active group / character-class nesting depth (`<= quotas.maxCompileDepth`).
  int _depth = 0;

  /// Total 1-based capturing `(...)` groups opened so far (`(?:...)` excluded).
  int _openedCaptures = 0;

  /// Number of 1-based capturing groups parsed in the pattern.
  int get openedCaptures => _openedCaptures;

  /// Set of 1-based capturing group numbers whose closing `)` has been parsed
  /// prior to the current offset (required by XPath 3.1 `FORX0002`).
  final Set<int> _closedCaptures = <int>{};

  /// Parses the entire [_runes] buffer as a top-level XPath `regExp`
  /// production.
  _RegexAst parseRoot() {
    final ast = _parseRegExp();
    if (_pos != _runes.length) {
      _syntaxError('Unexpected character at offset $_pos.');
    }
    _checkStateCost(ast.estimatedStates);
    return ast;
  }

  /// Parses an XPath `regExp` alternation (`branch ('|' branch)*`).
  _RegexAst _parseRegExp() {
    final first = _parseBranch();
    if (_pos >= _runes.length || _runes[_pos] != 0x7C /* '|' */ ) {
      return first;
    }
    final branches = <_RegexAst>[first];
    var cost = first.estimatedStates;
    while (_pos < _runes.length && _runes[_pos] == 0x7C) {
      _pos++;
      final next = _parseBranch();
      branches.add(next);
      cost = cost + BigInt.one + next.estimatedStates;
      _checkStateCost(cost);
    }
    return _AlternationAst(branches, cost);
  }

  /// Parses a concatenation `branch` (`piece*`) up to `'|'`, `')'`, or end of
  /// pattern.
  _RegexAst _parseBranch() {
    final parts = <_RegexAst>[];
    var cost = BigInt.zero;
    while (_pos < _runes.length) {
      final cp = _runes[_pos];
      if (cp == 0x7C /* '|' */ || cp == 0x29 /* ')' */ ) {
        break;
      }
      final piece = _parsePiece();
      parts.add(piece);
      cost += piece.estimatedStates;
      _checkStateCost(cost);
    }
    if (parts.isEmpty) {
      return _EmptyAst();
    }
    if (parts.length == 1) {
      return parts.single;
    }
    return _SequenceAst(parts, cost);
  }

  /// Parses an `atom` with an optional quantifier (`?`, `*`, `+`, `{n,m}`),
  /// reluctant `?` modifier, and pre-unroll [BigInt] state-cost verification.
  _RegexAst _parsePiece() {
    final atom = _parseAtom();
    if (_pos >= _runes.length) {
      return atom;
    }
    final q = _runes[_pos];
    BigInt minBig;
    BigInt? maxBig;
    if (q == 0x3F /* '?' */ ) {
      _pos++;
      minBig = BigInt.zero;
      maxBig = BigInt.one;
    } else if (q == 0x2A /* '*' */ ) {
      _pos++;
      minBig = BigInt.zero;
      maxBig = null;
    } else if (q == 0x2B /* '+' */ ) {
      _pos++;
      minBig = BigInt.one;
      maxBig = null;
    } else if (q == 0x7B /* '{' */ ) {
      _pos++;
      final bounds = _parseBracedQuantity();
      minBig = bounds.$1;
      maxBig = bounds.$2;
    } else {
      return atom;
    }

    // Optional XPath 3.1 reluctant `?` modifier (`??`, `*?`, `+?`, `{n,m}?`).
    var isReluctant = false;
    if (_pos < _runes.length && _runes[_pos] == 0x3F /* '?' */ ) {
      isReluctant = true;
      _pos++;
    }

    // Reject ungrouped chained quantifiers such as `a**`, `a+?+`, `a{1}{2}`.
    if (_pos < _runes.length) {
      final trailing = _runes[_pos];
      if (trailing == 0x3F ||
          trailing == 0x2A ||
          trailing == 0x2B ||
          trailing == 0x7B) {
        _syntaxError('Chained quantifier without grouping at offset $_pos.');
      }
    }

    // Pre-unroll O(1) BigInt state-budget enforcement (charging >= 1 state per
    // repetition even on nullable sub-expressions such as `(){100000000}`).
    final subCost = atom.estimatedStates < BigInt.one
        ? BigInt.one
        : atom.estimatedStates;
    final BigInt repeatCost;
    if (maxBig == null) {
      if (minBig <= BigInt.one) {
        repeatCost = subCost + BigInt.one;
      } else {
        repeatCost = minBig * subCost + BigInt.one;
      }
    } else if (maxBig == BigInt.zero) {
      repeatCost = BigInt.one;
    } else {
      repeatCost =
          minBig * subCost + (maxBig - minBig) * (subCost + BigInt.one);
    }
    _checkStateCost(repeatCost);

    return _RepeatAst(
      body: atom,
      min: minBig.toInt(),
      max: maxBig?.toInt(),
      isReluctant: isReluctant,
      cost: repeatCost,
    );
  }

  /// Parses the body of a `{n}`, `{n,}`, or `{n,m}` quantifier after `'{'`,
  /// returning `(min, max)` as overflow-free [BigInt] bounds.
  (BigInt, BigInt?) _parseBracedQuantity() {
    final minVal = _parseUnsignedBigIntDigits();
    if (_pos >= _runes.length) {
      _syntaxError('Unterminated "{" quantifier.');
    }
    final sep = _runes[_pos];
    if (sep == 0x7D /* '}' */ ) {
      _pos++;
      return (minVal, minVal);
    }
    if (sep != 0x2C /* ',' */ ) {
      _syntaxError('Expected "," or "}" in quantifier.');
    }
    _pos++;
    if (_pos >= _runes.length) {
      _syntaxError('Unterminated "{n," quantifier.');
    }
    if (_runes[_pos] == 0x7D /* '}' */ ) {
      _pos++;
      return (minVal, null);
    }
    final maxVal = _parseUnsignedBigIntDigits();
    if (_pos >= _runes.length || _runes[_pos] != 0x7D /* '}' */ ) {
      _syntaxError('Expected closing "}" in "{n,m}" quantifier.');
    }
    _pos++;
    if (minVal > maxVal) {
      _syntaxError('Quantifier lower bound ($minVal) exceeds upper ($maxVal).');
    }
    return (minVal, maxVal);
  }

  /// Parses one or more ASCII decimal digits at [_pos] into a [BigInt].
  BigInt _parseUnsignedBigIntDigits() {
    final start = _pos;
    while (_pos < _runes.length) {
      final d = _runes[_pos];
      if (d < 0x30 || d > 0x39) {
        break;
      }
      _pos++;
    }
    if (_pos == start) {
      _syntaxError('Expected decimal digits in "{...}" quantifier.');
    }
    final digits = String.fromCharCodes(_runes.sublist(start, _pos));
    return BigInt.parse(digits);
  }

  /// Parses an XPath `atom` (anchor, `.` wildcard, `(...)` or `(?:...)` group,
  /// `[...]` character class, `\` escape, or literal normal character).
  _RegexAst _parseAtom() {
    if (_pos >= _runes.length) {
      _syntaxError('Unexpected end of regex pattern.');
    }
    final cp = _runes[_pos];
    switch (cp) {
      case 0x5E: // '^'
        _pos++;
        return _AnchorStartAst(multiline: multiline);
      case 0x24: // '$'
        _pos++;
        return _AnchorEndAst(multiline: multiline);
      case 0x2E: // '.'
        _pos++;
        return _ConsumeAst(_WildcardPredicate(dotAll: dotAll));
      case 0x28: // '('
        _enterNestedConstruct();
        _pos++;
        var isNonCapturing = false;
        var captureId = 0;
        if (_pos < _runes.length && _runes[_pos] == 0x3F /* '?' */ ) {
          if (_pos + 1 >= _runes.length ||
              _runes[_pos + 1] != 0x3A /* ':' */ ) {
            _syntaxError(
              'Unsupported "(?..." group syntax; only "(?:" is valid.',
            );
          }
          _pos += 2;
          isNonCapturing = true;
        } else {
          captureId = ++_openedCaptures;
        }
        final inner = _parseRegExp();
        if (_pos >= _runes.length || _runes[_pos] != 0x29 /* ')' */ ) {
          _syntaxError('Unclosed "(" group in sh:pattern.');
        }
        _pos++;
        if (!isNonCapturing) {
          _closedCaptures.add(captureId);
        }
        _depth--;
        if (!isNonCapturing && emitCaptures) {
          final capCost = inner.estimatedStates + BigInt.two;
          _checkStateCost(capCost);
          return _CaptureGroupAst(
            captureId: captureId,
            body: inner,
            cost: capCost,
          );
        }
        return inner;
      case 0x5B: // '['
        return _ConsumeAst(_parseCharClassExpr());
      case 0x5C: // '\'
        return _parseAtomEscape();
      case 0x3F || 0x2A || 0x2B || 0x7B || 0x7D || 0x29 || 0x7C || 0x5D:
        _syntaxError('Unexpected unescaped metacharacter at offset $_pos.');
      default:
        _pos++;
        return _ConsumeAst(_SingleCharPredicate(cp, ignoreCase: ignoreCase));
    }
  }

  /// Parses a backslash escape outside `[...]`, rejecting `\0`, unclosed
  /// backreferences (`FORX0002`), and valid backreferences (via `limit: 0`
  /// [ShaclQuotaKind.regexBackreference]).
  _RegexAst _parseAtomEscape() {
    // Consume the leading backslash.
    _pos++;
    if (_pos >= _runes.length) {
      _syntaxError('Trailing "\\" at end of sh:pattern.');
    }
    final esc = _runes[_pos];
    if (esc == 0x30 /* '0' */ ) {
      _syntaxError('Invalid "\\0" escape in XPath 3.1 regex.');
    }
    if (esc >= 0x31 && esc <= 0x39) {
      // XPath 3.1 §5.6.1.2 backreference `\[1-9][0-9]*`: multi-digit digits
      // continue greedily only while `candidate <= _openedCaptures` (otherwise
      // trailing digits are literal characters following `\<groupNum>`).
      var groupNum = esc - 0x30;
      _pos++;
      while (_pos < _runes.length) {
        final next = _runes[_pos];
        if (next < 0x30 || next > 0x39) {
          break;
        }
        final candidate = groupNum * 10 + (next - 0x30);
        if (candidate > _openedCaptures) {
          break;
        }
        groupNum = candidate;
        _pos++;
      }
      if (!_closedCaptures.contains(groupNum)) {
        _syntaxError(
          'Backreference "\\$groupNum" refers to an unclosed or non-existent '
          'capturing group.',
        );
      }
      throw ShaclQuotaException(
        'XPath backreference "\\$groupNum" is not supported by the linear-time '
        'Thompson NFA regex engine.',
        kind: ShaclQuotaKind.regexBackreference,
        limit: 0,
        observed: groupNum,
      );
    }

    final singleCp = _tryConsumeSingleCharEsc();
    if (singleCp != null) {
      return _ConsumeAst(
        _SingleCharPredicate(singleCp, ignoreCase: ignoreCase),
      );
    }
    return _ConsumeAst(_parseMultiOrCategoryEsc());
  }

  /// Parses an XSD 1.1 / XPath 3.1 `charClassExpr` (`[...]`, `[^...]`, and
  /// arbitrary nested `-[...]` character-class subtractions).
  _CharPredicate _parseCharClassExpr() {
    _enterNestedConstruct();
    // Consume the opening '['.
    _pos++;
    if (_pos >= _runes.length) {
      _syntaxError('Unterminated "[" character class.');
    }
    var negated = false;
    if (_runes[_pos] == 0x5E /* '^' */ ) {
      negated = true;
      _pos++;
    }

    final items = <_CharPredicate>[];
    var hasSubtraction = false;

    while (_pos < _runes.length) {
      final cp = _runes[_pos];
      if (cp == 0x5D /* ']' */ ) {
        break;
      }
      if (cp == 0x5B /* '[' */ ) {
        _syntaxError('Unescaped "[" inside character class.');
      }
      if (cp == 0x2D /* '-' */ ) {
        // Unescaped '-': either subtraction `-[...]`, or literal '-' strictly
        // at the start or end of `posCharGroup`.
        if (_pos + 1 < _runes.length && _runes[_pos + 1] == 0x5B /* '[' */ ) {
          if (items.isEmpty) {
            _syntaxError(
              'Empty character class prior to "-[...]" subtraction.',
            );
          }
          hasSubtraction = true;
          break;
        }
        final atStart = items.isEmpty;
        final beforeClose =
            _pos + 1 < _runes.length && _runes[_pos + 1] == 0x5D /* ']' */;
        final beforeSub =
            _pos + 2 < _runes.length &&
            _runes[_pos + 1] == 0x2D &&
            _runes[_pos + 2] == 0x5B;
        if (atStart || beforeClose || beforeSub) {
          _pos++;
          items.add(_SingleCharPredicate(0x2D, ignoreCase: ignoreCase));
          continue;
        }
        _syntaxError('Unescaped "-" in middle of character class.');
      }

      // Parse either a multi/category escape or a `charOrEsc` candidate that
      // may begin a `c1-c2` range.
      int? firstRangeCp;
      if (cp == 0x5C /* '\' */ ) {
        _pos++;
        if (_pos >= _runes.length) {
          _syntaxError('Trailing "\\" inside character class.');
        }
        final single = _tryConsumeSingleCharEsc();
        if (single != null) {
          firstRangeCp = single;
        } else {
          items.add(_parseMultiOrCategoryEsc());
          continue;
        }
      } else {
        firstRangeCp = cp;
        _pos++;
      }

      // Check whether `firstRangeCp` is followed by a `-` range operator (as
      // opposed to trailing `-]`, subtraction `-[...]`, or `--[...]`).
      if (_pos < _runes.length && _runes[_pos] == 0x2D /* '-' */ ) {
        final nextIdx = _pos + 1;
        if (nextIdx >= _runes.length) {
          _syntaxError('Unterminated character class after "-".');
        }
        final afterDash = _runes[nextIdx];
        final isTrailingDash = afterDash == 0x5D /* ']' */;
        final isSub = afterDash == 0x5B /* '[' */;
        final isDashBeforeSub =
            afterDash == 0x2D &&
            nextIdx + 1 < _runes.length &&
            _runes[nextIdx + 1] == 0x5B;
        if (!isTrailingDash && !isSub && !isDashBeforeSub) {
          _pos++; // consume range '-'
          final endCp = _parseRangeEndpoint();
          if (firstRangeCp > endCp) {
            _syntaxError(
              'Inverted character range in character class '
              '(0x${firstRangeCp.toRadixString(16)} > '
              '0x${endCp.toRadixString(16)}).',
            );
          }
          items.add(
            firstRangeCp == endCp
                ? _SingleCharPredicate(firstRangeCp, ignoreCase: ignoreCase)
                : _RangeCharPredicate(
                    firstRangeCp,
                    endCp,
                    ignoreCase: ignoreCase,
                  ),
          );
          continue;
        }
      }

      items.add(_SingleCharPredicate(firstRangeCp, ignoreCase: ignoreCase));
    }

    if (items.isEmpty) {
      _syntaxError('Empty character class "[]" or "[^]".');
    }

    _CharPredicate groupPred = items.length == 1
        ? items.single
        : _UnionPredicate(items);
    if (negated) {
      groupPred = _ComplementPredicate(groupPred);
    }

    if (hasSubtraction) {
      _pos++; // consume '-' before '['
      final subtracted = _parseCharClassExpr();
      groupPred = _SubtractPredicate(groupPred, subtracted);
    }

    if (_pos >= _runes.length || _runes[_pos] != 0x5D /* ']' */ ) {
      _syntaxError('Missing closing "]" in character class.');
    }
    _pos++; // consume ']'
    _depth--;
    return groupPred;
  }

  /// Parses the upper code-point endpoint `c2` of a `c1-c2` character range.
  int _parseRangeEndpoint() {
    if (_pos >= _runes.length) {
      _syntaxError('Missing range endpoint in character class.');
    }
    final cp = _runes[_pos];
    if (cp == 0x2D || cp == 0x5B || cp == 0x5D) {
      _syntaxError(
        'Unescaped metacharacter cannot terminate a character range.',
      );
    }
    if (cp == 0x5C /* '\' */ ) {
      _pos++;
      if (_pos >= _runes.length) {
        _syntaxError('Trailing "\\" in character range.');
      }
      final single = _tryConsumeSingleCharEsc();
      if (single == null) {
        _syntaxError(
          'Multi-character or category escape cannot terminate a character range.',
        );
      }
      return single;
    }
    _pos++;
    return cp;
  }

  /// Consumes a `SingleCharEsc` at [_pos] (immediately following `'\'`), or
  /// returns `null` without advancing [_pos] when the character begins a
  /// multi-character or category escape.
  int? _tryConsumeSingleCharEsc() {
    final esc = _runes[_pos];
    final int? mapped = switch (esc) {
      0x6E => 0x0A, // 'n' -> LF
      0x72 => 0x0D, // 'r' -> CR
      0x74 => 0x09, // 't' -> TAB
      0x5C || // '\'
      0x7C || // '|'
      0x2E || // '.'
      0x3F || // '?'
      0x2A || // '*'
      0x2B || // '+'
      0x28 || // '('
      0x29 || // ')'
      0x7B || // '{'
      0x7D || // '}'
      0x24 || // '$' (XPath 3.1 SingleCharEsc extension)
      0x2D || // '-'
      0x5B || // '['
      0x5D || // ']'
      0x5E => esc, // '^'
      _ => null,
    };
    if (mapped != null) {
      _pos++;
    }
    return mapped;
  }

  /// Parses an XSD 1.1 `MultiCharEsc` (`\s`, `\S`, `\d`, `\D`, `\w`, `\W`,
  /// `\i`, `\I`, `\c`, `\C`) or `catEsc` / `complEsc` (`\p{...}`, `\P{...}`).
  _CharPredicate _parseMultiOrCategoryEsc() {
    final esc = _runes[_pos];
    switch (esc) {
      case 0x73: // 's'
        _pos++;
        return const _XmlSpacePredicate();
      case 0x53: // 'S'
        _pos++;
        return const _ComplementPredicate(_XmlSpacePredicate());
      case 0x64: // 'd'
        _pos++;
        return const _DecimalDigitPredicate();
      case 0x44: // 'D'
        _pos++;
        return const _ComplementPredicate(_DecimalDigitPredicate());
      case 0x77: // 'w'
        _pos++;
        return const _XPathWordPredicate();
      case 0x57: // 'W'
        _pos++;
        return const _ComplementPredicate(_XPathWordPredicate());
      case 0x69: // 'i'
        _pos++;
        return const _XmlNameStartPredicate();
      case 0x49: // 'I'
        _pos++;
        return const _ComplementPredicate(_XmlNameStartPredicate());
      case 0x63: // 'c'
        _pos++;
        return const _XmlNameCharPredicate();
      case 0x43: // 'C'
        _pos++;
        return const _ComplementPredicate(_XmlNameCharPredicate());
      case 0x70 || 0x50: // 'p' or 'P'
        final isComplement = esc == 0x50;
        _pos++;
        if (_pos >= _runes.length || _runes[_pos] != 0x7B /* '{' */ ) {
          _syntaxError('Expected "{" after "\\${isComplement ? 'P' : 'p'}".');
        }
        _pos++;
        final nameStart = _pos;
        while (_pos < _runes.length && _runes[_pos] != 0x7D /* '}' */ ) {
          _pos++;
        }
        if (_pos >= _runes.length || _pos == nameStart) {
          _syntaxError('Invalid or unclosed "\\p{...}" escape.');
        }
        final propName = String.fromCharCodes(_runes.sublist(nameStart, _pos));
        _pos++; // consume '}'
        final basePred = _resolveUnicodePropertyPredicate(propName);
        return isComplement ? _ComplementPredicate(basePred) : basePred;
      default:
        _syntaxError(
          'Invalid escape sequence "\\${String.fromCharCode(esc)}".',
        );
    }
  }

  /// Resolves [propName] inside `\p{...}` / `\P{...}` to either a
  /// [_BlockPredicate] (`Is<BlockName>`) or a [_CategoryPredicate].
  _CharPredicate _resolveUnicodePropertyPredicate(String propName) {
    if (propName.startsWith('Is')) {
      if (propName.length <= 2) {
        _syntaxError('Empty Unicode block escape "\\p{Is}".');
      }
      for (var i = 2; i < propName.length; i++) {
        final cu = propName.codeUnitAt(i);
        final valid =
            (cu >= 0x41 && cu <= 0x5A) ||
            (cu >= 0x61 && cu <= 0x7A) ||
            (cu >= 0x30 && cu <= 0x39) ||
            cu == 0x2D;
        if (!valid) {
          _syntaxError(
            'Invalid character in XSD 1.1 block escape "\\p{$propName}".',
          );
        }
      }
      final blockKey = propName.substring(2);
      final intervals = _kXsdUnicodeBlocks[blockKey];
      if (intervals == null) {
        _syntaxError('Unknown Unicode block "\\p{$propName}".');
      }
      return _BlockPredicate(intervals);
    }

    if (!_kXsdCategoryCodes.contains(propName)) {
      _syntaxError('Unknown XSD 1.1 General_Category "\\p{$propName}".');
    }
    return _CategoryPredicate(propName);
  }

  /// Increments [_depth] for a `(...)` group or `[...]` character class and
  /// enforces [ShaclQuotas.maxCompileDepth].
  void _enterNestedConstruct() {
    _depth++;
    if (_depth > quotas.maxCompileDepth) {
      throw ShaclQuotaException(
        'Regex nesting depth ($_depth) exceeds '
        'maxCompileDepth (${quotas.maxCompileDepth}).',
        kind: ShaclQuotaKind.maxCompileDepth,
        limit: quotas.maxCompileDepth,
        observed: _depth,
      );
    }
  }

  /// Verifies that the estimated NFA state [cost] does not exceed
  /// [ShaclQuotas.maxRegexStates].
  void _checkStateCost(BigInt cost) {
    if (cost > _maxStatesBig) {
      final observed = cost > BigInt.from(0x3FFFFFFF)
          ? 0x3FFFFFFF
          : cost.toInt();
      throw ShaclQuotaException(
        'Compiled XPath regex exceeds maxRegexStates (${quotas.maxRegexStates}).',
        kind: ShaclQuotaKind.maxRegexStates,
        limit: quotas.maxRegexStates,
        observed: observed,
      );
    }
  }

  /// Throws a [ShaclIllFormedShapesGraphException] (`syntaxRuleId:
  /// 'pattern-regex'`) with [reason].
  Never _syntaxError(String reason) {
    throw ShaclIllFormedShapesGraphException(
      reason,
      syntaxRuleId: 'pattern-regex',
      subject: subject,
      predicate: predicate,
    );
  }
}

// ============================================================================
// Thompson NFA Builder & Linear-Time Simulator
// ============================================================================

/// Node in a compiled Thompson NFA transition graph.
sealed class _NfaState {
  const _NfaState();
}

/// Terminal accepting NFA state; reaching this state during epsilon closure
/// immediately confirms an unanchored `fn:matches` hit.
final class _AcceptNfaState extends _NfaState {
  const _AcceptNfaState();
}

/// Unconditional epsilon jump to state index [out].
final class _JumpNfaState extends _NfaState {
  _JumpNfaState(this.out);

  /// Target state index in [_ThompsonNfaExecutor._states].
  int out;
}

/// Epsilon fork branching simultaneously to state indices [out1] and [out2].
///
/// Mutable [out1] and [out2] targets allow cyclic `*` and `+` back-edges to be
/// patched in place during backward compilation.
final class _SplitNfaState extends _NfaState {
  _SplitNfaState(this.out1, this.out2);

  /// Primary branch target state index (pushed last so it is visited first).
  int out1;

  /// Secondary branch target state index.
  int out2;
}

/// Zero-width `^` assertion advancing via epsilon to [out] iff at input offset
/// `0` or (when [multiline] is `true`) immediately after `\n` (`0x0A`).
final class _AnchorStartNfaState extends _NfaState {
  _AnchorStartNfaState(this.out, {required this.multiline});

  /// Target state index entered when the start-of-input/line assertion holds.
  int out;

  /// Whether `m` (`multiline`) mode allows matching after `\n` (`0x0A`).
  final bool multiline;
}

/// Zero-width `$` assertion advancing via epsilon to [out] iff at end of input
/// or (when [multiline] is `true`) immediately before `\n` (`0x0A`).
final class _AnchorEndNfaState extends _NfaState {
  _AnchorEndNfaState(this.out, {required this.multiline});

  /// Target state index entered when the end-of-input/line assertion holds.
  int out;

  /// Whether `m` (`multiline`) mode allows matching before `\n` (`0x0A`).
  final bool multiline;
}

/// Rune-consuming NFA state advancing to [out] when the current input code
/// point satisfies [predicate].
final class _ConsumeNfaState extends _NfaState {
  _ConsumeNfaState(this.predicate, this.out);

  /// Scalar-value predicate tested against the current input rune.
  final _CharPredicate predicate;

  /// Next state index entered after consuming a matching rune.
  int out;
}

/// Zero-width capture-register boundary state saving the current rune offset
/// into register [slot] and advancing via epsilon to [out] (emitted only when
/// `emitCaptures: true`).
final class _SaveNfaState extends _NfaState {
  _SaveNfaState(this.slot, this.out);

  /// Register index (`2 * group` for start, `2 * group + 1` for end).
  final int slot;

  /// Target state index entered after recording [slot].
  int out;
}

/// Compiles a validated [_RegexAst] into an immutable array of [_NfaState]s
/// bounded by [ShaclQuotas.maxRegexStates].
///
/// Compilation runs backward in continuation-passing style ([_compileTo] wires
/// an AST fragment directly into a known continuation `nextId`), eliminating
/// synthetic tail-patch lists on sequences and bounded repetitions.
final class _ThompsonNfaBuilder {
  _ThompsonNfaBuilder({required this.quotas, this.emitCaptures = false});

  /// Compile-time quota configuration governing [ShaclQuotas.maxRegexStates].
  final ShaclQuotas quotas;

  /// Whether to emit [_SaveNfaState] boundaries for group `0` and
  /// [_CaptureGroupAst] nodes.
  final bool emitCaptures;

  /// Mutable state arena frozen into an unmodifiable list by [build].
  final List<_NfaState> _states = <_NfaState>[];

  /// Compiles [root] into a zero-capture boolean [_ThompsonNfaExecutor].
  _ThompsonNfaExecutor build(_RegexAst root) {
    final acceptId = _alloc(const _AcceptNfaState());
    final startId = _compileTo(root, acceptId);
    return _ThompsonNfaExecutor(List<_NfaState>.unmodifiable(_states), startId);
  }

  /// Compiles [root] into a capturing [_PikeVmExecutor] wrapping group `0`
  /// (`[matchStart, matchEnd)`) in slots `0` and `1`.
  _PikeVmExecutor buildPikeVm(
    _RegexAst root, {
    required int patternCaptureCount,
  }) {
    final acceptId = _alloc(const _AcceptNfaState());
    final saveEnd0 = _alloc(_SaveNfaState(1, acceptId));
    final bodyStart = _compileTo(root, saveEnd0);
    final startId = _alloc(_SaveNfaState(0, bodyStart));
    return _PikeVmExecutor(
      List<_NfaState>.unmodifiable(_states),
      startId,
      patternCaptureCount: patternCaptureCount,
    );
  }

  /// Appends [state] to [_states] after enforcing [ShaclQuotas.maxRegexStates]
  /// and returns its 0-based state index.
  int _alloc(_NfaState state) {
    if (_states.length + 1 > quotas.maxRegexStates) {
      throw ShaclQuotaException(
        'Compiled XPath regex state count (${_states.length + 1}) exceeds '
        'maxRegexStates (${quotas.maxRegexStates}).',
        kind: ShaclQuotaKind.maxRegexStates,
        limit: quotas.maxRegexStates,
        observed: _states.length + 1,
      );
    }
    final id = _states.length;
    _states.add(state);
    return id;
  }

  /// Compiles [ast] so that every accepting path exits to [nextId], returning
  /// the entry state index of the compiled sub-automaton.
  int _compileTo(_RegexAst ast, int nextId) {
    switch (ast) {
      case _EmptyAst():
        return _alloc(_JumpNfaState(nextId));
      case _AnchorStartAst(:final multiline):
        return _alloc(_AnchorStartNfaState(nextId, multiline: multiline));
      case _AnchorEndAst(:final multiline):
        return _alloc(_AnchorEndNfaState(nextId, multiline: multiline));
      case _ConsumeAst(:final predicate):
        return _alloc(_ConsumeNfaState(predicate, nextId));
      case _CaptureGroupAst(:final captureId, :final body):
        if (!emitCaptures) {
          return _compileTo(body, nextId);
        }
        final saveClose = _alloc(_SaveNfaState(2 * captureId + 1, nextId));
        final bodyEntry = _compileTo(body, saveClose);
        return _alloc(_SaveNfaState(2 * captureId, bodyEntry));
      case _SequenceAst(:final parts):
        var target = nextId;
        for (var i = parts.length - 1; i >= 0; i--) {
          target = _compileTo(parts[i], target);
        }
        return target;
      case _AlternationAst(:final branches):
        var right = _compileTo(branches.last, nextId);
        for (var i = branches.length - 2; i >= 0; i--) {
          final left = _compileTo(branches[i], nextId);
          right = _alloc(_SplitNfaState(left, right));
        }
        return right;
      case _RepeatAst(:final body, :final min, :final max, :final isReluctant):
        if (max != null) {
          if (max == 0) {
            return _alloc(_JumpNfaState(nextId));
          }
          var target = nextId;
          final optionalCopies = max - min;
          for (var i = 0; i < optionalCopies; i++) {
            final copyEntry = _compileTo(body, target);
            target = _alloc(
              isReluctant
                  ? _SplitNfaState(target, copyEntry)
                  : _SplitNfaState(copyEntry, target),
            );
          }
          for (var i = 0; i < min; i++) {
            target = _compileTo(body, target);
          }
          return target;
        }
        // Unbounded upper limit (`{min,}`):
        if (min == 0) {
          // `body*` / `body*?`: split -> (body -> split) | nextId
          final split = _SplitNfaState(nextId, nextId);
          final splitId = _alloc(split);
          final bodyEntry = _compileTo(body, splitId);
          if (isReluctant) {
            split
              ..out1 = nextId
              ..out2 = bodyEntry;
          } else {
            split
              ..out1 = bodyEntry
              ..out2 = nextId;
          }
          return splitId;
        }
        // `min >= 1`: `(min - 1)` mandatory copies followed by `body+` / `body+?`.
        final split = _SplitNfaState(nextId, nextId);
        final splitId = _alloc(split);
        final loopBodyEntry = _compileTo(body, splitId);
        if (isReluctant) {
          split
            ..out1 = nextId
            ..out2 = loopBodyEntry;
        } else {
          split
            ..out1 = loopBodyEntry
            ..out2 = nextId;
        }
        var target = loopBodyEntry;
        for (var i = 0; i < min - 1; i++) {
          target = _compileTo(body, target);
        }
        return target;
    }
  }
}

/// Linear-time `O(|states| * |input|)` Thompson NFA simulator implementing
/// unanchored XPath 3.1 `fn:matches` semantics.
///
/// At each rune boundary `pos in 0..n`:
/// 1. Increments `generation` so `visited[sid] == generation` deduplicates
///    epsilon-closure visits (including nullable `()*` self-loops) in `O(1)`
///    without clearing `visited`;
/// 2. Expands epsilon closures of all states carried over from `pos - 1` plus a
///    fresh entry at [_startId] (unanchored substring search); and
/// 3. Tests every active [_ConsumeNfaState] against `inputRunes[pos]`, charging
///    each epsilon visit and character test to `chargeSteps`.
final class _ThompsonNfaExecutor implements _RegexExecutor {
  const _ThompsonNfaExecutor(this._states, this._startId);

  /// Immutable state table indexed by state ID.
  final List<_NfaState> _states;

  /// Entry state index seeded at every input offset for unanchored matching.
  final int _startId;

  @override
  bool matches(
    String rawInput,
    Int32List inputRunes,
    void Function(int steps) chargeSteps,
  ) {
    final stateCount = _states.length;
    final visited = Int32List(stateCount);
    var generation = 0;
    final activeConsume = <int>[];
    final nextTargets = <int>[];
    final epsStack = <int>[];

    bool addEpsilonClosure(int seedState, int pos) {
      epsStack.add(seedState);
      while (epsStack.isNotEmpty) {
        final sid = epsStack.removeLast();
        if (visited[sid] == generation) {
          continue;
        }
        visited[sid] = generation;
        chargeSteps(1);
        final st = _states[sid];
        switch (st) {
          case _AcceptNfaState():
            epsStack.clear();
            return true;
          case _JumpNfaState(:final out):
            epsStack.add(out);
          case _SplitNfaState(:final out1, :final out2):
            epsStack
              ..add(out2)
              ..add(out1);
          case _AnchorStartNfaState(:final out, :final multiline):
            if (pos == 0 ||
                (multiline && pos > 0 && inputRunes[pos - 1] == 0x0A)) {
              epsStack.add(out);
            }
          case _AnchorEndNfaState(:final out, :final multiline):
            if (pos == inputRunes.length ||
                (multiline &&
                    pos < inputRunes.length &&
                    inputRunes[pos] == 0x0A)) {
              epsStack.add(out);
            }
          case _ConsumeNfaState():
            activeConsume.add(sid);
          case _SaveNfaState(:final out):
            epsStack.add(out);
        }
      }
      return false;
    }

    final n = inputRunes.length;
    for (var pos = 0; pos <= n; pos++) {
      generation++;
      activeConsume.clear();

      // Advance states carried from `pos - 1`.
      for (var i = 0; i < nextTargets.length; i++) {
        if (addEpsilonClosure(nextTargets[i], pos)) {
          return true;
        }
      }
      nextTargets.clear();

      // Unanchored `fn:matches` semantics: allow a new match to begin at `pos`.
      if (addEpsilonClosure(_startId, pos)) {
        return true;
      }

      if (pos == n) {
        break;
      }

      final cp = inputRunes[pos];
      for (var i = 0; i < activeConsume.length; i++) {
        chargeSteps(1);
        final st = _states[activeConsume[i]] as _ConsumeNfaState;
        if (st.predicate.matches(cp)) {
          nextTargets.add(st.out);
        }
      }
    }

    return false;
  }
}

// ============================================================================
// W3C XPath 3.1 §5.6.3 String Replacement (`fn:replace` / `sparql:replace`)
// ============================================================================

/// W3C XPath 3.1 §5.6.1–§5.6.3 regular-expression error codes surfaced as
/// recoverable SPARQL evaluation failures.
enum XPathRegexErrorCode {
  /// `err:FORX0001`: Invalid regular expression flag outside `{s, m, i, x, q}`.
  forx0001,

  /// `err:FORX0002`: Invalid regular expression syntax or unpaired UTF-16
  /// surrogate.
  forx0002,

  /// `err:FORX0003`: Pattern matches the zero-length string `""` in
  /// `fn:replace`.
  forx0003,

  /// `err:FORX0004`: Invalid `$replacement` escape or variable syntax in
  /// non-`'q'` `fn:replace`.
  forx0004,
}

/// Non-throwing outcome of [evaluateXPathReplace].
///
/// Recoverable XPath regular-expression errors (`FORX0001`–`FORX0004`) are
/// returned via [XPathReplaceOutcome.error], whereas resource-ceiling breaches
/// continue to throw an uncaught [ShaclQuotaException].
final class XPathReplaceOutcome {
  /// Creates a successful `fn:replace` outcome wrapping [value].
  const XPathReplaceOutcome.ok(String this.value) : errorCode = null;

  /// Creates a failed `fn:replace` outcome wrapping [errorCode].
  const XPathReplaceOutcome.error(XPathRegexErrorCode this.errorCode)
    : value = null;

  /// The substituted output string when [isSuccess] is `true`, or `null` on
  /// error.
  final String? value;

  /// The XPath error code when [isSuccess] is `false`, or `null` on success.
  final XPathRegexErrorCode? errorCode;

  /// Whether replacement succeeded without a `FORX0001`–`FORX0004` error.
  bool get isSuccess => errorCode == null;
}

/// Cacheable compiled `(pattern, flags)` program for [evaluateXPathReplace].
///
/// Compiling the pattern independently of the `$replacement` template allows a
/// single cached instance to serve any number of focus nodes and dynamic
/// replacement strings.
final class CompiledXPathReplacer {
  const CompiledXPathReplacer._({
    required this.pattern,
    required this.flags,
    required this.isLiteralMode,
    required this.isIgnoreCase,
    required this.matchesEmptyString,
    required this.estimatedStateCount,
    this._literalNeedleRunes,
    this._literalKmpLps,
    this._literalIgnoreCasePredicates,
    this._pikeVm,
  });

  /// Original XPath regular-expression pattern string.
  final String pattern;

  /// Original XPath regular-expression flags string.
  final String flags;

  /// Whether `'q'` literal substring mode is active.
  final bool isLiteralMode;

  /// Whether `'i'` case-insensitive mode is active.
  final bool isIgnoreCase;

  /// Whether [pattern] matches the empty string `""` (`err:FORX0003` in
  /// `fn:replace`).
  final bool matchesEmptyString;

  /// Approximate automaton or literal state count charged against dynamic
  /// regex cache budgets.
  final int estimatedStateCount;

  /// Decoded Unicode scalar code points of [pattern] in `'q'` literal mode.
  final Int32List? _literalNeedleRunes;

  /// Precomputed Knuth-Morris-Pratt failure table for exact `'q'` literal
  /// replacement.
  final Int32List? _literalKmpLps;

  /// Per-character XPath `case-variant` matchers for `'qi'` case-insensitive
  /// literal replacement.
  final List<_SingleCharPredicate>? _literalIgnoreCasePredicates;

  /// Compiled capturing PikeVM automaton for non-literal replacement.
  final _PikeVmExecutor? _pikeVm;
}

/// Evaluates W3C XPath 3.1 §5.6.3 `fn:replace` (`sparql:replace`) in linear
/// time.
///
/// Reuses [cachedReplacer] when supplied, or compiles `(pattern, flags)` once
/// and notifies [onCompiledReplacer] so callers can cache the compiled program.
/// Returns [XPathReplaceOutcome.error] on recoverable `FORX0001`–`FORX0004`
/// errors, and throws an uncaught [ShaclQuotaException] when any regex or
/// evaluation-step ceiling in [quotas] is exceeded (including pre-charging one
/// step per materialized output UTF-16 code unit before writing to the result
/// buffer).
XPathReplaceOutcome evaluateXPathReplace(
  String input,
  String pattern,
  String replacement, {
  String flags = '',
  ShaclQuotas quotas = ShaclQuotas.defaults,
  void Function(int steps)? chargeSteps,
  CompiledXPathReplacer? cachedReplacer,
  void Function(CompiledXPathReplacer replacer)? onCompiledReplacer,
}) {
  if (findUnpairedSurrogateOffset(flags) >= 0) {
    return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0002);
  }

  var dotAll = false;
  var multiline = false;
  var ignoreCase = false;
  var freeSpacing = false;
  var literalMode = false;
  for (var i = 0; i < flags.length; i++) {
    switch (flags.codeUnitAt(i)) {
      case 0x73: // 's'
        dotAll = true;
      case 0x6D: // 'm'
        multiline = true;
      case 0x69: // 'i'
        ignoreCase = true;
      case 0x78: // 'x'
        freeSpacing = true;
      case 0x71: // 'q'
        literalMode = true;
      default:
        return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0001);
    }
  }

  if (findUnpairedSurrogateOffset(input) >= 0 ||
      findUnpairedSurrogateOffset(pattern) >= 0 ||
      findUnpairedSurrogateOffset(replacement) >= 0) {
    return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0002);
  }

  var localSteps = 0;
  final stepCharger =
      chargeSteps ??
      (int delta) {
        localSteps += delta;
        if (localSteps > quotas.maxEvaluationSteps) {
          throw ShaclQuotaException(
            'Regex replacement exceeded maxEvaluationSteps '
            '(${quotas.maxEvaluationSteps}).',
            kind: ShaclQuotaKind.maxEvaluationSteps,
            limit: quotas.maxEvaluationSteps,
            observed: localSteps,
          );
        }
      };

  var replacer = cachedReplacer;
  if (replacer == null) {
    final patternRunes = _toScalarRunes(pattern);
    if (patternRunes.length > quotas.maxRegexPatternLength) {
      throw ShaclQuotaException(
        'Regex pattern length (${patternRunes.length}) exceeds '
        'maxRegexPatternLength (${quotas.maxRegexPatternLength}).',
        kind: ShaclQuotaKind.maxRegexPatternLength,
        limit: quotas.maxRegexPatternLength,
        observed: patternRunes.length,
      );
    }

    if (literalMode) {
      if (patternRunes.isEmpty) {
        replacer = CompiledXPathReplacer._(
          pattern: pattern,
          flags: flags,
          isLiteralMode: true,
          isIgnoreCase: ignoreCase,
          matchesEmptyString: true,
          estimatedStateCount: 1,
          literalNeedleRunes: patternRunes,
        );
      } else if (ignoreCase) {
        final preds = List<_SingleCharPredicate>.generate(
          patternRunes.length,
          (k) => _SingleCharPredicate(patternRunes[k], ignoreCase: true),
          growable: false,
        );
        replacer = CompiledXPathReplacer._(
          pattern: pattern,
          flags: flags,
          isLiteralMode: true,
          isIgnoreCase: true,
          matchesEmptyString: false,
          estimatedStateCount: patternRunes.length + 1,
          literalNeedleRunes: patternRunes,
          literalIgnoreCasePredicates: preds,
        );
      } else {
        replacer = CompiledXPathReplacer._(
          pattern: pattern,
          flags: flags,
          isLiteralMode: true,
          isIgnoreCase: false,
          matchesEmptyString: false,
          estimatedStateCount: patternRunes.length + 1,
          literalNeedleRunes: patternRunes,
          literalKmpLps: _LiteralExactExecutor._buildKmpLps(patternRunes),
        );
      }
    } else {
      final effectiveRunes = freeSpacing
          ? _stripXPathFreeSpacing(patternRunes)
          : patternRunes;
      final _RegexAst ast;
      final int captureCount;
      final _PikeVmExecutor pike;
      final bool emptyMatch;
      try {
        final parser = _XPathRegexParser(
          effectiveRunes,
          dotAll: dotAll,
          multiline: multiline,
          ignoreCase: ignoreCase,
          quotas: quotas,
          subject: null,
          predicate: null,
          emitCaptures: true,
        );
        ast = parser.parseRoot();
        captureCount = parser.openedCaptures;
        pike = _ThompsonNfaBuilder(
          quotas: quotas,
          emitCaptures: true,
        ).buildPikeVm(ast, patternCaptureCount: captureCount);
        final emptyProbe = _ThompsonNfaBuilder(quotas: quotas).build(ast);
        emptyMatch = emptyProbe.matches('', Int32List(0), stepCharger);
      } on ShaclIllFormedShapesGraphException {
        return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0002);
      }
      replacer = CompiledXPathReplacer._(
        pattern: pattern,
        flags: flags,
        isLiteralMode: false,
        isIgnoreCase: ignoreCase,
        matchesEmptyString: emptyMatch,
        estimatedStateCount: pike._states.length,
        pikeVm: pike,
      );
    }
    onCompiledReplacer?.call(replacer);
  }

  final decodedInput = _toScalarRunesWithUtf16Offsets(input);
  final inputRunes = decodedInput.$1;
  final utf16Offsets = decodedInput.$2;
  if (inputRunes.length > quotas.maxRegexInputLength) {
    throw ShaclQuotaException(
      'Regex input length (${inputRunes.length}) exceeds '
      'maxRegexInputLength (${quotas.maxRegexInputLength}).',
      kind: ShaclQuotaKind.maxRegexInputLength,
      limit: quotas.maxRegexInputLength,
      observed: inputRunes.length,
    );
  }

  if (replacer.isLiteralMode) {
    if (replacer.matchesEmptyString) {
      return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0003);
    }
    final out = replacer.isIgnoreCase
        ? _replaceLiteralIgnoreCase(
            input,
            inputRunes,
            utf16Offsets,
            replacer._literalIgnoreCasePredicates!,
            replacement,
            stepCharger,
          )
        : _replaceLiteralExactKmp(
            input,
            inputRunes,
            utf16Offsets,
            replacer._literalNeedleRunes!,
            replacer._literalKmpLps!,
            replacement,
            stepCharger,
          );
    return XPathReplaceOutcome.ok(out);
  }

  final pike = replacer._pikeVm!;
  final parsedTemplate = _parseReplacementTemplate(
    replacement,
    pike.patternCaptureCount,
  );
  if (parsedTemplate == null) {
    return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0004);
  }
  if (replacer.matchesEmptyString) {
    return const XPathReplaceOutcome.error(XPathRegexErrorCode.forx0003);
  }

  final out = pike.replaceAll(
    input,
    inputRunes,
    utf16Offsets,
    parsedTemplate.$1,
    maxReferencedGroup: parsedTemplate.$2,
    chargeSteps: stepCharger,
  );
  return XPathReplaceOutcome.ok(out);
}

/// Decodes [input] into `(scalarRunes, runeToUtf16Offsets)` where
/// `runeToUtf16Offsets` has length `scalarRunes.length + 1` and maps each
/// 0-based rune boundary to its exact UTF-16 offset in [input].
(Int32List, Int32List) _toScalarRunesWithUtf16Offsets(String input) {
  final len = input.length;
  var count = 0;
  var i = 0;
  while (i < len) {
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len) {
      final next = input.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        count++;
        i += 2;
        continue;
      }
    }
    count++;
    i++;
  }

  final runes = Int32List(count);
  final offsets = Int32List(count + 1);
  var outIdx = 0;
  i = 0;
  while (i < len) {
    offsets[outIdx] = i;
    final cu = input.codeUnitAt(i);
    if (cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len) {
      final next = input.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        runes[outIdx++] = 0x10000 + ((cu - 0xD800) << 10) + (next - 0xDC00);
        i += 2;
        continue;
      }
    }
    runes[outIdx++] = cu;
    i++;
  }
  offsets[count] = len;
  return (runes, offsets);
}

/// Pre-charges [chargeSteps] for the UTF-16 code-unit length of the slice
/// `[startRune, endRune)` in [input] and appends it to [buf].
void _writeMeteredInputSlice(
  StringBuffer buf,
  String input,
  Int32List utf16Offsets,
  int startRune,
  int endRune,
  void Function(int steps) chargeSteps,
) {
  if (endRune <= startRune) {
    return;
  }
  final uStart = utf16Offsets[startRune];
  final uEnd = utf16Offsets[endRune];
  final len = uEnd - uStart;
  if (len > 0) {
    chargeSteps(len);
    buf.write(input.substring(uStart, uEnd));
  }
}

/// Pre-charges [chargeSteps] for `text.length` UTF-16 code units and appends
/// [text] verbatim to [buf].
void _writeMeteredLiteral(
  StringBuffer buf,
  String text,
  void Function(int steps) chargeSteps,
) {
  if (text.isNotEmpty) {
    chargeSteps(text.length);
    buf.write(text);
  }
}

/// Replaces all non-overlapping occurrences of [needle] in [input] verbatim
/// with [replacement] using Knuth-Morris-Pratt failure table [lps] (`'q'`
/// literal mode without `'i'`).
String _replaceLiteralExactKmp(
  String input,
  Int32List inputRunes,
  Int32List utf16Offsets,
  Int32List needle,
  Int32List lps,
  String replacement,
  void Function(int steps) chargeSteps,
) {
  final n = inputRunes.length;
  final m = needle.length;
  if (n < m) {
    chargeSteps(1 + input.length);
    return input;
  }
  final buf = StringBuffer();
  var cursor = 0;
  var i = 0;
  var j = 0;
  while (i < n) {
    chargeSteps(1);
    if (inputRunes[i] == needle[j]) {
      i++;
      j++;
      if (j == m) {
        final matchStart = i - m;
        _writeMeteredInputSlice(
          buf,
          input,
          utf16Offsets,
          cursor,
          matchStart,
          chargeSteps,
        );
        _writeMeteredLiteral(buf, replacement, chargeSteps);
        cursor = i;
        j = 0;
      }
    } else if (j != 0) {
      j = lps[j - 1];
    } else {
      i++;
    }
  }
  if (cursor == 0) {
    chargeSteps(input.length);
    return input;
  }
  _writeMeteredInputSlice(buf, input, utf16Offsets, cursor, n, chargeSteps);
  return buf.toString();
}

/// Replaces all non-overlapping occurrences of [preds] in [input] verbatim with
/// [replacement] under XPath 3.1 `case-variant` rules (`'qi'` mode).
String _replaceLiteralIgnoreCase(
  String input,
  Int32List inputRunes,
  Int32List utf16Offsets,
  List<_SingleCharPredicate> preds,
  String replacement,
  void Function(int steps) chargeSteps,
) {
  final n = inputRunes.length;
  final m = preds.length;
  if (n < m) {
    chargeSteps(1 + input.length);
    return input;
  }
  final buf = StringBuffer();
  var cursor = 0;
  var pos = 0;
  while (pos <= n - m) {
    var matched = true;
    for (var k = 0; k < m; k++) {
      chargeSteps(1);
      if (!preds[k].matches(inputRunes[pos + k])) {
        matched = false;
        break;
      }
    }
    if (matched) {
      _writeMeteredInputSlice(
        buf,
        input,
        utf16Offsets,
        cursor,
        pos,
        chargeSteps,
      );
      _writeMeteredLiteral(buf, replacement, chargeSteps);
      pos += m;
      cursor = pos;
    } else {
      pos++;
    }
  }
  if (cursor == 0) {
    chargeSteps(input.length);
    return input;
  }
  _writeMeteredInputSlice(buf, input, utf16Offsets, cursor, n, chargeSteps);
  return buf.toString();
}

/// Segment of a parsed XPath 3.1 §5.6.3 `$replacement` template.
sealed class _ReplacementSegment {
  const _ReplacementSegment();
}

/// Verbatim literal text segment within a parsed `$replacement` template.
final class _LiteralReplacementSegment extends _ReplacementSegment {
  const _LiteralReplacementSegment(this.text);

  /// Unescaped literal text written directly to the output buffer.
  final String text;
}

/// Capturing-group reference (`$0`..`$N`) within a parsed `$replacement`
/// template.
final class _GroupReplacementSegment extends _ReplacementSegment {
  const _GroupReplacementSegment(this.groupIndex);

  /// 0-based group number (`0` for the whole match, `1..N` for numbered
  /// capturing groups).
  final int groupIndex;
}

/// Parses [replacement] according to W3C XPath 3.1 §5.6.3, returning
/// `(segments, maxReferencedGroup)` or `null` on `FORX0004`.
///
/// Escapes `\\` and `\$` emit literal `\` and `$`; `$N` consumes the longest
/// digit prefix `<= max(9, patternCaptureCount)` and drops out-of-range group
/// references (`N > patternCaptureCount`) as empty strings per XPath 3.1.
(List<_ReplacementSegment>, int)? _parseReplacementTemplate(
  String replacement,
  int patternCaptureCount,
) {
  final segments = <_ReplacementSegment>[];
  final litBuf = StringBuffer();
  var maxRefGroup = 0;
  final maxGroupBound = patternCaptureCount > 9 ? patternCaptureCount : 9;

  void flushLiteral() {
    if (litBuf.isNotEmpty) {
      segments.add(_LiteralReplacementSegment(litBuf.toString()));
      litBuf.clear();
    }
  }

  var i = 0;
  final len = replacement.length;
  while (i < len) {
    final cu = replacement.codeUnitAt(i);
    if (cu == 0x5C /* '\' */ ) {
      if (i + 1 >= len) {
        return null;
      }
      final next = replacement.codeUnitAt(i + 1);
      if (next != 0x5C /* '\' */ && next != 0x24 /* '$' */ ) {
        return null;
      }
      litBuf.writeCharCode(next);
      i += 2;
      continue;
    }
    if (cu == 0x24 /* '$' */ ) {
      if (i + 1 >= len) {
        return null;
      }
      final d0Cu = replacement.codeUnitAt(i + 1);
      if (d0Cu < 0x30 || d0Cu > 0x39) {
        return null;
      }
      flushLiteral();
      var acc = d0Cu - 0x30;
      var cursor = i + 2;
      while (cursor < len) {
        final nextCu = replacement.codeUnitAt(cursor);
        if (nextCu < 0x30 || nextCu > 0x39) {
          break;
        }
        final candidate = acc * 10 + (nextCu - 0x30);
        if (candidate > maxGroupBound) {
          break;
        }
        acc = candidate;
        cursor++;
      }
      if (acc <= patternCaptureCount) {
        segments.add(_GroupReplacementSegment(acc));
        if (acc > maxRefGroup) {
          maxRefGroup = acc;
        }
      }
      i = cursor;
      continue;
    }
    litBuf.writeCharCode(cu);
    i++;
  }
  flushLiteral();
  return (segments, maxRefGroup);
}

/// Active PikeVM execution thread parked at a rune-consuming NFA state with its
/// captured `[start, end)` register snapshot.
final class _PikeThread {
  const _PikeThread(this.stateId, this.regs);

  /// Index of the [_ConsumeNfaState] waiting on the next input code point.
  final int stateId;

  /// Snapshot of `[start_0, end_0, ..., start_k, end_k]` rune offsets (`-1`
  /// when a group has not participated on this thread's path).
  final Int32List regs;
}

/// Linear-time PikeVM simulator tracking leftmost-first match spans and
/// demand-sized capturing group registers.
///
/// Allocates registers only for `min(patternCaptureCount, maxReferencedGroup)`
/// groups so replacement templates without `$1`..`$N` references pay only for
/// the whole-match span (`group 0`) in `O(|states| * |input| * max(1,
/// trackedGroups))` worst-case time.
final class _PikeVmExecutor {
  const _PikeVmExecutor(
    this._states,
    this._startId, {
    required this.patternCaptureCount,
  });

  /// Immutable NFA state table including [_SaveNfaState] capture boundaries.
  final List<_NfaState> _states;

  /// Entry state index wrapping group `0` (`slot 0`).
  final int _startId;

  /// Total 1-based capturing `(...)` groups present in the compiled pattern.
  final int patternCaptureCount;

  /// Sentinel value on the iterative epsilon-closure stack signaling that the
  /// most recent register write on `undoSlots`/`undoValues` must be restored on
  /// backtrack across epsilon branches.
  static const int _kUndoMarker = -1;

  /// Substitutes all non-overlapping leftmost-first matches in [input] using
  /// parsed replacement [segments], metering automaton transitions and output
  /// UTF-16 code units via [chargeSteps].
  String replaceAll(
    String input,
    Int32List inputRunes,
    Int32List utf16Offsets,
    List<_ReplacementSegment> segments, {
    required int maxReferencedGroup,
    required void Function(int steps) chargeSteps,
  }) {
    final n = inputRunes.length;
    final trackedGroups = maxReferencedGroup < patternCaptureCount
        ? maxReferencedGroup
        : patternCaptureCount;
    final numSlots = 2 * (trackedGroups + 1);
    final stepWeight = trackedGroups > 1 ? trackedGroups : 1;

    final stateCount = _states.length;
    final visited = Int32List(stateCount);
    var generation = 0;

    final workingRegs = Int32List(numSlots);
    final epsStack = <int>[];
    final undoSlots = <int>[];
    final undoValues = <int>[];

    final activeThreads = <_PikeThread>[];
    final nextThreads = <_PikeThread>[];

    final buf = StringBuffer();
    var cursor = 0;
    var searchStart = 0;
    var matchedAny = false;

    while (searchStart < n) {
      Int32List? bestMatch;
      nextThreads.clear();

      bool expandEpsilon(int seedState, int pos) {
        epsStack.add(seedState);
        while (epsStack.isNotEmpty) {
          final sid = epsStack.removeLast();
          if (sid == _kUndoMarker) {
            final slot = undoSlots.removeLast();
            workingRegs[slot] = undoValues.removeLast();
            continue;
          }
          if (visited[sid] == generation) {
            continue;
          }
          visited[sid] = generation;
          chargeSteps(1);
          final st = _states[sid];
          switch (st) {
            case _AcceptNfaState():
              bestMatch = Int32List.fromList(workingRegs);
              while (undoSlots.isNotEmpty) {
                final slot = undoSlots.removeLast();
                workingRegs[slot] = undoValues.removeLast();
              }
              epsStack.clear();
              return true;
            case _JumpNfaState(:final out):
              epsStack.add(out);
            case _SplitNfaState(:final out1, :final out2):
              epsStack
                ..add(out2)
                ..add(out1);
            case _SaveNfaState(:final slot, :final out):
              if (slot < numSlots) {
                undoSlots.add(slot);
                undoValues.add(workingRegs[slot]);
                workingRegs[slot] = pos;
                epsStack
                  ..add(_kUndoMarker)
                  ..add(out);
              } else {
                epsStack.add(out);
              }
            case _AnchorStartNfaState(:final out, :final multiline):
              if (pos == 0 ||
                  (multiline && pos > 0 && inputRunes[pos - 1] == 0x0A)) {
                epsStack.add(out);
              }
            case _AnchorEndNfaState(:final out, :final multiline):
              if (pos == n ||
                  (multiline && pos < n && inputRunes[pos] == 0x0A)) {
                epsStack.add(out);
              }
            case _ConsumeNfaState():
              activeThreads.add(
                _PikeThread(sid, Int32List.fromList(workingRegs)),
              );
          }
        }
        return false;
      }

      for (var pos = searchStart; pos <= n; pos++) {
        generation++;
        activeThreads.clear();
        var cutOff = false;

        for (var i = 0; i < nextThreads.length; i++) {
          final t = nextThreads[i];
          workingRegs.setRange(0, numSlots, t.regs);
          if (expandEpsilon(t.stateId, pos)) {
            cutOff = true;
            break;
          }
        }
        nextThreads.clear();

        if (!cutOff && bestMatch == null && pos < n) {
          workingRegs.fillRange(0, numSlots, -1);
          expandEpsilon(_startId, pos);
        }

        if (activeThreads.isNotEmpty) {
          chargeSteps(activeThreads.length * stepWeight);
        }

        if (bestMatch != null && activeThreads.isEmpty) {
          break;
        }
        if (pos == n) {
          break;
        }

        final cp = inputRunes[pos];
        for (var i = 0; i < activeThreads.length; i++) {
          chargeSteps(1);
          final t = activeThreads[i];
          final st = _states[t.stateId] as _ConsumeNfaState;
          if (st.predicate.matches(cp)) {
            nextThreads.add(_PikeThread(st.out, t.regs));
          }
        }
      }

      final winner = bestMatch;
      if (winner == null) {
        break;
      }

      matchedAny = true;
      final mStart = winner[0];
      final mEnd = winner[1];
      _writeMeteredInputSlice(
        buf,
        input,
        utf16Offsets,
        cursor,
        mStart,
        chargeSteps,
      );
      for (var s = 0; s < segments.length; s++) {
        final seg = segments[s];
        switch (seg) {
          case _LiteralReplacementSegment(:final text):
            _writeMeteredLiteral(buf, text, chargeSteps);
          case _GroupReplacementSegment(:final groupIndex):
            final gStart = winner[2 * groupIndex];
            final gEnd = winner[2 * groupIndex + 1];
            if (gStart >= 0 && gEnd > gStart) {
              _writeMeteredInputSlice(
                buf,
                input,
                utf16Offsets,
                gStart,
                gEnd,
                chargeSteps,
              );
            }
        }
      }
      cursor = mEnd;
      searchStart = mEnd;
    }

    if (!matchedAny) {
      chargeSteps(input.length);
      return input;
    }
    _writeMeteredInputSlice(buf, input, utf16Offsets, cursor, n, chargeSteps);
    return buf.toString();
  }
}

/// Normalized Unicode Character Database `Blocks.txt` interval table backing
/// XSD 1.1 `\p{Is<BlockName>}` / `\P{Is<BlockName>}` escapes.
///
/// Keys strip spaces and underscores while preserving ASCII hyphens per XSD 1.1
/// Part 2 §G.4.2.3 production `[96]`, and include XSD 1.0/1.1 compatibility
/// aliases (`Greek`, `CombiningMarksforSymbols`, and 3-interval `PrivateUse`).
const Map<String, List<int>> _kXsdUnicodeBlocks = <String, List<int>>{
  'Adlam': <int>[0x1E900, 0x1E95F],
  'AegeanNumbers': <int>[0x10100, 0x1013F],
  'Ahom': <int>[0x11700, 0x1174F],
  'AlchemicalSymbols': <int>[0x1F700, 0x1F77F],
  'AlphabeticPresentationForms': <int>[0xFB00, 0xFB4F],
  'AnatolianHieroglyphs': <int>[0x14400, 0x1467F],
  'AncientGreekMusicalNotation': <int>[0x1D200, 0x1D24F],
  'AncientGreekNumbers': <int>[0x10140, 0x1018F],
  'AncientSymbols': <int>[0x10190, 0x101CF],
  'Arabic': <int>[0x600, 0x6FF],
  'ArabicExtended-A': <int>[0x8A0, 0x8FF],
  'ArabicExtended-B': <int>[0x870, 0x89F],
  'ArabicExtended-C': <int>[0x10EC0, 0x10EFF],
  'ArabicMathematicalAlphabeticSymbols': <int>[0x1EE00, 0x1EEFF],
  'ArabicPresentationForms-A': <int>[0xFB50, 0xFDFF],
  'ArabicPresentationForms-B': <int>[0xFE70, 0xFEFF],
  'ArabicSupplement': <int>[0x750, 0x77F],
  'Armenian': <int>[0x530, 0x58F],
  'Arrows': <int>[0x2190, 0x21FF],
  'Avestan': <int>[0x10B00, 0x10B3F],
  'Balinese': <int>[0x1B00, 0x1B7F],
  'Bamum': <int>[0xA6A0, 0xA6FF],
  'BamumSupplement': <int>[0x16800, 0x16A3F],
  'BasicLatin': <int>[0x0, 0x7F],
  'BassaVah': <int>[0x16AD0, 0x16AFF],
  'Batak': <int>[0x1BC0, 0x1BFF],
  'Bengali': <int>[0x980, 0x9FF],
  'Bhaiksuki': <int>[0x11C00, 0x11C6F],
  'BlockElements': <int>[0x2580, 0x259F],
  'Bopomofo': <int>[0x3100, 0x312F],
  'BopomofoExtended': <int>[0x31A0, 0x31BF],
  'BoxDrawing': <int>[0x2500, 0x257F],
  'Brahmi': <int>[0x11000, 0x1107F],
  'BraillePatterns': <int>[0x2800, 0x28FF],
  'Buginese': <int>[0x1A00, 0x1A1F],
  'Buhid': <int>[0x1740, 0x175F],
  'ByzantineMusicalSymbols': <int>[0x1D000, 0x1D0FF],
  'CJKCompatibility': <int>[0x3300, 0x33FF],
  'CJKCompatibilityForms': <int>[0xFE30, 0xFE4F],
  'CJKCompatibilityIdeographs': <int>[0xF900, 0xFAFF],
  'CJKCompatibilityIdeographsSupplement': <int>[0x2F800, 0x2FA1F],
  'CJKRadicalsSupplement': <int>[0x2E80, 0x2EFF],
  'CJKStrokes': <int>[0x31C0, 0x31EF],
  'CJKSymbolsandPunctuation': <int>[0x3000, 0x303F],
  'CJKUnifiedIdeographs': <int>[0x4E00, 0x9FFF],
  'CJKUnifiedIdeographsExtensionA': <int>[0x3400, 0x4DBF],
  'CJKUnifiedIdeographsExtensionB': <int>[0x20000, 0x2A6DF],
  'CJKUnifiedIdeographsExtensionC': <int>[0x2A700, 0x2B73F],
  'CJKUnifiedIdeographsExtensionD': <int>[0x2B740, 0x2B81F],
  'CJKUnifiedIdeographsExtensionE': <int>[0x2B820, 0x2CEAF],
  'CJKUnifiedIdeographsExtensionF': <int>[0x2CEB0, 0x2EBEF],
  'CJKUnifiedIdeographsExtensionG': <int>[0x30000, 0x3134F],
  'CJKUnifiedIdeographsExtensionH': <int>[0x31350, 0x323AF],
  'Carian': <int>[0x102A0, 0x102DF],
  'CaucasianAlbanian': <int>[0x10530, 0x1056F],
  'Chakma': <int>[0x11100, 0x1114F],
  'Cham': <int>[0xAA00, 0xAA5F],
  'Cherokee': <int>[0x13A0, 0x13FF],
  'CherokeeSupplement': <int>[0xAB70, 0xABBF],
  'ChessSymbols': <int>[0x1FA00, 0x1FA6F],
  'Chorasmian': <int>[0x10FB0, 0x10FDF],
  'CombiningDiacriticalMarks': <int>[0x300, 0x36F],
  'CombiningDiacriticalMarksExtended': <int>[0x1AB0, 0x1AFF],
  'CombiningDiacriticalMarksSupplement': <int>[0x1DC0, 0x1DFF],
  'CombiningDiacriticalMarksforSymbols': <int>[0x20D0, 0x20FF],
  'CombiningHalfMarks': <int>[0xFE20, 0xFE2F],
  'CombiningMarksforSymbols': <int>[0x20D0, 0x20FF],
  'CommonIndicNumberForms': <int>[0xA830, 0xA83F],
  'ControlPictures': <int>[0x2400, 0x243F],
  'Coptic': <int>[0x2C80, 0x2CFF],
  'CopticEpactNumbers': <int>[0x102E0, 0x102FF],
  'CountingRodNumerals': <int>[0x1D360, 0x1D37F],
  'Cuneiform': <int>[0x12000, 0x123FF],
  'CuneiformNumbersandPunctuation': <int>[0x12400, 0x1247F],
  'CurrencySymbols': <int>[0x20A0, 0x20CF],
  'CypriotSyllabary': <int>[0x10800, 0x1083F],
  'Cypro-Minoan': <int>[0x12F90, 0x12FFF],
  'Cyrillic': <int>[0x400, 0x4FF],
  'CyrillicExtended-A': <int>[0x2DE0, 0x2DFF],
  'CyrillicExtended-B': <int>[0xA640, 0xA69F],
  'CyrillicExtended-C': <int>[0x1C80, 0x1C8F],
  'CyrillicExtended-D': <int>[0x1E030, 0x1E08F],
  'CyrillicSupplement': <int>[0x500, 0x52F],
  'Deseret': <int>[0x10400, 0x1044F],
  'Devanagari': <int>[0x900, 0x97F],
  'DevanagariExtended': <int>[0xA8E0, 0xA8FF],
  'DevanagariExtended-A': <int>[0x11B00, 0x11B5F],
  'Dingbats': <int>[0x2700, 0x27BF],
  'DivesAkuru': <int>[0x11900, 0x1195F],
  'Dogra': <int>[0x11800, 0x1184F],
  'DominoTiles': <int>[0x1F030, 0x1F09F],
  'Duployan': <int>[0x1BC00, 0x1BC9F],
  'EarlyDynasticCuneiform': <int>[0x12480, 0x1254F],
  'EgyptianHieroglyphFormatControls': <int>[0x13430, 0x1345F],
  'EgyptianHieroglyphs': <int>[0x13000, 0x1342F],
  'Elbasan': <int>[0x10500, 0x1052F],
  'Elymaic': <int>[0x10FE0, 0x10FFF],
  'Emoticons': <int>[0x1F600, 0x1F64F],
  'EnclosedAlphanumericSupplement': <int>[0x1F100, 0x1F1FF],
  'EnclosedAlphanumerics': <int>[0x2460, 0x24FF],
  'EnclosedCJKLettersandMonths': <int>[0x3200, 0x32FF],
  'EnclosedIdeographicSupplement': <int>[0x1F200, 0x1F2FF],
  'Ethiopic': <int>[0x1200, 0x137F],
  'EthiopicExtended': <int>[0x2D80, 0x2DDF],
  'EthiopicExtended-A': <int>[0xAB00, 0xAB2F],
  'EthiopicExtended-B': <int>[0x1E7E0, 0x1E7FF],
  'EthiopicSupplement': <int>[0x1380, 0x139F],
  'GeneralPunctuation': <int>[0x2000, 0x206F],
  'GeometricShapes': <int>[0x25A0, 0x25FF],
  'GeometricShapesExtended': <int>[0x1F780, 0x1F7FF],
  'Georgian': <int>[0x10A0, 0x10FF],
  'GeorgianExtended': <int>[0x1C90, 0x1CBF],
  'GeorgianSupplement': <int>[0x2D00, 0x2D2F],
  'Glagolitic': <int>[0x2C00, 0x2C5F],
  'GlagoliticSupplement': <int>[0x1E000, 0x1E02F],
  'Gothic': <int>[0x10330, 0x1034F],
  'Grantha': <int>[0x11300, 0x1137F],
  'Greek': <int>[0x370, 0x3FF],
  'GreekExtended': <int>[0x1F00, 0x1FFF],
  'GreekandCoptic': <int>[0x370, 0x3FF],
  'Gujarati': <int>[0xA80, 0xAFF],
  'GunjalaGondi': <int>[0x11D60, 0x11DAF],
  'Gurmukhi': <int>[0xA00, 0xA7F],
  'HalfwidthandFullwidthForms': <int>[0xFF00, 0xFFEF],
  'HangulCompatibilityJamo': <int>[0x3130, 0x318F],
  'HangulJamo': <int>[0x1100, 0x11FF],
  'HangulJamoExtended-A': <int>[0xA960, 0xA97F],
  'HangulJamoExtended-B': <int>[0xD7B0, 0xD7FF],
  'HangulSyllables': <int>[0xAC00, 0xD7AF],
  'HanifiRohingya': <int>[0x10D00, 0x10D3F],
  'Hanunoo': <int>[0x1720, 0x173F],
  'Hatran': <int>[0x108E0, 0x108FF],
  'Hebrew': <int>[0x590, 0x5FF],
  'HighPrivateUseSurrogates': <int>[0xDB80, 0xDBFF],
  'HighSurrogates': <int>[0xD800, 0xDB7F],
  'Hiragana': <int>[0x3040, 0x309F],
  'IPAExtensions': <int>[0x250, 0x2AF],
  'IdeographicDescriptionCharacters': <int>[0x2FF0, 0x2FFF],
  'IdeographicSymbolsandPunctuation': <int>[0x16FE0, 0x16FFF],
  'ImperialAramaic': <int>[0x10840, 0x1085F],
  'IndicSiyaqNumbers': <int>[0x1EC70, 0x1ECBF],
  'InscriptionalPahlavi': <int>[0x10B60, 0x10B7F],
  'InscriptionalParthian': <int>[0x10B40, 0x10B5F],
  'Javanese': <int>[0xA980, 0xA9DF],
  'Kaithi': <int>[0x11080, 0x110CF],
  'KaktovikNumerals': <int>[0x1D2C0, 0x1D2DF],
  'KanaExtended-A': <int>[0x1B100, 0x1B12F],
  'KanaExtended-B': <int>[0x1AFF0, 0x1AFFF],
  'KanaSupplement': <int>[0x1B000, 0x1B0FF],
  'Kanbun': <int>[0x3190, 0x319F],
  'KangxiRadicals': <int>[0x2F00, 0x2FDF],
  'Kannada': <int>[0xC80, 0xCFF],
  'Katakana': <int>[0x30A0, 0x30FF],
  'KatakanaPhoneticExtensions': <int>[0x31F0, 0x31FF],
  'Kawi': <int>[0x11F00, 0x11F5F],
  'KayahLi': <int>[0xA900, 0xA92F],
  'Kharoshthi': <int>[0x10A00, 0x10A5F],
  'KhitanSmallScript': <int>[0x18B00, 0x18CFF],
  'Khmer': <int>[0x1780, 0x17FF],
  'KhmerSymbols': <int>[0x19E0, 0x19FF],
  'Khojki': <int>[0x11200, 0x1124F],
  'Khudawadi': <int>[0x112B0, 0x112FF],
  'Lao': <int>[0xE80, 0xEFF],
  'Latin-1Supplement': <int>[0x80, 0xFF],
  'LatinExtended-A': <int>[0x100, 0x17F],
  'LatinExtended-B': <int>[0x180, 0x24F],
  'LatinExtended-C': <int>[0x2C60, 0x2C7F],
  'LatinExtended-D': <int>[0xA720, 0xA7FF],
  'LatinExtended-E': <int>[0xAB30, 0xAB6F],
  'LatinExtended-F': <int>[0x10780, 0x107BF],
  'LatinExtended-G': <int>[0x1DF00, 0x1DFFF],
  'LatinExtendedAdditional': <int>[0x1E00, 0x1EFF],
  'Lepcha': <int>[0x1C00, 0x1C4F],
  'LetterlikeSymbols': <int>[0x2100, 0x214F],
  'Limbu': <int>[0x1900, 0x194F],
  'LinearA': <int>[0x10600, 0x1077F],
  'LinearBIdeograms': <int>[0x10080, 0x100FF],
  'LinearBSyllabary': <int>[0x10000, 0x1007F],
  'Lisu': <int>[0xA4D0, 0xA4FF],
  'LisuSupplement': <int>[0x11FB0, 0x11FBF],
  'LowSurrogates': <int>[0xDC00, 0xDFFF],
  'Lycian': <int>[0x10280, 0x1029F],
  'Lydian': <int>[0x10920, 0x1093F],
  'Mahajani': <int>[0x11150, 0x1117F],
  'MahjongTiles': <int>[0x1F000, 0x1F02F],
  'Makasar': <int>[0x11EE0, 0x11EFF],
  'Malayalam': <int>[0xD00, 0xD7F],
  'Mandaic': <int>[0x840, 0x85F],
  'Manichaean': <int>[0x10AC0, 0x10AFF],
  'Marchen': <int>[0x11C70, 0x11CBF],
  'MasaramGondi': <int>[0x11D00, 0x11D5F],
  'MathematicalAlphanumericSymbols': <int>[0x1D400, 0x1D7FF],
  'MathematicalOperators': <int>[0x2200, 0x22FF],
  'MayanNumerals': <int>[0x1D2E0, 0x1D2FF],
  'Medefaidrin': <int>[0x16E40, 0x16E9F],
  'MeeteiMayek': <int>[0xABC0, 0xABFF],
  'MeeteiMayekExtensions': <int>[0xAAE0, 0xAAFF],
  'MendeKikakui': <int>[0x1E800, 0x1E8DF],
  'MeroiticCursive': <int>[0x109A0, 0x109FF],
  'MeroiticHieroglyphs': <int>[0x10980, 0x1099F],
  'Miao': <int>[0x16F00, 0x16F9F],
  'MiscellaneousMathematicalSymbols-A': <int>[0x27C0, 0x27EF],
  'MiscellaneousMathematicalSymbols-B': <int>[0x2980, 0x29FF],
  'MiscellaneousSymbols': <int>[0x2600, 0x26FF],
  'MiscellaneousSymbolsandArrows': <int>[0x2B00, 0x2BFF],
  'MiscellaneousSymbolsandPictographs': <int>[0x1F300, 0x1F5FF],
  'MiscellaneousTechnical': <int>[0x2300, 0x23FF],
  'Modi': <int>[0x11600, 0x1165F],
  'ModifierToneLetters': <int>[0xA700, 0xA71F],
  'Mongolian': <int>[0x1800, 0x18AF],
  'MongolianSupplement': <int>[0x11660, 0x1167F],
  'Mro': <int>[0x16A40, 0x16A6F],
  'Multani': <int>[0x11280, 0x112AF],
  'MusicalSymbols': <int>[0x1D100, 0x1D1FF],
  'Myanmar': <int>[0x1000, 0x109F],
  'MyanmarExtended-A': <int>[0xAA60, 0xAA7F],
  'MyanmarExtended-B': <int>[0xA9E0, 0xA9FF],
  'NKo': <int>[0x7C0, 0x7FF],
  'Nabataean': <int>[0x10880, 0x108AF],
  'NagMundari': <int>[0x1E4D0, 0x1E4FF],
  'Nandinagari': <int>[0x119A0, 0x119FF],
  'NewTaiLue': <int>[0x1980, 0x19DF],
  'Newa': <int>[0x11400, 0x1147F],
  'NumberForms': <int>[0x2150, 0x218F],
  'Nushu': <int>[0x1B170, 0x1B2FF],
  'NyiakengPuachueHmong': <int>[0x1E100, 0x1E14F],
  'Ogham': <int>[0x1680, 0x169F],
  'OlChiki': <int>[0x1C50, 0x1C7F],
  'OldHungarian': <int>[0x10C80, 0x10CFF],
  'OldItalic': <int>[0x10300, 0x1032F],
  'OldNorthArabian': <int>[0x10A80, 0x10A9F],
  'OldPermic': <int>[0x10350, 0x1037F],
  'OldPersian': <int>[0x103A0, 0x103DF],
  'OldSogdian': <int>[0x10F00, 0x10F2F],
  'OldSouthArabian': <int>[0x10A60, 0x10A7F],
  'OldTurkic': <int>[0x10C00, 0x10C4F],
  'OldUyghur': <int>[0x10F70, 0x10FAF],
  'OpticalCharacterRecognition': <int>[0x2440, 0x245F],
  'Oriya': <int>[0xB00, 0xB7F],
  'OrnamentalDingbats': <int>[0x1F650, 0x1F67F],
  'Osage': <int>[0x104B0, 0x104FF],
  'Osmanya': <int>[0x10480, 0x104AF],
  'OttomanSiyaqNumbers': <int>[0x1ED00, 0x1ED4F],
  'PahawhHmong': <int>[0x16B00, 0x16B8F],
  'Palmyrene': <int>[0x10860, 0x1087F],
  'PauCinHau': <int>[0x11AC0, 0x11AFF],
  'Phags-pa': <int>[0xA840, 0xA87F],
  'PhaistosDisc': <int>[0x101D0, 0x101FF],
  'Phoenician': <int>[0x10900, 0x1091F],
  'PhoneticExtensions': <int>[0x1D00, 0x1D7F],
  'PhoneticExtensionsSupplement': <int>[0x1D80, 0x1DBF],
  'PlayingCards': <int>[0x1F0A0, 0x1F0FF],
  'PrivateUse': <int>[0xE000, 0xF8FF, 0xF0000, 0xFFFFD, 0x100000, 0x10FFFD],
  'PrivateUseArea': <int>[0xE000, 0xF8FF],
  'PsalterPahlavi': <int>[0x10B80, 0x10BAF],
  'Rejang': <int>[0xA930, 0xA95F],
  'RumiNumeralSymbols': <int>[0x10E60, 0x10E7F],
  'Runic': <int>[0x16A0, 0x16FF],
  'Samaritan': <int>[0x800, 0x83F],
  'Saurashtra': <int>[0xA880, 0xA8DF],
  'Sharada': <int>[0x11180, 0x111DF],
  'Shavian': <int>[0x10450, 0x1047F],
  'ShorthandFormatControls': <int>[0x1BCA0, 0x1BCAF],
  'Siddham': <int>[0x11580, 0x115FF],
  'Sinhala': <int>[0xD80, 0xDFF],
  'SinhalaArchaicNumbers': <int>[0x111E0, 0x111FF],
  'SmallFormVariants': <int>[0xFE50, 0xFE6F],
  'SmallKanaExtension': <int>[0x1B130, 0x1B16F],
  'Sogdian': <int>[0x10F30, 0x10F6F],
  'SoraSompeng': <int>[0x110D0, 0x110FF],
  'Soyombo': <int>[0x11A50, 0x11AAF],
  'SpacingModifierLetters': <int>[0x2B0, 0x2FF],
  'Specials': <int>[0xFFF0, 0xFFFF],
  'Sundanese': <int>[0x1B80, 0x1BBF],
  'SundaneseSupplement': <int>[0x1CC0, 0x1CCF],
  'SuperscriptsandSubscripts': <int>[0x2070, 0x209F],
  'SupplementalArrows-A': <int>[0x27F0, 0x27FF],
  'SupplementalArrows-B': <int>[0x2900, 0x297F],
  'SupplementalArrows-C': <int>[0x1F800, 0x1F8FF],
  'SupplementalMathematicalOperators': <int>[0x2A00, 0x2AFF],
  'SupplementalPunctuation': <int>[0x2E00, 0x2E7F],
  'SupplementalSymbolsandPictographs': <int>[0x1F900, 0x1F9FF],
  'SupplementaryPrivateUseArea-A': <int>[0xF0000, 0xFFFFF],
  'SupplementaryPrivateUseArea-B': <int>[0x100000, 0x10FFFF],
  'SuttonSignWriting': <int>[0x1D800, 0x1DAAF],
  'SylotiNagri': <int>[0xA800, 0xA82F],
  'SymbolsandPictographsExtended-A': <int>[0x1FA70, 0x1FAFF],
  'SymbolsforLegacyComputing': <int>[0x1FB00, 0x1FBFF],
  'Syriac': <int>[0x700, 0x74F],
  'SyriacSupplement': <int>[0x860, 0x86F],
  'Tagalog': <int>[0x1700, 0x171F],
  'Tagbanwa': <int>[0x1760, 0x177F],
  'Tags': <int>[0xE0000, 0xE007F],
  'TaiLe': <int>[0x1950, 0x197F],
  'TaiTham': <int>[0x1A20, 0x1AAF],
  'TaiViet': <int>[0xAA80, 0xAADF],
  'TaiXuanJingSymbols': <int>[0x1D300, 0x1D35F],
  'Takri': <int>[0x11680, 0x116CF],
  'Tamil': <int>[0xB80, 0xBFF],
  'TamilSupplement': <int>[0x11FC0, 0x11FFF],
  'Tangsa': <int>[0x16A70, 0x16ACF],
  'Tangut': <int>[0x17000, 0x187FF],
  'TangutComponents': <int>[0x18800, 0x18AFF],
  'TangutSupplement': <int>[0x18D00, 0x18D7F],
  'Telugu': <int>[0xC00, 0xC7F],
  'Thaana': <int>[0x780, 0x7BF],
  'Thai': <int>[0xE00, 0xE7F],
  'Tibetan': <int>[0xF00, 0xFFF],
  'Tifinagh': <int>[0x2D30, 0x2D7F],
  'Tirhuta': <int>[0x11480, 0x114DF],
  'Toto': <int>[0x1E290, 0x1E2BF],
  'TransportandMapSymbols': <int>[0x1F680, 0x1F6FF],
  'Ugaritic': <int>[0x10380, 0x1039F],
  'UnifiedCanadianAboriginalSyllabics': <int>[0x1400, 0x167F],
  'UnifiedCanadianAboriginalSyllabicsExtended': <int>[0x18B0, 0x18FF],
  'UnifiedCanadianAboriginalSyllabicsExtended-A': <int>[0x11AB0, 0x11ABF],
  'Vai': <int>[0xA500, 0xA63F],
  'VariationSelectors': <int>[0xFE00, 0xFE0F],
  'VariationSelectorsSupplement': <int>[0xE0100, 0xE01EF],
  'VedicExtensions': <int>[0x1CD0, 0x1CFF],
  'VerticalForms': <int>[0xFE10, 0xFE1F],
  'Vithkuqi': <int>[0x10570, 0x105BF],
  'Wancho': <int>[0x1E2C0, 0x1E2FF],
  'WarangCiti': <int>[0x118A0, 0x118FF],
  'Yezidi': <int>[0x10E80, 0x10EBF],
  'YiRadicals': <int>[0xA490, 0xA4CF],
  'YiSyllables': <int>[0xA000, 0xA48F],
  'YijingHexagramSymbols': <int>[0x4DC0, 0x4DFF],
  'ZanabazarSquare': <int>[0x11A00, 0x11A4F],
  'ZnamennyMusicalNotation': <int>[0x1CF00, 0x1CFCF],
};
