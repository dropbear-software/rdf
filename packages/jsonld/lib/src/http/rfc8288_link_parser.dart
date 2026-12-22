/// Stateful IETF RFC 8288 Section 3 `#link-value` HTTP `Link` header scanner
/// for W3C JSON-LD 1.1 Section 9.4.1 `rel="alternate"` and
/// `rel="http://www.w3.org/ns/json-ld#context"` discovery.
library;

import 'package:iri/iri.dart';

import '../exception.dart';
import '../loader/document_loader.dart'
    show parseMediaTypeHeader, skipOws, trimOws;
import '../quotas.dart' show JsonLdProfiles;
import 'http_url_policy.dart' show stripIriFragment;

/// Maximum combined UTF-16 code units permitted across all HTTP `Link` header
/// field values on a single response (`64 KiB`).
const int kMaxCombinedLinkHeaderCodeUnits = 65536;

/// Maximum `link-value` items permitted across all HTTP `Link` headers on a
/// single response.
const int kMaxParsedLinkValues = 256;

/// Lowercased W3C JSON-LD 1.1 context link relation URI.
const String _kJsonLdContextRelLower = 'http://www.w3.org/ns/json-ld#context';

/// A single RFC 8288 `link-value` matching the representation's effective
/// `anchor` context IRI.
final class ScannedHttpLink {
  /// Raw trimmed `<URI-Reference>` target text prior to IRI resolution.
  final String rawHref;

  /// Whether `rel` includes ASCII case-insensitive `alternate` AND `type` has
  /// media-type essence `application/ld+json` (W3C JSON-LD 1.1 §9.4.1 Step 4).
  final bool hasAlternateLdJson;

  /// Whether `rel` includes ASCII case-insensitive
  /// `http://www.w3.org/ns/json-ld#context` (W3C JSON-LD 1.1 §9.4.1 Step 5).
  final bool hasContextRel;

  /// Creates a scanned HTTP `Link` entry.
  const ScannedHttpLink({
    required this.rawHref,
    required this.hasAlternateLdJson,
    required this.hasContextRel,
  });
}

