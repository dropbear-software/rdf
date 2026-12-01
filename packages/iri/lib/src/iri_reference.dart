import 'components.dart';
import 'diagnostics.dart';
import 'relativizer.dart';
import 'resolver.dart';
import 'uri_interop.dart';
import 'validator.dart';

/// An immutable, validated RFC 3987 Internationalized Resource Identifier
/// reference (`IRI-reference = IRI / irelative-ref` per W3C RDF 1.2 Appendix G).
///
/// Every [IriReference] is either an [Iri] (when a `scheme` component is
/// present) or a [RelativeIriReference] (when no `scheme` component is
/// present). Instances preserve their input [value] verbatim without case,
/// port, path-segment, or Unicode character normalization, and implement exact
/// Unicode code-point equality ([==]) and Unicode code-point ordering
/// ([compareTo]).
sealed class IriReference implements Comparable<IriReference> {
  /// The exact validated IRI or relative IRI reference string.
  final String value;

  IriReference._(this.value);

  /// Validates `input[start..end)` against W3C RDF 1.2 Appendix G
  /// (`IRI-reference = IRI / irelative-ref`) and returns an [Iri] when a
  /// scheme is present or a [RelativeIriReference] otherwise.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] if `input[start..end)` is not a valid IRI
  /// reference.
  ///
  /// Note on JavaScript runtimes (`dart2js` / V8): slicing small substrings out
  /// of multi-megabyte source buffers via non-zero [start]/[end] can retain the
  /// parent buffer in memory if the returned instance is stored in long-lived
  /// collections.
  static IriReference parse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final status = validateIriSlice(
      input,
      start,
      actualEnd,
      requireScheme: false,
    );
    if (status < 0) {
      final slice = (start == 0 && actualEnd == input.length)
          ? input
          : input.substring(start, actualEnd);
      return status == kValidIri
          ? Iri._internal(slice)
          : RelativeIriReference._internal(slice);
    }
    throw buildIriFormatException(input, start, actualEnd, status);
  }

  /// Validates `input[start..end)` and returns an [Iri] or
  /// [RelativeIriReference], or `null` if the slice is not a valid IRI
  /// reference.
  ///
  /// Allocates zero heap objects on invalid input. Throws [RangeError] if
  /// [start] or [end] is outside `0..input.length`.
  static IriReference? tryParse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final status = validateIriSlice(
      input,
      start,
      actualEnd,
      requireScheme: false,
    );
    if (status < 0) {
      final slice = (start == 0 && actualEnd == input.length)
          ? input
          : input.substring(start, actualEnd);
      return status == kValidIri
          ? Iri._internal(slice)
          : RelativeIriReference._internal(slice);
    }
    return null;
  }

  /// Converts a `dart:core` [Uri] into an [IriReference] by validating
  /// `uri.toString()`.
  ///
  /// Throws [FormatException] if `uri.toString()` contains characters outside
  /// W3C RDF 1.2 Appendix G (such as `U+FFFD`).
  static IriReference fromUri(Uri uri) => parse(uri.toString());

  /// Validates [uriString] as an all-ASCII RFC 3986 `URI-reference` and
  /// converts it into an [Iri] or [RelativeIriReference] per RFC 3987
  /// Section 3.2, or returns `null` if [uriString] contains non-ASCII code
  /// units (`>= 0x80`) or invalid RFC 3986 syntax.
  ///
  /// Preserves ASCII `%00..%7F` triplets, `IP-literal` `%25` zone identifiers,
  /// ill-formed UTF-8 bytes, and disallowed characters (`C1`, `Bidi_Control`,
  /// noncharacters, and `iprivate` outside `iquery`) in their `%HH` form while
  /// decoding valid non-ASCII UTF-8 `ucschar` (and `iprivate` in `iquery`)
  /// sequences.
  static IriReference? tryParseUriReference(String uriString) {
    for (var i = 0; i < uriString.length; i++) {
      if (uriString.codeUnitAt(i) >= 0x80) {
        return null;
      }
    }
    final status = validateIriSlice(
      uriString,
      0,
      uriString.length,
      requireScheme: false,
    );
    if (status >= 0) {
      return null;
    }
    final hasScheme = status == kValidIri;
    final converted = convertUriReferenceToIriString(
      uriString,
      hasScheme: hasScheme,
    );
    return hasScheme
        ? Iri._internal(converted)
        : RelativeIriReference._internal(converted);
  }

  /// Validates [asciiPath] as an all-ASCII RFC 3986 path (`*( pchar / "/" )`)
  /// without scheme or authority parsing, and decodes valid shortest-form
  /// `%80..%FF` UTF-8 `ucschar` sequences (excluding `Bidi_Control`) per
  /// RFC 3987 Section 3.2.
  ///
  /// Returns `null` if [asciiPath] contains non-ASCII characters, characters
  /// outside RFC 3986 `pchar` / `'/'` (such as `'?'` or `'#'`), or malformed
  /// `%HH` triplets.
  static String? tryDecodeUriPath(String asciiPath) =>
      decodeAsciiUriPathToIriPath(asciiPath);

  /// The scheme component without trailing `:`, or `null` on a
  /// [RelativeIriReference].
  String? get scheme;

  /// The raw authority slice after `//`, or `null` when `//` is absent.
  ///
  /// Returns `""` when `//` is present with an empty authority (`file:///x`).
  String? get authority => extractAuthority(value, hasScheme: hasScheme);

  /// The raw userinfo slice before `@`, or `null` when `@` is absent in
  /// [authority].
  String? get userInfo => extractUserInfo(value, hasScheme: hasScheme);

  /// The raw host slice, or `null` if and only if [authority] is `null`.
  ///
  /// Retains enclosing `[` and `]` brackets on `IP-literal` hosts (`[::1]`).
  String? get host => extractHost(value, hasScheme: hasScheme);

  /// The raw port digit slice after `:`, or `null` when no port `:` delimiter
  /// is present in [authority].
  ///
  /// Preserves `""` (`http://x:/`), leading zeros (`080`), and arbitrary-length
  /// `*DIGIT` strings verbatim without default-port synthesis.
  String? get port => extractPort(value, hasScheme: hasScheme);

  /// The numeric port value in `0..65535` when [port] is non-empty and fits in
  /// `0..65535`, or `null` otherwise.
  int? get portValue => extractPortValue(value, hasScheme: hasScheme);

  /// The raw, undecoded path slice (`""` when the path is empty).
  String get path => extractPath(value, hasScheme: hasScheme);

  /// The raw query slice after `?`, or `null` when `?` is absent (`""` on
  /// `http://x?`).
  String? get query => extractQuery(value);

  /// The raw fragment slice after `#`, or `null` when `#` is absent (`""` on
  /// `http://example.org/ns#`).
  String? get fragment => extractFragment(value);

  /// Whether this reference has a `scheme` component (`this is Iri`).
  bool get hasScheme => this is Iri;

  /// Whether this reference is a scheme-less [RelativeIriReference].
  bool get isRelative => !hasScheme;

  /// Whether the `//` authority delimiter is present (`authority != null`).
  ///
  /// Unlike `dart:core` `Uri.hasAuthority`, this returns `true` when `//` is
  /// present with an empty authority (such as `file:///path`).
  bool get hasAuthority => hasAuthorityComponent(value, hasScheme: hasScheme);

  /// Whether `@` userinfo delimiter is present in authority (`userInfo != null`).
  bool get hasUserInfo => userInfo != null;

  /// Whether `:` port delimiter is present in authority (`port != null`).
  bool get hasPort => port != null;

  /// Whether `?` query delimiter is present (`query != null`).
  bool get hasQuery => hasQueryComponent(value);

  /// Whether `#` fragment delimiter is present (`fragment != null`).
  bool get hasFragment => hasFragmentComponent(value);

  /// Whether this reference matches RFC 3987 `absolute-IRI`
  /// (`hasScheme && !hasFragment`).
  bool get isAbsoluteIri => hasScheme && !hasFragment;

  /// Converts this IRI reference into an ASCII RFC 3986 URI reference string
  /// per RFC 3987 Section 3.1 Step 2, encoding non-ASCII characters in
  /// `userInfo`, `path`, `query`, and `fragment` as uppercase UTF-8 `%HH`
  /// sequences while preserving ASCII characters and existing `%HH` triplets.
  ///
  /// If an unbracketed `host` contains non-ASCII characters:
  /// - Throws [UnsupportedError] when [hostEncoder] is `null`.
  /// - Invokes `hostEncoder(rawHost)` otherwise and throws [FormatException] if
  ///   the returned host is not a valid ASCII `reg-name`.
  String toUriString({String Function(String regName)? hostEncoder}) =>
      convertIriToUriString(
        value,
        hasScheme: hasScheme,
        hostEncoder: hostEncoder,
      );

  /// Converts this IRI reference into a `dart:core` [Uri].
  ///
  /// Throws [UnsupportedError] when this reference contains a non-ASCII host
  /// without [hostEncoder], an RFC 6874 `%25` IPv6 zone identifier, an
  /// `IPvFuture` host literal, or a non-empty port outside `0..65535`.
  /// Throws [FormatException] if [hostEncoder] returns an invalid ASCII
  /// `reg-name`.
  Uri toUri({String Function(String regName)? hostEncoder}) =>
      convertIriToDartUri(
        value,
        hasScheme: hasScheme,
        hostEncoder: hostEncoder,
      );

  /// Orders IRI references by Unicode scalar value (code-point order) rather
  /// than UTF-16 code-unit order, sorting BMP `U+E000..U+FFEF` before
  /// supplementary planes `U+10000..U+10FFFD`.
  @override
  int compareTo(IriReference other) {
    final a = value;
    final b = other.value;
    if (identical(a, b)) {
      return 0;
    }
    final minLen = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < minLen; i++) {
      var ca = a.codeUnitAt(i);
      var cb = b.codeUnitAt(i);
      if (ca == cb) {
        continue;
      }
      if (ca >= 0xD800 || cb >= 0xD800) {
        if (ca >= 0xD800) {
          ca += ca <= 0xDFFF ? 0x2000 : -0x0800;
        }
        if (cb >= 0xD800) {
          cb += cb <= 0xDFFF ? 0x2000 : -0x0800;
        }
      }
      return ca < cb ? -1 : 1;
    }
    return a.length.compareTo(b.length);
  }

  /// Two [IriReference] instances are equal if and only if their [value]
  /// strings contain the exact same sequence of Unicode code points (RFC 3987
  /// Section 5.3.1 Simple String Comparison).
  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is IriReference && value == other.value);

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// An immutable, validated RFC 3987 Internationalized Resource Identifier
/// (`IRI`) with a guaranteed non-empty [scheme], valid in a W3C RDF 1.1 or 1.2
/// abstract graph.
final class Iri extends IriReference {
  Iri._internal(super.value) : super._();

