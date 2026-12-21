/// IETF RFC 8785 JSON Canonicalization Scheme (JCS) post-processor and
/// deterministic Dart value encoder across VM, JavaScript, and WebAssembly.
///
/// Use [jcs] for standard RFC 8785 JCS canonicalization (`allowNoncharacters:
/// true`) or [jcsIJson] for strict RFC 7493 I-JSON and W3C RDF 1.2 `rdf:JSON`
/// canonicalization (`allowNoncharacters: false`). Construct a custom
/// [JcsCanonicalizer] to enforce [JcsCanonicalizer.maxDepth] and
/// [JcsCanonicalizer.maxOutputBytes] resource quotas on untrusted inputs (and
/// bound raw I/O stream or byte-slice lengths before buffering into memory).
///
/// Methods are separated by input domain to prevent double-quoting raw JSON
/// text or serializing UTF-8 byte buffers as integer arrays:
/// * `encode*` ([JcsCanonicalizer.encode], [JcsCanonicalizer.encodeUtf8],
///   [JcsCanonicalizer.tryEncode], [JcsCanonicalizer.tryEncodeUtf8]) serialize
///   in-memory Dart values (`null`, `bool`, `double`, safe 64-bit `int`,
///   `String`, `List`, and `String`-keyed `Map`). Because JavaScript unifies
///   `int` and `double` into IEEE-754 `Number`, pass wire JSON text or bytes
///   directly to `canonicalize*` or `canonicalizeBytes*` rather than piping
///   `dart:convert` `jsonDecode` trees into `encode*`.
/// * `canonicalize*` ([JcsCanonicalizer.canonicalize],
///   [JcsCanonicalizer.canonicalizeUtf8], [JcsCanonicalizer.tryCanonicalize],
///   [JcsCanonicalizer.tryCanonicalizeUtf8]) parse and canonicalize raw JSON
///   `String` slices.
/// * `canonicalizeBytes*` ([JcsCanonicalizer.canonicalizeBytes],
///   [JcsCanonicalizer.canonicalizeBytesUtf8],
///   [JcsCanonicalizer.tryCanonicalizeBytes],
///   [JcsCanonicalizer.tryCanonicalizeBytesUtf8]) validate and canonicalize
///   UTF-8 `List<int>` slices.
///
/// Throwing methods raise value-redacted [JcsException] (`implements
/// FormatException`) categorized by [JcsErrorReason] so secrets and PII never
/// leak into logs.
///
/// @docImport 'src/canonicalizer.dart';
/// @docImport 'src/exception.dart';
library;

export 'src/canonicalizer.dart' show JcsCanonicalizer, jcs, jcsIJson;
export 'src/exception.dart' show JcsErrorReason, JcsException;
