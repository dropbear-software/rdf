import 'package:rdf_dart/rdf_dart.dart';
import 'package:test/test.dart';

/// Custom external [XsdDatatype] subclass used to verify `Literal.fromXsd`,
/// `Literal.tryDecode`, and `Literal.decode` exact-match monotonicity outside
/// the 39 built-in `XsdDatatypes`.
final class _CustomMetersDatatype extends XsdDatatype<int> {
  const _CustomMetersDatatype()
    : super(
        iri: 'https://example.org/datatypes#meters',
        localName: 'meters',
        primitiveSpace: XsdPrimitiveSpace.decimal,
      );

  @override
  bool isValidLexical(String input, [int start = 0, int? end]) =>
      tryDecode(input, start, end) != null;

  @override
  bool isValidValue(Object? value) => value is int && value >= 0;

  @override
  int? tryDecode(String encoded, [int start = 0, int? end]) {
    final actualEnd = RangeError.checkValidRange(start, end, encoded.length);
    final slice = encoded.substring(start, actualEnd);
    if (!slice.endsWith('m')) {
      return null;
    }
    final parsed = int.tryParse(slice.substring(0, slice.length - 1));
    return (parsed != null && parsed >= 0) ? parsed : null;
  }

  @override
  int decode(String encoded, [int start = 0, int? end]) {
    final decoded = tryDecode(encoded, start, end);
    if (decoded == null) {
      throw FormatException('Invalid custom meters literal', null, start);
    }
    return decoded;
  }

  @override
  String encode(int input) {
    if (input < 0) {
      throw const FormatException('Meters must be non-negative');
    }
    return '${input}m';
  }

  @override
  XsdValueKey valueKey(int value) => XsdDatatypes.integer.valueKey(
    BigInt.from(value < 0 ? throw const FormatException('neg') : value),
  );
}