/// Scans all ASCII case-insensitive `'link'` header entries in [headers]
/// according to the RFC 8288 Section 3 `#link-value` comma-delimited list
/// grammar.
///
/// Consumes `','` list delimiters between `link-value` items (avoiding RFC
/// 8288 Appendix B.2/B.3 Errata 5768 truncation on comma-coalesced headers),
/// skips RFC 9110 empty comma elements and unrelated malformed `link-value`
/// segments without throwing, enforces first-parameter-wins for `rel`, `type`,
/// and `anchor`, and filters out links whose `anchor` fails to parse or whose
/// fragment-stripped resolved IRI differs from fragment-stripped [currentUrl].
///
/// Throws [JsonLdProcessingException] (`loadingDocumentFailed`) when combined
/// `Link` headers exceed [kMaxCombinedLinkHeaderCodeUnits] (`64 KiB`) or
/// [kMaxParsedLinkValues] (`256`).
List<ScannedHttpLink> scanRfc8288LinkHeaders(
  Map<String, String> headers, {
  required Iri currentUrl,
  required int httpStatusCode,
}) {
  assert(
    JsonLdProfiles.context.toLowerCase() == _kJsonLdContextRelLower,
    'Context relation constant must match JsonLdProfiles.context',
  );

  var combinedUnits = 0;
  var totalLinkValues = 0;
  final matches = <ScannedHttpLink>[];

  for (final entry in headers.entries) {
    if (!equalsIgnoreAsciiCase(entry.key, 'link')) {
      continue;
    }
    final rawField = entry.value;
    combinedUnits += rawField.length;
    if (combinedUnits > kMaxCombinedLinkHeaderCodeUnits) {
      throw JsonLdProcessingException(
        code: JsonLdErrorCode.loadingDocumentFailed,
        message: 'Combined HTTP Link headers exceeded 64 KiB limit',
        documentUrl: currentUrl.value,
        httpStatusCode: httpStatusCode,
      );
    }

    final len = rawField.length;
    var p = 0;
    while (p < len) {
      p = skipOws(rawField, p, len);
      if (p >= len) {
        break;
      }

      // RFC 9110 §5.6.1.2 empty list element: `,`
      final firstCu = rawField.codeUnitAt(p);
      if (firstCu == 0x2C) {
        p++;
        continue;
      }

      totalLinkValues++;
      if (totalLinkValues > kMaxParsedLinkValues) {
        throw JsonLdProcessingException(
          code: JsonLdErrorCode.loadingDocumentFailed,
          message: 'HTTP Link headers exceeded maximum of 256 link values',
          documentUrl: currentUrl.value,
          httpStatusCode: httpStatusCode,
        );
      }

      // RFC 8288 §3: `link-value = "<" URI-Reference ">" *( OWS ";" OWS link-param )`
      if (firstCu != 0x3C) {
        p = _skipToNextTopLevelComma(rawField, p, len);
        continue;
      }

      final hrefStart = p + 1;
      var gtPos = hrefStart;
      while (gtPos < len && rawField.codeUnitAt(gtPos) != 0x3E) {
        gtPos++;
      }
      if (gtPos >= len) {
        // Unclosed `<URI-Reference` at end of field: ignore malformed tail.
        break;
      }

      final rawHref = trimOws(rawField, hrefStart, gtPos);
      p = gtPos + 1;

      var malformedLinkValue = false;
      var seenRel = false;
      String? relValue;
      var seenType = false;
      String? typeValue;
      var seenAnchor = false;
      String? anchorValue;

      while (p < len) {
        p = skipOws(rawField, p, len);
        if (p >= len) {
          break;
        }
        final delim = rawField.codeUnitAt(p);
        if (delim == 0x2C) {
          // Consume top-level `,` separating the next `link-value`.
          p++;
          break;
        }
        if (delim != 0x3B) {
          // Unexpected garbage outside `;` or `,`: skip malformed `link-value`.
          malformedLinkValue = true;
          p = _skipToNextTopLevelComma(rawField, p, len);
          break;
        }

        p++; // skip `;`
        p = skipOws(rawField, p, len);
        if (p >= len) {
          break;
        }
        final nextCu = rawField.codeUnitAt(p);
        if (nextCu == 0x2C) {
          p++;
          break;
        }
        if (nextCu == 0x3B) {
          continue;
        }

        // Parse parameter name (`token`) up to BWS, `=`, `;`, or `,`.
        final nameStart = p;
        while (p < len) {
          final cu = rawField.codeUnitAt(p);
          if (cu == 0x3D ||
              cu == 0x3B ||
              cu == 0x2C ||
              cu == 0x20 ||
              cu == 0x09) {
            break;
          }
          p++;
        }
        if (p == nameStart || !_isRfc9110TokenSlice(rawField, nameStart, p)) {
          malformedLinkValue = true;
          p = _skipToNextTopLevelComma(rawField, p, len);
          break;
        }
        final paramName = rawField.substring(nameStart, p).toLowerCase();
        p = skipOws(rawField, p, len);

        String paramValue;
        if (p < len && rawField.codeUnitAt(p) == 0x3D) {
          p++; // skip `=`
          p = skipOws(rawField, p, len);
          if (p < len && rawField.codeUnitAt(p) == 0x22) {
            // RFC 9110 §5.6.4 `quoted-string`
            p++; // skip opening `"`
            final buf = StringBuffer();
            var closedQuote = false;
            while (p < len) {
              final cu = rawField.codeUnitAt(p);
              if (cu == 0x22) {
                p++;
                closedQuote = true;
                break;
              }
              if (cu == 0x5C) {
                p++;
                if (p >= len) {
                  break;
                }
                buf.writeCharCode(rawField.codeUnitAt(p));
                p++;
                continue;
              }
              buf.writeCharCode(cu);
              p++;
            }
            if (!closedQuote) {
              malformedLinkValue = true;
              p = len;
              break;
            }
            p = skipOws(rawField, p, len);
            if (p < len) {
              final afterQuote = rawField.codeUnitAt(p);
              if (afterQuote != 0x3B && afterQuote != 0x2C) {
                malformedLinkValue = true;
                p = _skipToNextTopLevelComma(rawField, p, len);
                break;
              }
            }
            paramValue = buf.toString();
          } else {
            // Unquoted parameter value up to `;` or `,`.
            final valStart = p;
            while (p < len) {
              final cu = rawField.codeUnitAt(p);
              if (cu == 0x3B || cu == 0x2C) {
                break;
              }
              p++;
            }
            paramValue = trimOws(rawField, valStart, p);
          }
        } else {
          paramValue = '';
        }

        // RFC 8288 §3.3, §3.4.1 & Appendix B.2: first occurrence wins.
        if (paramName == 'rel') {
          if (!seenRel) {
            seenRel = true;
            relValue = paramValue;
          }
        } else if (paramName == 'type') {
          if (!seenType) {
            seenType = true;
            typeValue = paramValue;
          }
        } else if (paramName == 'anchor') {
          if (!seenAnchor) {
            seenAnchor = true;
            anchorValue = paramValue;
          }
        }
      }

      if (malformedLinkValue || !seenRel || relValue == null) {
        continue;
      }

      // RFC 8288 §3.2 & §6: when `anchor` is present, resolve it against
      // `currentUrl` (decoding ASCII `%HH` UTF-8 triplets to IRI form when
      // needed) and ignore the entire `link-value` if parsing fails or its
      // fragment-stripped target differs from fragment-stripped `currentUrl`.
      if (seenAnchor) {
        final trimmedAnchor = trimOws(anchorValue!, 0, anchorValue.length);
        final anchorRef = parseHttpHeaderIriReference(trimmedAnchor);
        if (anchorRef == null ||
            stripIriFragment(currentUrl.resolve(anchorRef)) != currentUrl) {
          continue;
        }
      }

      final (hasAlternate, hasContext) = _scanRelTokens(relValue);
      if (!hasAlternate && !hasContext) {
        continue;
      }

      final typeEssence = seenType ? parseMediaTypeHeader(typeValue!).$1 : null;
      final hasAlternateLdJson =
          hasAlternate && typeEssence == 'application/ld+json';
      if (!hasAlternateLdJson && !hasContext) {
        continue;
      }

      matches.add(
        ScannedHttpLink(
          rawHref: rawHref,
          hasAlternateLdJson: hasAlternateLdJson,
          hasContextRel: hasContext,
        ),
      );
    }
  }

  return matches;
}