  /// Validates `input[start..end)` against W3C RDF 1.2 Appendix G (`IRI`,
  /// requiring a `scheme`).
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] if `input[start..end)` is empty, lacks a scheme,
  /// or violates IRI grammar rules.
  static Iri parse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final status = validateIriSlice(
      input,
      start,
      actualEnd,
      requireScheme: true,
    );
    if (status == kValidIri) {
      final slice = (start == 0 && actualEnd == input.length)
          ? input
          : input.substring(start, actualEnd);
      return Iri._internal(slice);
    }
    throw buildIriFormatException(input, start, actualEnd, status);
  }

  /// Validates `input[start..end)` as a schemed [Iri], returning `null` on
  /// invalid or scheme-less input with zero heap allocations.
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  static Iri? tryParse(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final status = validateIriSlice(
      input,
      start,
      actualEnd,
      requireScheme: true,
    );
    if (status == kValidIri) {
      final slice = (start == 0 && actualEnd == input.length)
          ? input
          : input.substring(start, actualEnd);
      return Iri._internal(slice);
    }
    return null;
  }

  /// Converts a scheme-qualified `dart:core` [Uri] into a validated [Iri].
  ///
  /// Throws [FormatException] if `uri` has no scheme or contains characters
  /// outside W3C RDF 1.2 Appendix G (such as `U+FFFD`).
  static Iri fromUri(Uri uri) => parse(uri.toString());

  /// Validates [uriString] as an all-ASCII schemed RFC 3986 `URI` and converts
  /// it into an [Iri] per RFC 3987 Section 3.2, or returns `null` if
  /// [uriString] contains non-ASCII code units (`>= 0x80`), lacks a scheme, or
  /// violates RFC 3986 syntax.
  static Iri? tryParseUri(String uriString) {
    for (var i = 0; i < uriString.length; i++) {
      if (uriString.codeUnitAt(i) >= 0x80) {
        return null;
      }
    }
    final status = validateIriSlice(
      uriString,
      0,
      uriString.length,
      requireScheme: true,
    );
    if (status != kValidIri) {
      return null;
    }
    final converted = convertUriReferenceToIriString(
      uriString,
      hasScheme: true,
    );
    return Iri._internal(converted);
  }

  @override
  String get scheme => extractScheme(value);

  /// Resolves [reference] against this base [Iri] per RFC 3986 Section 5.2 and
  /// Section 5.3 (preserving case and Unicode characters verbatim and applying
  /// the RFC 3986 Section 3.3 `/.` path-recomposition guard).
  Iri resolve(IriReference reference) {
    final resolved = resolveValidatedComponents(
      value,
      reference.value,
      refHasScheme: reference is Iri,
    );
    if (resolved == null) {
      return reference as Iri;
    }
    return Iri._internal(resolved);
  }

  /// Validates `input[start..end)` as an IRI reference and resolves it against
  /// this base [Iri] without allocating an intermediate [RelativeIriReference].
  ///
  /// Throws [RangeError] if [start] or [end] is outside `0..input.length`.
  /// Throws [FormatException] if `input[start..end)` is not a valid IRI
  /// reference.
  Iri resolveString(String input, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, input.length);
    final resolved = resolveStringSlice(value, input, start, actualEnd);
    return Iri._internal(resolved);
  }

  /// Computes a conservative same-or-child directory [RelativeIriReference] for
  /// [target] against this base [Iri] (following Apache Jena's `IRIx.relativize`
  /// model), or returns `null` when conservative shortening does not apply.
  ///
  /// Every non-null result satisfies `resolve(result) == target`.
  RelativeIriReference? tryRelativize(Iri target) {
    final rel = tryRelativizeStrings(value, target.value);
    return rel != null ? RelativeIriReference._internal(rel) : null;
  }
}

/// An immutable, validated scheme-less relative IRI reference (`irelative-ref`
/// per RFC 3987 Section 2.2 / W3C RDF 1.2 Appendix G).
///
/// Instances are obtained via [IriReference.parse], [IriReference.tryParse],
/// [IriReference.fromUri] (when no scheme is present), or [Iri.tryRelativize].
final class RelativeIriReference extends IriReference {
  RelativeIriReference._internal(super.value) : super._();

  @override
  Null get scheme => null;
}