void main() {
  group('Sealed RdfTerm & RdfSubject Exhaustiveness', () {
    test('supports exhaustive Dart 3 switch matching without default', () {
      String classifySubject(RdfSubject s) => switch (s) {
        IriTerm(:final value) => 'iri:$value',
        BlankNode() => 'bnode',
      };

      String classifyTerm(RdfTerm t) => switch (t) {
        IriTerm(:final value) => 'iri:$value',
        BlankNode() => 'bnode',
        Literal(:final lexicalForm) => 'lit:$lexicalForm',
        TripleTerm(:final triple) => 'tt:${triple.predicate.value}',
      };

      final iri = IriTerm.parse('http://example.org/s');
      final bnode = BlankNode('s');
      final lit = Literal.string('hello');
      final tt = Triple(iri, Rdf.type, Rdfs.resource).toTerm();

      expect(classifySubject(iri), 'iri:http://example.org/s');
      expect(classifySubject(bnode), 'bnode');
      expect(classifyTerm(iri), 'iri:http://example.org/s');
      expect(classifyTerm(bnode), 'bnode');
      expect(classifyTerm(lit), 'lit:hello');
      expect(classifyTerm(tt), 'tt:${RdfIris.type}');
    });
  });

  group('IriTerm & BlankNode', () {
    test(
      'IriTerm preserves exact code points, slicing, ordering, and escaping',
      () {
        final upper = IriTerm.parse('HTTP://Example.ORG:80/館');
        final lower = IriTerm.parse('http://example.org/館');
        expect(upper, isNot(equals(lower)));
        expect(upper.isGround, isTrue);
        expect(upper.value, 'HTTP://Example.ORG:80/館');
        expect(upper.compareTo(lower), lessThan(0));
        expect(lower.compareTo(upper), greaterThan(0));

        const wrapped = '<https://example.org/item>';
        final sliced = IriTerm.parse(wrapped, 1, wrapped.length - 1);
        expect(sliced.value, 'https://example.org/item');
        expect(IriTerm.tryParse('not an iri'), isNull);
        expect(
          IriTerm.tryParse(wrapped, 1, wrapped.length - 1),
          equals(sliced),
        );

        final fromUri = IriTerm.fromUri(Uri.parse('https://example.org/x'));
        expect(fromUri.value, 'https://example.org/x');
        expect(fromUri.toString(), '<https://example.org/x>');
        expect(IriTerm(fromUri.iri), equals(fromUri));

        final bidiIri = IriTerm.parse('http://example.org/\u202Epath');
        expect(bidiIri.toString(), r'<http://example.org/\u202Epath>');
      },
    );

    test(
      'BlankNode uses reference identity and isolate-unique sanitized toString',
      () {
        final b1 = BlankNode('alice');
        final b2 = BlankNode('alice');
        final plain = BlankNode();
        final punctOnly = BlankNode('---!@#');
        final huge = BlankNode('A1' * 30);

        expect(b1.isGround, isFalse);
        expect(b1, isNot(equals(b2)));
        expect(b1, equals(b1));
        expect(b1.toString(), isNot(equals(b2.toString())));
        expect(b1.toString(), matches(r'^_:b\d+_alice$'));
        expect(plain.toString(), matches(r'^_:b\d+$'));
        expect(punctOnly.toString(), matches(r'^_:b\d+$'));
        expect(huge.toString(), matches(r'^_:b\d+_[A-Za-z0-9]{32}$'));
      },
    );
  });

  group('Literal Validation, Equality & package:xsd Bridge', () {
    test('rejects unpaired UTF-16 surrogates while accepting NUL and noncharacters', () {
      // W3C turtle12-surrogates-bad-04 (`"\uD800"`).
      for (final bad in <String>['\uD800', '\uDC00', 'ok\uD83Dx']) {
        expect(
          () => Literal.string(bad),
          throwsA(
            isA<FormatException>().having((e) => e.source, 'source', isNull),
          ),
        );
        expect(() => Literal.typed(bad, Xsd.integer), throwsFormatException);
        expect(
          () => Literal.lang(bad, LanguageTag.parse('en')),
          throwsFormatException,
        );
        expect(() => Literal.langString(bad, 'en'), throwsFormatException);
      }

      // W3C ill-formed-string (`"\u0000"^^xsd:string`) & literal_all_controls:
      // syntactically legal in RDF graphs, ill-typed under XML 1.1 `Char`.
      final nulLit = Literal.string('a\u0000b\uFFFE\uFFFF');
      expect(nulLit.datatype, equals(Xsd.string));
      expect(nulLit.isGround, isTrue);
      expect(nulLit.tryDecode(XsdDatatypes.string), isNull);
      expect(() => nulLit.decode(XsdDatatypes.string), throwsFormatException);
    });

    test(
      'rejects bare rdf:langString and rdf:dirLangString in Literal.typed',
      () {
        // W3C ntriples-langdir-bad-3 & ntriples-langdir-bad-5.
        expect(
          () => Literal.typed('Hello', Rdf.langString),
          throwsFormatException,
        );
        expect(
          () => Literal.typed('Hello', Rdf.dirLangString),
          throwsFormatException,
        );
      },
    );

    test(
      'enforces W3C RDF 1.2 literal term equality and N-Triples formatting',
      () {
        // W3C lowercase-language-string & uppercase-dir-language-string.
        final fr1 = Literal.langString('chat', 'fr');
        final fr2 = Literal.langString('chat', 'FR');
        final frLtr = Literal.langString('chat', 'fr', BaseDirection.ltr);
        final arRtl1 = Literal.langString(
          'تصميم مواقع الويب',
          'ar',
          BaseDirection.rtl,
        );
        final arRtl2 = Literal.langString(
          'تصميم مواقع الويب',
          'AR',
          BaseDirection.rtl,
        );

        expect(fr1, equals(fr2));
        expect(fr1.hashCode, equals(fr2.hashCode));
        expect(fr1.datatype, same(Rdf.langString));
        expect(fr1, isNot(equals(frLtr)));
        expect(arRtl1, equals(arRtl2));
        expect(arRtl1.hashCode, equals(arRtl2.hashCode));
        expect(arRtl1.datatype, same(Rdf.dirLangString));
        expect(arRtl1.toString(), '"تصميم مواقع الويب"@ar--rtl');
        expect(fr2.toString(), '"chat"@FR');

        // Syntactic non-canonical preservation.
        final int1 = Literal.typed('1', Xsd.integer);
        final int01 = Literal.typed('01', Xsd.integer);
        expect(int1, isNot(equals(int01)));

        // xsd:string shorthand in toString().
        expect(Literal.string('hi\n').toString(), r'"hi\n"');
        expect(
          int1.toString(),
          '"1"^^<http://www.w3.org/2001/XMLSchema#integer>',
        );
      },
    );

    test('encodes canonical XSD values and enforces JS safe-integer guard', () {
      expect(Literal.boolean(true), Literal.typed('true', Xsd.boolean));
      expect(Literal.boolean(false), Literal.typed('false', Xsd.boolean));
      expect(Literal.integer(42), Literal.typed('42', Xsd.integer));
      expect(Literal.integer(-0), Literal.typed('0', Xsd.integer));
      expect(
        Literal.bigInt(BigInt.parse('18446744073709551615')),
        Literal.typed('18446744073709551615', Xsd.integer),
      );
      expect(
        Literal.decimal(XsdDecimal.parse('25.00')),
        Literal.typed('25', Xsd.decimal),
      );
      expect(Literal.double(double.infinity), Literal.typed('INF', Xsd.double));
      expect(
        Literal.double(double.negativeInfinity),
        Literal.typed('-INF', Xsd.double),
      );
      expect(Literal.double(-0.0), Literal.typed('-0.0E0', Xsd.double));
      expect(
        Literal.fromXsd(XsdDate.parse('2026-11-18'), XsdDatatypes.date),
        Literal.typed('2026-11-18', Xsd.date),
      );
      expect(
        Literal.fromXsd('plain', XsdDatatypes.string).datatype,
        same(Xsd.string),
      );

      if (identical(1, 1.0)) {
        // On JavaScript (`dart2js`), values outside `±(2^53 - 1)` throw
        // `RangeError` rather than emitting scientific notation (`1e+21`).
        final unsafeJs = (9007199254740991.0 * 1000000.0) as int;
        expect(() => Literal.integer(unsafeJs), throwsRangeError);
      }
    });

    test('tryDecode and decode validate subtype lexical membership and preserve custom XsdDatatype exact match', () {
      final oneInt = Literal.integer(1);
      expect(oneInt.decode(XsdDatatypes.integer), BigInt.one);
      expect(oneInt.tryDecode(XsdDatatypes.boolean), isNull);
      expect(() => oneInt.decode(XsdDatatypes.boolean), throwsFormatException);
      expect(
        () => oneInt.decode(XsdDatatypes.boolean, allowSubtypes: true),
        throwsFormatException,
      );

      // Valid subtype decoding (`allowSubtypes: true`).
      final validByte = Literal.typed('42', Xsd.byte);
      expect(validByte.tryDecode(XsdDatatypes.int), isNull);
      expect(validByte.tryDecode(XsdDatatypes.int, allowSubtypes: true), 42);
      expect(validByte.decode(XsdDatatypes.int, allowSubtypes: true), 42);
      expect(
        validByte.decode(XsdDatatypes.decimal, allowSubtypes: true),
        XsdDecimal.parse('42'),
      );

      // Ill-typed subtype literals MUST return `null` / throw across all
      // multi-type XSD families even when lexicalForm fits the supertype!
      final illByte = Literal.typed('999', Xsd.byte);
      expect(illByte.tryDecode(XsdDatatypes.int, allowSubtypes: true), isNull);
      expect(
        () => illByte.decode(XsdDatatypes.int, allowSubtypes: true),
        throwsFormatException,
      );

      final illUnsigned = Literal.typed('-5', Xsd.unsignedByte);
      expect(
        illUnsigned.tryDecode(XsdDatatypes.int, allowSubtypes: true),
        isNull,
      );

      final illInteger = Literal.typed('1.5', Xsd.integer);
      expect(
        illInteger.tryDecode(XsdDatatypes.decimal, allowSubtypes: true),
        isNull,
      );

      final illNcName = Literal.typed('a:b', Xsd.ncName);
      expect(
        illNcName.tryDecode(XsdDatatypes.string, allowSubtypes: true),
        isNull,
      );

      final illYmDur = Literal.typed('P1YT5S', Xsd.yearMonthDuration);
      expect(
        illYmDur.tryDecode(XsdDatatypes.duration, allowSubtypes: true),
        isNull,
      );

      final illStamp = Literal.typed('2026-11-16T12:00:00', Xsd.dateTimeStamp);
      expect(
        illStamp.tryDecode(XsdDatatypes.dateTime, allowSubtypes: true),
        isNull,
      );

      // Custom `XsdDatatype<T>` subclass works identically across
      // `allowSubtypes: false` and `allowSubtypes: true`.
      const metersType = _CustomMetersDatatype();
      final metersLit = Literal.fromXsd(15, metersType);
      expect(metersLit.lexicalForm, '15m');
      expect(metersLit.decode(metersType), 15);
      expect(metersLit.decode(metersType, allowSubtypes: true), 15);
      expect(metersLit.tryDecode(metersType, allowSubtypes: true), 15);

      final badMeters = Literal.typed('15km', IriTerm.parse(metersType.iri));
      expect(badMeters.tryDecode(metersType, allowSubtypes: true), isNull);
      expect(
        () => badMeters.decode(metersType, allowSubtypes: true),
        throwsFormatException,
      );
    });
  });

  group('Vocabularies (Rdf, Rdfs, Xsd)', () {
    test('exposes complete RDF 1.2, RDFS 1.2, and 39 XSD 1.1 IRI catalogs', () {
      final rdfTerms = <String, IriTerm>{
        RdfIris.type: Rdf.type,
        RdfIris.reifies: Rdf.reifies,
        RdfIris.subject: Rdf.subject,
        RdfIris.predicate: Rdf.predicate,
        RdfIris.object: Rdf.object,
        RdfIris.first: Rdf.first,
        RdfIris.rest: Rdf.rest,
        RdfIris.value: Rdf.value,
        RdfIris.nil: Rdf.nil,
        RdfIris.langString: Rdf.langString,
        RdfIris.dirLangString: Rdf.dirLangString,
        RdfIris.json: Rdf.json,
        RdfIris.html: Rdf.html,
        RdfIris.xmlLiteral: Rdf.xmlLiteral,
        RdfIris.property: Rdf.property,
        RdfIris.statement: Rdf.statement,
        RdfIris.list: Rdf.list,
        RdfIris.alt: Rdf.alt,
        RdfIris.bag: Rdf.bag,
        RdfIris.seq: Rdf.seq,
        RdfIris.compoundLiteral: Rdf.compoundLiteral,
        RdfIris.language: Rdf.language,
        RdfIris.direction: Rdf.direction,
        RdfIris.plainLiteral: Rdf.plainLiteral,
        RdfIris.langRange: Rdf.langRange,
        RdfIris.propositionForm: Rdf.propositionForm,
        RdfIris.propositionFormSubject: Rdf.propositionFormSubject,
        RdfIris.propositionFormPredicate: Rdf.propositionFormPredicate,
        RdfIris.propositionFormObject: Rdf.propositionFormObject,
      };
      expect(rdfTerms, hasLength(29));
      rdfTerms.forEach((expectedIri, term) {
        expect(term.value, expectedIri);
      });
      expect(
        Rdf.plainLiteral.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#PlainLiteral',
      );
      expect(
        Rdf.langRange.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#langRange',
      );
      expect(
        Rdf.propositionForm.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#PropositionForm',
      );
      expect(
        Rdf.propositionFormSubject.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#propositionFormSubject',
      );
      expect(
        Rdf.propositionFormPredicate.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#propositionFormPredicate',
      );
      expect(
        Rdf.propositionFormObject.value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#propositionFormObject',
      );

      expect(Rdf.li(1).value, 'http://www.w3.org/1999/02/22-rdf-syntax-ns#_1');
      expect(RdfIris.li(42), 'http://www.w3.org/1999/02/22-rdf-syntax-ns#_42');
      expect(() => Rdf.li(0), throwsRangeError);
      expect(() => Rdf.li(-3), throwsRangeError);

      final bigIndex54Bit = BigInt.parse('9007199254740992');
      final hugeIndex = BigInt.parse(
        '9999999999999999999999999999999999999999',
      );
      expect(
        RdfIris.liBigInt(BigInt.one),
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#_1',
      );
      expect(
        Rdf.liBigInt(bigIndex54Bit).value,
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#_9007199254740992',
      );
      expect(
        RdfIris.liBigInt(hugeIndex),
        'http://www.w3.org/1999/02/22-rdf-syntax-ns#_9999999999999999999999999999999999999999',
      );
      expect(() => RdfIris.liBigInt(BigInt.zero), throwsRangeError);
      expect(() => RdfIris.liBigInt(-BigInt.one), throwsRangeError);
      expect(() => Rdf.liBigInt(BigInt.zero), throwsRangeError);

      expect(RdfIris.isContainerMembershipIri(RdfIris.li(1)), isTrue);
      expect(RdfIris.isContainerMembershipIri(RdfIris.li(42)), isTrue);
      expect(
        RdfIris.isContainerMembershipIri(RdfIris.li(9007199254740991)),
        isTrue,
      );
      expect(
        RdfIris.isContainerMembershipIri(RdfIris.liBigInt(hugeIndex)),
        isTrue,
      );
      expect(Rdf.isContainerMembershipProperty(Rdf.li(1)), isTrue);
      expect(
        Rdf.isContainerMembershipProperty(Rdf.liBigInt(bigIndex54Bit)),
        isTrue,
      );

      for (final invalidIri in const <String>[
        '${RdfIris.namespace}_',
        '${RdfIris.namespace}_0',
        '${RdfIris.namespace}_01',
        '${RdfIris.namespace}_-1',
        '${RdfIris.namespace}_+1',
        '${RdfIris.namespace}_1a',
        '${RdfIris.namespace}_1_0',
        RdfIris.type,
        'http://example.org/#_1',
      ]) {
        expect(
          RdfIris.isContainerMembershipIri(invalidIri),
          isFalse,
          reason: invalidIri,
        );
        expect(
          RdfIris.tryParseContainerIndex(invalidIri),
          isNull,
          reason: invalidIri,
        );
        final invalidTerm = IriTerm.parse(invalidIri);
        expect(
          Rdf.isContainerMembershipProperty(invalidTerm),
          isFalse,
          reason: invalidIri,
        );
        expect(
          Rdf.tryParseContainerIndex(invalidTerm),
          isNull,
          reason: invalidIri,
        );
      }

      for (final nonIriTerm in <RdfTerm>[
        BlankNode('b'),
        Literal.string('rdf:_1'),
        TripleTerm.from(Rdf.subject, Rdf.predicate, Rdf.object),
      ]) {
        expect(Rdf.isContainerMembershipProperty(nonIriTerm), isFalse);
        expect(Rdf.tryParseContainerIndex(nonIriTerm), isNull);
      }

      expect(
        RdfIris.tryParseContainerIndex(RdfIris.li(42)),
        equals(BigInt.from(42)),
      );
      expect(Rdf.tryParseContainerIndex(Rdf.li(1)), equals(BigInt.one));
      expect(
        RdfIris.tryParseContainerIndex(RdfIris.liBigInt(hugeIndex)),
        equals(hugeIndex),
      );
      expect(
        Rdf.tryParseContainerIndex(Rdf.liBigInt(bigIndex54Bit)),
        equals(bigIndex54Bit),
      );

      final rdfsTerms = <String, IriTerm>{
        RdfsIris.domain: Rdfs.domain,
        RdfsIris.range: Rdfs.range,
        RdfsIris.subClassOf: Rdfs.subClassOf,
        RdfsIris.subPropertyOf: Rdfs.subPropertyOf,
        RdfsIris.member: Rdfs.member,
        RdfsIris.comment: Rdfs.comment,
        RdfsIris.seeAlso: Rdfs.seeAlso,
        RdfsIris.isDefinedBy: Rdfs.isDefinedBy,
        RdfsIris.label: Rdfs.label,
        RdfsIris.resource: Rdfs.resource,
        RdfsIris.literal: Rdfs.literal,
        RdfsIris.datatype: Rdfs.datatype,
        RdfsIris.rdfsClass: Rdfs.rdfsClass,
        RdfsIris.proposition: Rdfs.proposition,
        RdfsIris.container: Rdfs.container,
        RdfsIris.containerMembershipProperty: Rdfs.containerMembershipProperty,
      };
      expect(rdfsTerms, hasLength(16));
      rdfsTerms.forEach((expectedIri, term) {
        expect(term.value, expectedIri);
      });

      final xsdTerms = <IriTerm>[
        Xsd.string,
        Xsd.normalizedString,
        Xsd.token,
        Xsd.language,
        Xsd.nmToken,
        Xsd.name,
        Xsd.ncName,
        Xsd.anyUri,
        Xsd.boolean,
        Xsd.decimal,
        Xsd.integer,
        Xsd.long,
        Xsd.int,
        Xsd.short,
        Xsd.byte,
        Xsd.nonNegativeInteger,
        Xsd.unsignedLong,
        Xsd.unsignedInt,
        Xsd.unsignedShort,
        Xsd.unsignedByte,
        Xsd.positiveInteger,
        Xsd.nonPositiveInteger,
        Xsd.negativeInteger,
        Xsd.double,
        Xsd.float,
        Xsd.dateTime,
        Xsd.dateTimeStamp,
        Xsd.date,
        Xsd.time,
        Xsd.gYear,
        Xsd.gYearMonth,
        Xsd.gMonth,
        Xsd.gMonthDay,
        Xsd.gDay,
        Xsd.duration,
        Xsd.yearMonthDuration,
        Xsd.dayTimeDuration,
        Xsd.hexBinary,
        Xsd.base64Binary,
      ];
      expect(xsdTerms, hasLength(39));
      final registeredIris = XsdDatatypes.values.map((d) => d.iri).toSet();
      expect(xsdTerms.map((t) => t.value).toSet(), equals(registeredIris));
    });
  });

  group('Triple, Quad & Stack-Safe Deep TripleTerm', () {
    test(
      'formats statements, tracks isGround, and wraps TripleTerms and Quads',
      () {
        final s = IriTerm.parse('http://example.org/s');
        final p = IriTerm.parse('http://example.org/p');
        final o = Literal.string('val');
        final g = IriTerm.parse('http://example.org/g');
        final b = BlankNode('g');

        final t = Triple(s, p, o);
        expect(t.isGround, isTrue);
        expect(
          t.toString(),
          '<http://example.org/s> <http://example.org/p> "val" .',
        );

        final tt = TripleTerm.from(s, p, o);
        expect(tt, equals(t.toTerm()));
        expect(tt.subject, equals(s));
        expect(tt.predicate, equals(p));
        expect(tt.object, equals(o));
        expect(tt.isGround, isTrue);
        expect(
          tt.toString(),
          '<<( <http://example.org/s> <http://example.org/p> "val" )>>',
        );

        final defaultQuad = t.inGraph();
        expect(defaultQuad.isDefaultGraph, isTrue);
        expect(defaultQuad.isGround, isTrue);
        expect(
          defaultQuad.toString(),
          '<http://example.org/s> <http://example.org/p> "val" .',
        );

        final namedQuad = Quad.fromTerms(s, p, o, g);
        expect(namedQuad.isDefaultGraph, isFalse);
        expect(namedQuad.subject, equals(s));
        expect(namedQuad.predicate, equals(p));
        expect(namedQuad.object, equals(o));
        expect(namedQuad.graphName, equals(g));
        expect(namedQuad.isGround, isTrue);
        expect(
          namedQuad.toString(),
          '<http://example.org/s> <http://example.org/p> "val" '
          '<http://example.org/g> .',
        );

        final bnodeNamedQuad = Quad(t, b);
        expect(bnodeNamedQuad.isGround, isFalse);
        expect(
          bnodeNamedQuad.toString(),
          '<http://example.org/s> <http://example.org/p> "val" $b .',
        );

        final bSubjTriple = Triple(b, p, g);
        expect(
          bSubjTriple.toString(),
          '$b <http://example.org/p> <http://example.org/g> .',
        );

        // Iterative Triple equality edge cases: distinct TripleTerm instances
        // wrapping the identical inner Triple, and ground vs non-ground
        // TripleTerm objects.
        final wrap1 = Triple(s, p, TripleTerm(t));
        final wrap2 = Triple(s, p, TripleTerm(t));
        expect(wrap1, equals(wrap2));
        final wrapNonGround = Triple(s, p, TripleTerm(bSubjTriple));
        expect(wrap1 == wrapNonGround, isFalse);
        expect(wrap1 == ('not a triple' as Object), isFalse);
        expect(defaultQuad == ('not a quad' as Object), isFalse);
      },
    );

    test('completes without StackOverflowError on depth-15,000 nested TripleTerm chains', () {
      final s = IriTerm.parse('http://example.org/s');
      final p = IriTerm.parse('http://example.org/p');
      final leafA = BlankNode('leaf');
      final leafOther = IriTerm.parse('http://example.org/other');

      RdfTerm chainA1 = leafA;
      RdfTerm chainA2 = leafA;
      RdfTerm chainDiff = leafOther;
      for (var i = 0; i < 15000; i++) {
        chainA1 = TripleTerm.from(s, p, chainA1);
        chainA2 = TripleTerm.from(s, p, chainA2);
        chainDiff = TripleTerm.from(s, p, chainDiff);
      }

      expect(chainA1.isGround, isFalse);
      expect(chainDiff.isGround, isTrue);
      expect(chainA1.hashCode, equals(chainA2.hashCode));
      expect(chainA1, equals(chainA2));
      expect(chainA1, isNot(equals(chainDiff)));

      final outer1 = Triple(s, Rdf.reifies, chainA1);
      final outer2 = Triple(s, Rdf.reifies, chainA2);
      expect(outer1, equals(outer2));
      expect(outer1.hashCode, equals(outer2.hashCode));

      final formatted = outer1.toString();
      expect(formatted, startsWith('<http://example.org/s> '));
      expect(formatted, endsWith(' )>> .'));
    });
  });
}
