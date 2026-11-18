import 'package:xsd/xsd.dart';

import '../graph.dart';
import '../model.dart';
import 'char_classes.dart';

/// Threshold in UTF-16 code units at which [BatchingStringSink] flushes its
/// internal [StringBuffer] to the downstream `Sink<String>`.
const int kEncoderChunkFlushThreshold = 32768;

const String _kUpperHexDigits = '0123456789ABCDEF';

/// Callback mapping a [BlankNode] to its unprefixed W3C `BLANK_NODE_LABEL`
/// suffix (without leading `_:`) during canonical statement serialization.
///
/// Used by [writeCanonicalTriple] and [writeCanonicalQuad] so both Milestone 1
/// per-call label preservation ([BlankNodeLabeler]) and future W3C `RDF-C 1.0`
/// cryptographic canonicalization share a single statement writer.
typedef BlankNodeLabelResolver = String Function(BlankNode node);

/// Single-pass per-session blank-node label allocator implementing
/// [BlankNodeLabelResolver].
///
/// When [preserveLabels] is `true`, preserves valid unclaimed
/// [BlankNode.debugLabel] suffixes and assigns sequential `b0`, `b1`, ...
/// fallbacks on unlabeled, syntactically invalid, or colliding blank nodes.
/// When [preserveLabels] is `false`, numbers all encountered blank nodes
/// sequentially (`b0`, `b1`, ...) in encounter order.
final class BlankNodeLabeler {
  /// Whether valid unclaimed [BlankNode.debugLabel] strings are preserved.
  final bool preserveLabels;

  final Map<BlankNode, String> _assigned = <BlankNode, String>{};
  final Set<String> _used = <String>{};
  int _nextId = 0;

  /// Creates a fresh per-conversion [BlankNodeLabeler].
  BlankNodeLabeler({required this.preserveLabels});

  /// Resolves [node] to a unique unprefixed `BLANK_NODE_LABEL` suffix within
  /// this conversion session.
  String resolve(BlankNode node) {
    final existing = _assigned[node];
    if (existing != null) {
      return existing;
    }
    if (preserveLabels) {
      final candidate = node.debugLabel;
      if (candidate != null &&
          isValidBlankNodeLabel(candidate) &&
          _used.add(candidate)) {
        _assigned[node] = candidate;
        return candidate;
      }
    }
    while (true) {
      final generated = 'b${_nextId++}';
      if (_used.add(generated)) {
        _assigned[node] = generated;
        return generated;
      }
    }
  }
}

/// Writes a W3C RDF 1.2 `VERSION` announcement line (`VERSION "<label>"\n`) to
/// [out].
void writeVersionDirective(StringSink out, RdfVersionProfile version) {
  out
    ..write('VERSION "')
    ..write(version.label)
    ..write('"\n');
}

/// Writes [triple] to [out] in W3C RDF 1.2 Canonical N-Triples (§3) layout
/// (`<s> <p> <o> .\n`) in `O(1)` call-stack space.
void writeCanonicalTriple(
  StringSink out,
  Triple triple,
  BlankNodeLabelResolver resolveBNode,
) {
  _writeTripleTerms(out, triple, resolveBNode);
  out.write(' .\n');
}

/// Writes [quad] to [out] in W3C RDF 1.2 Canonical N-Quads (§3) layout
/// (`<s> <p> <o> .\n` or `<s> <p> <o> <g> .\n`) in `O(1)` call-stack space.
void writeCanonicalQuad(
  StringSink out,
  Quad quad,
  BlankNodeLabelResolver resolveBNode,
) {
  _writeTripleTerms(out, quad.triple, resolveBNode);
  final graphName = quad.graphName;
  if (graphName != null) {
    out.writeCharCode(0x20);
    writeCanonicalSubject(out, graphName, resolveBNode);
  }
  out.write(' .\n');
}