/// Parses an HTTP `Location`, `Link` `<href>`, or `anchor` reference using
/// RFC 3987 Section 3.2 ASCII URI-to-IRI decoding first and falling back to
/// direct RFC 3987 IRI reference parsing.
IriReference? parseHttpHeaderIriReference(String trimmed) =>
    IriReference.tryParseUriReference(trimmed) ??
    IriReference.tryParse(trimmed);

/// Resolves a matched `rel="alternate"` or `#context` `Link` `<href>` against
/// [currentUrl], preserving any `#fragment` on the returned [Iri] (callers
/// strip `#fragment` when following `alternate` and preserve it on
/// `RemoteDocument.contextUrl`).
///
/// Throws [JsonLdProcessingException] (`loadingDocumentFailed`) if [rawHref]
/// is not a valid URI/IRI reference.
Iri resolveMatchedLinkHref(
  String rawHref, {
  required Iri currentUrl,
  required int httpStatusCode,
}) {
  final ref = parseHttpHeaderIriReference(rawHref);
  if (ref == null) {
    throw JsonLdProcessingException(
      code: JsonLdErrorCode.loadingDocumentFailed,
      message: 'Malformed target URI-Reference in matched HTTP Link header',
      documentUrl: currentUrl.value,
      httpStatusCode: httpStatusCode,
    );
  }
  return currentUrl.resolve(ref);
}

