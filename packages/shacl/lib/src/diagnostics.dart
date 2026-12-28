import 'package:rdf_dart/rdf_dart.dart';

/// Maximum UTF-16 code units emitted for a formatted diagnostic term or path.
const int kMaxDiagnosticExcerptCodeUnits = 256;

/// Scrubs [iri] for log-safe diagnostics (W3C SHACL 1.2 Core §6.15).
///
/// Strips any `?query` component prior to `'?'` or `'#'`, masks `//userinfo@`
/// credentials, escapes ASCII/C1 controls, unpaired surrogates, noncharacters,
/// and Unicode `Bidi_Control` code points via [formatDiagnosticExcerpt], and
/// preserves `#LocalName` fragments on overlong (`> 120`-code-unit) IRIs by
/// formatting up to `88` base code units plus `#` and up to `32` fragment code
/// units (or up to `120` base code units when [Iri.hasFragment] is `false`).
String scrubDiagnosticIri(Iri iri) {
  final raw = iri.value;
  var baseEnd = raw.length;
  for (var i = 0; i < raw.length; i++) {
    final cu = raw.codeUnitAt(i);
    if (cu == 0x3F || cu == 0x23) {
      baseEnd = i;
      break;
    }
  }
  final base = baseEnd == raw.length ? raw : raw.substring(0, baseEnd);
  if (!iri.hasFragment) {
    return formatDiagnosticExcerpt(base, maxCodeUnits: 120);
  }
  final frag = iri.fragment!;
  return '${formatDiagnosticExcerpt(base, maxCodeUnits: 88)}'
      '#${formatDiagnosticExcerpt(frag, maxCodeUnits: 32)}';
}

/// Scrubs [term] for log-safe diagnostics (W3C SHACL 1.2 Core §6.15) on an
/// `O(1)` iterative heap stack, capping total output length to at most `256`
/// UTF-16 code units.
///
/// * [IriTerm] formats as `<${scrubDiagnosticIri(term.iri)}>`.
/// * [BlankNode] formats as `_:<sanitizedLabel>` (up to `64` input code units).
/// * [Literal] replaces its lexical value unconditionally with
///   `<redacted-literal^^${scrubDiagnosticIri(term.datatype.iri)}>`.
/// * Nested RDF 1.2 [TripleTerm] values format iteratively as `<<( s p o )>>`,
///   halting traversal with `'...'` once the output reaches `256` UTF-16 code
///   units.
String scrubDiagnosticTerm(RdfTerm term) {
  if (term is! TripleTerm) {
    return capDiagnosticCodeUnits(_formatAtomicDiagnosticTerm(term));
  }

  final buf = StringBuffer();
  // Stack items are either String tokens or RdfTerm nodes to expand.
  final stack = <Object>[term];
  var truncated = false;

  while (stack.isNotEmpty) {
    if (buf.length > kMaxDiagnosticExcerptCodeUnits) {
      truncated = true;
      break;
    }
    final item = stack.removeLast();
    if (item is String) {
      buf.write(item);
      continue;
    }
    final current = item as RdfTerm;
    if (current is TripleTerm) {
      stack
        ..add(' )>>')
        ..add(current.object)
        ..add(' ')
        ..add(current.predicate)
        ..add(' ')
        ..add(current.subject)
        ..add('<<( ');
    } else {
      buf.write(_formatAtomicDiagnosticTerm(current));
    }
  }

  if (!truncated && buf.length <= kMaxDiagnosticExcerptCodeUnits) {
    return buf.toString();
  }
  return forceTruncateDiagnostic(buf.toString());
}

/// Caps [text] to at most [maxCodeUnits] UTF-16 code units (`256` by default),
/// appending `'...'` without splitting a UTF-16 surrogate pair when truncated.
String capDiagnosticCodeUnits(
  String text, {
  int maxCodeUnits = kMaxDiagnosticExcerptCodeUnits,
}) {
  if (text.length <= maxCodeUnits) {
    return text;
  }
  return forceTruncateDiagnostic(text, maxCodeUnits: maxCodeUnits);
}

/// Truncates [text] so `result.length <= maxCodeUnits` ending in `'...'`,
/// avoiding splitting a valid UTF-16 surrogate pair at the cut boundary.
String forceTruncateDiagnostic(
  String text, {
  int maxCodeUnits = kMaxDiagnosticExcerptCodeUnits,
}) {
  if (maxCodeUnits <= 3) {
    return '...'.substring(0, maxCodeUnits);
  }
  var cut = maxCodeUnits - 3;
  if (cut > text.length) {
    cut = text.length;
  }
  if (cut > 0) {
    final prev = text.codeUnitAt(cut - 1);
    if (prev >= 0xD800 && prev <= 0xDBFF) {
      cut--;
    }
  }
  return '${text.substring(0, cut)}...';
}

String _formatAtomicDiagnosticTerm(RdfTerm term) => switch (term) {
  IriTerm(:final iri) => '<${scrubDiagnosticIri(iri)}>',
  BlankNode(:final debugLabel) =>
    debugLabel != null && debugLabel.isNotEmpty
        ? '_:${formatDiagnosticExcerpt(debugLabel, maxCodeUnits: 64)}'
        : term.toString(),
  Literal(:final datatype) =>
    '<redacted-literal^^${scrubDiagnosticIri(datatype.iri)}>',
  TripleTerm() => '<<( ... )>>',
};