void _writeTripleTerms(
  StringSink out,
  Triple triple,
  BlankNodeLabelResolver resolveBNode,
) {
  writeCanonicalSubject(out, triple.subject, resolveBNode);
  out.writeCharCode(0x20);
  _writeCanonicalIri(out, triple.predicate);
  out.writeCharCode(0x20);
  _writeObjectIterative(out, triple.object, resolveBNode);
}

/// Writes [subject] (`<IRI>` for [IriTerm] or `_:label` for [BlankNode]) to
/// [out] using [resolveBNode] for blank-node labels.
void writeCanonicalSubject(
  StringSink out,
  RdfSubject subject,
  BlankNodeLabelResolver resolveBNode,
) {
  switch (subject) {
    case IriTerm():
      _writeCanonicalIri(out, subject);
    case BlankNode():
      out
        ..write('_:')
        ..write(resolveBNode(subject));
  }
}

void _writeCanonicalIri(StringSink out, IriTerm iri) {
  out
    ..writeCharCode(0x3C) // '<'
    ..write(iri.value)
    ..writeCharCode(0x3E); // '>'
}

void _writeObjectIterative(
  StringSink out,
  RdfTerm term,
  BlankNodeLabelResolver resolveBNode,
) {
  var current = term;
  var depth = 0;
  unwrap:
  while (true) {
    switch (current) {
      case TripleTerm(:final triple):
        // W3C Canonical N-Triples & N-Quads test suites (`triple-term-*-c14n`)
        // mandate a single space after `<<(` and before `)>>`.
        out.write('<<( ');
        writeCanonicalSubject(out, triple.subject, resolveBNode);
        out.writeCharCode(0x20);
        _writeCanonicalIri(out, triple.predicate);
        out.writeCharCode(0x20);
        current = triple.object;
        depth++;
      case IriTerm():
        _writeCanonicalIri(out, current);
        break unwrap;
      case BlankNode():
        out
          ..write('_:')
          ..write(resolveBNode(current));
        break unwrap;
      case Literal():
        writeCanonicalLiteral(out, current);
        break unwrap;
    }
  }
  for (var i = 0; i < depth; i++) {
    out.write(' )>>');
  }
}

/// Writes [literal] to [out] following W3C RDF 1.2 Canonical N-Triples /
/// N-Quads §3 escaping, implicit `xsd:string` omission, and lowercase
/// `@lang` / `--dir` rules.
void writeCanonicalLiteral(StringSink out, Literal literal) {
  writeCanonicalQuotedString(out, literal.lexicalForm);
  final lang = literal.language;
  if (lang != null) {
    out
      ..writeCharCode(0x40) // '@'
      ..write(lang.toLowerCase());
    final dir = literal.baseDirection;
    if (dir != null) {
      out
        ..write('--')
        ..write(dir.value);
    }
    return;
  }
  if (!identical(literal.datatype, kXsdStringIri) &&
      literal.datatype.value != XsdIris.string) {
    out.write('^^');
    _writeCanonicalIri(out, literal.datatype);
  }
}

/// Writes [lexicalForm] as a W3C Canonical `STRING_LITERAL_QUOTE`, escaping
/// only the 7 canonical `ECHAR` code points (`\b`, `\t`, `\n`, `\f`, `\r`,
/// `\"`, `\\`; never `\'`) and the 30 BMP `\uXXXX` code points matched by
/// [needsCanonicalStringUcharEscape].
void writeCanonicalQuotedString(StringSink out, String lexicalForm) {
  out.writeCharCode(0x22); // '"'
  final len = lexicalForm.length;
  var runStart = 0;
  var i = 0;

  while (i < len) {
    final cu = lexicalForm.codeUnitAt(i);
    if (cu >= 0x20 && cu != 0x22 && cu != 0x5C && cu != 0x7F && cu < 0xFFFE) {
      i++;
      continue;
    }

    if (i > runStart) {
      out.write(
        runStart == 0 && i == len
            ? lexicalForm
            : lexicalForm.substring(runStart, i),
      );
    }

    switch (cu) {
      case 0x08:
        out.write(r'\b');
      case 0x09:
        out.write(r'\t');
      case 0x0A:
        out.write(r'\n');
      case 0x0C:
        out.write(r'\f');
      case 0x0D:
        out.write(r'\r');
      case 0x22:
        out.write(r'\"');
      case 0x5C:
        out.write(r'\\');
      default:
        // Must be one of the 30 canonical BMP `\uXXXX` code points.
        assert(needsCanonicalStringUcharEscape(cu));
        _writeUpperHexUchar4(out, cu);
    }

    i++;
    runStart = i;
  }

  if (runStart < len) {
    out.write(runStart == 0 ? lexicalForm : lexicalForm.substring(runStart));
  }
  out.writeCharCode(0x22); // '"'
}

