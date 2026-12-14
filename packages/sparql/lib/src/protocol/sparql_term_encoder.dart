import 'package:rdf_dart/rdf_dart.dart'
    show
        BlankNode,
        IriTerm,
        Literal,
        RdfTerm,
        TripleTerm,
        XsdIris,
        writeNTriplesString;

/// Formats a ground W3C RDF 1.1 or 1.2 [term] (`isGround == true`) for
/// injection-safe interpolation into SPARQL `VALUES` clauses, `FILTER`
/// expressions, and `INSERT DATA` / `DELETE DATA` templates.
///
/// * Throws [ArgumentError] in `O(1)` if `!term.isGround` (i.e., [term] is a
///   [BlankNode] or a [TripleTerm] containing a [BlankNode]), because blank
///   nodes act as existential wildcards in SPARQL `WHERE` patterns and are
///   illegal in `VALUES` and `DELETE` templates.
/// * Formats [IriTerm]s as `<iri>`.
/// * Formats [Literal]s via `ECHAR`-strict string escaping (`\b`, `\t`, `\n`,
///   `\f`, `\r`, `\"`, `\\`—preventing SPARQL 1.1 `\uXXXX` pre-lexer string
///   breakout) plus `UCHAR` escapes for remaining controls, noncharacters, and
///   Unicode `Bidi_Control` characters, followed by ASCII-lowercased
///   `@lang--dir` (`rdf:dirLangString`), `@lang` (`rdf:langString`), no suffix
///   (`xsd:string`), or `^^<datatype>`.
/// * Unwraps nested ground [TripleTerm] objects iteratively (`<<( <s> <p> <o> )>>`)
///   with `O(1)` call-stack and `O(1)` heap overhead.
String encodeSparqlTerm(RdfTerm term) {
  if (!term.isGround) {
    throw ArgumentError.value(
      term,
      'term',
      'Cannot encode non-ground RDF term containing a BlankNode; blank nodes '
          'act as existential wildcards in SPARQL WHERE patterns and are illegal '
          'in VALUES and DELETE templates.',
    );
  }

  if (term is IriTerm) {
    return '<${term.value}>';
  }

  final buf = StringBuffer();
  var current = term;
  var depth = 0;
  while (current is TripleTerm) {
    final triple = current.triple;
    final subjectIri = switch (triple.subject) {
      IriTerm(:final value) => value,
      BlankNode() => throw StateError('Unreachable non-ground BlankNode.'),
    };
    buf
      ..write('<<( <')
      ..write(subjectIri)
      ..write('> <')
      ..write(triple.predicate.value)
      ..write('> ');
    current = triple.object;
    depth++;
  }

  switch (current) {
    case IriTerm(:final value):
      buf
        ..writeCharCode(0x3C) // '<'
        ..write(value)
        ..writeCharCode(0x3E); // '>'
    case Literal(
      :final lexicalForm,
      :final datatype,
      :final language,
      :final baseDirection,
    ):
      writeNTriplesString(buf, lexicalForm);
      if (language != null) {
        buf
          ..writeCharCode(0x40) // '@'
          ..write(language.toLowerCase());
        if (baseDirection != null) {
          buf
            ..write('--')
            ..write(baseDirection.value);
        }
      } else if (datatype.value != XsdIris.string) {
        buf
          ..write('^^<')
          ..write(datatype.value)
          ..writeCharCode(0x3E); // '>'
      }
    case BlankNode():
    case TripleTerm():
      throw StateError('Unreachable RDF term variant in encodeSparqlTerm.');
  }

  for (var i = 0; i < depth; i++) {
    buf.write(' )>>');
  }
  return buf.toString();
}
