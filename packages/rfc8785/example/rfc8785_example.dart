import 'dart:convert';

import 'package:rfc8785/rfc8785.dart';

void main() {
  // 1. Raw JSON post-processing (`canonicalize*` and `canonicalizeBytes*`):
  const rawWireJson = '''
  {
    "numbers": [333333333.33333329, 1E30, 4.50, -0.0],
    " unicode ": "A\\u030a",
    "a": true
  }
  ''';
  final canonicalText = jcs.canonicalize(rawWireJson);
  final canonicalBytes = jcs.canonicalizeBytesUtf8(utf8.encode(rawWireJson));
  print('Canonical JSON: $canonicalText');
  print('Canonical UTF-8 length: ${canonicalBytes.length} bytes');

  // 2. Programmatic Dart value encoding (`encode*`):
  final jwkPublic = <String, Object?>{
    'y': 'base64url-y',
    'x': 'base64url-x',
    'kty': 'EC',
    'crv': 'P-256',
  };
  print('Canonical JWK: ${jcs.encode(jwkPublic)}');

  // 3. Strict RFC 7493 I-JSON / W3C RDF 1.2 `rdf:JSON` preset (`jcsIJson`):
  final rdfJsonLexical = jcsIJson.encode(<String, Object?>{
    '@context': 'https://example.org/ctx',
    'count': 42,
  });
  print('Strict I-JSON lexical form: $rdfJsonLexical');

  // 4. Bounded canonicalizer and exhaustive `JcsErrorReason` handling:
  const bounded = JcsCanonicalizer(maxDepth: 64, maxOutputBytes: 262144);
  try {
    bounded.canonicalize('{"dup": 1, "\\u0064up": 2}');
  } on JcsException catch (e) {
    final httpStatus = switch (e.reason) {
      JcsErrorReason.quotaExceeded => 413,
      JcsErrorReason.syntaxError ||
      JcsErrorReason.invalidUtf8 ||
      JcsErrorReason.leadingBom ||
      JcsErrorReason.duplicateObjectKey ||
      JcsErrorReason.loneSurrogate ||
      JcsErrorReason.disallowedNoncharacter ||
      JcsErrorReason.nonFiniteNumber ||
      JcsErrorReason.unsafeInteger ||
      JcsErrorReason.nonStringMapKey ||
      JcsErrorReason.unsupportedObjectType ||
      JcsErrorReason.cyclicReference => 400,
    };
    print('Rejected (HTTP $httpStatus): $e');
  }
}