void _writeUpperHexUchar4(StringSink out, int cu) {
  out
    ..write(r'\u')
    ..writeCharCode(_kUpperHexDigits.codeUnitAt((cu >> 12) & 0xF))
    ..writeCharCode(_kUpperHexDigits.codeUnitAt((cu >> 8) & 0xF))
    ..writeCharCode(_kUpperHexDigits.codeUnitAt((cu >> 4) & 0xF))
    ..writeCharCode(_kUpperHexDigits.codeUnitAt(cu & 0xF));
}

/// [StringSink] adapter that batches writes into a reusable [StringBuffer] and
/// flushes chunks to [downstream] whenever [threshold] UTF-16 code units are
/// accumulated.
final class BatchingStringSink implements StringSink {
  final Sink<String> _downstream;

  ///Code-unit threshold at which buffered output is flushed to downstream.
  final int threshold;
  final StringBuffer _buffer = StringBuffer();

  /// Creates a [BatchingStringSink] forwarding batches to [_downstream].
  BatchingStringSink(
    this._downstream, {
    this.threshold = kEncoderChunkFlushThreshold,
  });

  void _maybeFlush() {
    if (_buffer.length >= threshold) {
      _downstream.add(_buffer.toString());
      _buffer.clear();
    }
  }

  /// Flushes any remaining buffered text to the downstream sink without closing
  /// it.
  void flush() {
    if (_buffer.isNotEmpty) {
      _downstream.add(_buffer.toString());
      _buffer.clear();
    }
  }

  /// Flushes any remaining buffered text and closes the downstream sink.
  void close() {
    flush();
    _downstream.close();
  }

  @override
  void write(Object? object) {
    _buffer.write(object);
    _maybeFlush();
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    _buffer.writeAll(objects, separator);
    _maybeFlush();
  }

  @override
  void writeCharCode(int charCode) {
    _buffer.writeCharCode(charCode);
    _maybeFlush();
  }

  @override
  void writeln([Object? object = '']) {
    _buffer.writeln(object);
    _maybeFlush();
  }
}

/// Generic single-value chunked encoder [Sink] wrapping [BatchingStringSink].
///
/// Accepts at most one [T] value (`Graph` or `Dataset`) per chunked conversion
/// session, throwing [StateError] if [add] is called more than once or after
/// [close].
final class SingleValueEncoderSink<T> implements Sink<T> {
  final BatchingStringSink _out;
  final void Function(T value, StringSink out) _encode;
  final String _encoderName;
  final String _valueTypeName;
  bool _hasAdded = false;
  bool _isClosed = false;

  /// Creates a [SingleValueEncoderSink] forwarding `32,768`-code-unit batches
  /// to [downstream].
  SingleValueEncoderSink(
    Sink<String> downstream,
    this._encode, {
    required this._encoderName,
    required this._valueTypeName,
  }) : _out = BatchingStringSink(downstream);

  @override
  void add(T data) {
    if (_isClosed) {
      throw StateError('Sink has already been closed.');
    }
    if (_hasAdded) {
      throw StateError(
        '$_encoderName chunked conversion accepts at most one '
        '$_valueTypeName per conversion.',
      );
    }
    _hasAdded = true;
    _encode(data, _out);
    _out.flush();
  }

  @override
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _out.close();
  }
}