/// Compares two ASCII strings case-insensitively without allocating lowercased
/// copies on non-matching lengths.
bool equalsIgnoreAsciiCase(String a, String b) {
  final len = a.length;
  if (len != b.length) {
    return false;
  }
  for (var i = 0; i < len; i++) {
    var ca = a.codeUnitAt(i);
    var cb = b.codeUnitAt(i);
    if (ca == cb) {
      continue;
    }
    if (ca >= 0x41 && ca <= 0x5A) {
      ca += 0x20;
    }
    if (cb >= 0x41 && cb <= 0x5A) {
      cb += 0x20;
    }
    if (ca != cb) {
      return false;
    }
  }
  return true;
}

/// Scans `SP`/`HTAB`-delimited relation types in [relValue] for ASCII
/// case-insensitive `'alternate'` and `'http://www.w3.org/ns/json-ld#context'`.
(bool, bool) _scanRelTokens(String relValue) {
  var hasAlternate = false;
  var hasContext = false;
  final len = relValue.length;
  var i = 0;
  while (i < len) {
    i = skipOws(relValue, i, len);
    if (i >= len) {
      break;
    }
    final start = i;
    while (i < len) {
      final cu = relValue.codeUnitAt(i);
      if (cu == 0x20 || cu == 0x09) {
        break;
      }
      i++;
    }
    final token = relValue.substring(start, i);
    if (!hasAlternate && equalsIgnoreAsciiCase(token, 'alternate')) {
      hasAlternate = true;
    }
    if (!hasContext && equalsIgnoreAsciiCase(token, _kJsonLdContextRelLower)) {
      hasContext = true;
    }
  }
  return (hasAlternate, hasContext);
}

/// Advances from [start] past a malformed `link-value` item, respecting
/// `<...>` angle brackets and `"..."` backslash-escaped quoted strings, and
/// consumes the terminating top-level `','` if found.
int _skipToNextTopLevelComma(String s, int start, int end) {
  var i = start;
  var inAngle = false;
  var inQuote = false;
  while (i < end) {
    final cu = s.codeUnitAt(i);
    if (inQuote) {
      if (cu == 0x5C) {
        i += 2;
        continue;
      }
      if (cu == 0x22) {
        inQuote = false;
      }
      i++;
      continue;
    }
    if (inAngle) {
      if (cu == 0x3E) {
        inAngle = false;
      }
      i++;
      continue;
    }
    if (cu == 0x22) {
      inQuote = true;
      i++;
      continue;
    }
    if (cu == 0x3C) {
      inAngle = true;
      i++;
      continue;
    }
    if (cu == 0x2C) {
      return i + 1;
    }
    i++;
  }
  return end;
}

/// Checks whether `s[start..end)` is a valid RFC 9110 §5.6.2 `token`
/// (`1*tchar`).
bool _isRfc9110TokenSlice(String s, int start, int end) {
  if (start >= end) {
    return false;
  }
  for (var i = start; i < end; i++) {
    final cu = s.codeUnitAt(i);
    if (!_isTchar(cu)) {
      return false;
    }
  }
  return true;
}

bool _isTchar(int cu) {
  if ((cu >= 0x30 && cu <= 0x39) ||
      (cu >= 0x41 && cu <= 0x5A) ||
      (cu >= 0x61 && cu <= 0x7A)) {
    return true;
  }
  return switch (cu) {
    0x21 || // !
    0x23 || // #
    0x24 || // $
    0x25 || // %
    0x26 || // &
    0x27 || // '
    0x2A || // *
    0x2B || // +
    0x2D || // -
    0x2E || // .
    0x5E || // ^
    0x5F || // _
    0x60 || // `
    0x7C || // |
    0x7E => true, // ~
    _ => false,
  };
}
