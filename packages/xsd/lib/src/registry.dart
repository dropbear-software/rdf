import 'dart:core';
import 'dart:core' as core;

import 'codecs/binary_codecs.dart';
import 'codecs/boolean_codec.dart';
import 'codecs/calendar_codecs.dart';
import 'codecs/decimal_codecs.dart';
import 'codecs/duration_codecs.dart';
import 'codecs/float_codecs.dart';
import 'codecs/string_codecs.dart';
import 'datatype.dart';
import 'value_key.dart';
import 'values/xsd_bytes.dart';
import 'values/xsd_calendar_partials.dart';
import 'values/xsd_date_time.dart';
import 'values/xsd_decimal.dart';
import 'values/xsd_duration.dart';

/// W3C XML Schema (`http://www.w3.org/2001/XMLSchema#`) IRI constants for all
/// 39 RDF-compatible built-in datatypes.
abstract final class XsdIris {
  /// Standard W3C XSD 1.1 namespace IRI prefix.
  static const String namespace = 'http://www.w3.org/2001/XMLSchema#';

  /// IRI for `xsd:string`.
  static const String string = '${namespace}string';

  /// IRI for `xsd:normalizedString`.
  static const String normalizedString = '${namespace}normalizedString';

  /// IRI for `xsd:token`.
  static const String token = '${namespace}token';

  /// IRI for `xsd:language`.
  static const String language = '${namespace}language';

  /// IRI for `xsd:NMTOKEN`.
  static const String nmToken = '${namespace}NMTOKEN';

  /// IRI for `xsd:Name`.
  static const String name = '${namespace}Name';

  /// IRI for `xsd:NCName`.
  static const String ncName = '${namespace}NCName';

  /// IRI for `xsd:anyURI`.
  static const String anyUri = '${namespace}anyURI';

  /// IRI for `xsd:boolean`.
  static const String boolean = '${namespace}boolean';

  /// IRI for `xsd:decimal`.
  static const String decimal = '${namespace}decimal';

  /// IRI for `xsd:integer`.
  static const String integer = '${namespace}integer';

  /// IRI for `xsd:long`.
  static const String long = '${namespace}long';

  /// IRI for `xsd:int`.
  static const String int = '${namespace}int';

  /// IRI for `xsd:short`.
  static const String short = '${namespace}short';

  /// IRI for `xsd:byte`.
  static const String byte = '${namespace}byte';

  /// IRI for `xsd:nonNegativeInteger`.
  static const String nonNegativeInteger = '${namespace}nonNegativeInteger';

  /// IRI for `xsd:unsignedLong`.
  static const String unsignedLong = '${namespace}unsignedLong';

  /// IRI for `xsd:unsignedInt`.
  static const String unsignedInt = '${namespace}unsignedInt';

  /// IRI for `xsd:unsignedShort`.
  static const String unsignedShort = '${namespace}unsignedShort';

  /// IRI for `xsd:unsignedByte`.
  static const String unsignedByte = '${namespace}unsignedByte';

  /// IRI for `xsd:positiveInteger`.
  static const String positiveInteger = '${namespace}positiveInteger';

  /// IRI for `xsd:nonPositiveInteger`.
  static const String nonPositiveInteger = '${namespace}nonPositiveInteger';

  /// IRI for `xsd:negativeInteger`.
  static const String negativeInteger = '${namespace}negativeInteger';

  /// IRI for `xsd:double`.
  static const String double = '${namespace}double';

  /// IRI for `xsd:float`.
  static const String float = '${namespace}float';

  /// IRI for `xsd:dateTime`.
  static const String dateTime = '${namespace}dateTime';

  /// IRI for `xsd:dateTimeStamp`.
  static const String dateTimeStamp = '${namespace}dateTimeStamp';

  /// IRI for `xsd:date`.
  static const String date = '${namespace}date';

  /// IRI for `xsd:time`.
  static const String time = '${namespace}time';

  /// IRI for `xsd:gYear`.
  static const String gYear = '${namespace}gYear';

  /// IRI for `xsd:gYearMonth`.
  static const String gYearMonth = '${namespace}gYearMonth';

  /// IRI for `xsd:gMonth`.
  static const String gMonth = '${namespace}gMonth';

  /// IRI for `xsd:gMonthDay`.
  static const String gMonthDay = '${namespace}gMonthDay';

  /// IRI for `xsd:gDay`.
  static const String gDay = '${namespace}gDay';

  /// IRI for `xsd:duration`.
  static const String duration = '${namespace}duration';

  /// IRI for `xsd:yearMonthDuration`.
  static const String yearMonthDuration = '${namespace}yearMonthDuration';

  /// IRI for `xsd:dayTimeDuration`.
  static const String dayTimeDuration = '${namespace}dayTimeDuration';

  /// IRI for `xsd:hexBinary`.
  static const String hexBinary = '${namespace}hexBinary';

  /// IRI for `xsd:base64Binary`.
  static const String base64Binary = '${namespace}base64Binary';
}

/// Closed catalog of all 39 RDF-compatible W3C XSD 1.1 built-in datatype
/// descriptors and `Codec`s.
abstract final class XsdDatatypes {
  /// Descriptor for `xsd:string`.
  static final XsdDatatype<String> string = const XsdStringDatatype(
    iri: XsdIris.string,
    localName: 'string',
    primitiveSpace: XsdPrimitiveSpace.string,
    setMetadata: XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 7,
    ),
    kind: XsdStringKind.xmlChar,
  );

  /// Descriptor for `xsd:normalizedString`.
  static final XsdDatatype<String> normalizedString = XsdStringDatatype(
    iri: XsdIris.normalizedString,
    localName: 'normalizedString',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: string,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 6,
    ),
    kind: XsdStringKind.normalizedString,
  );

  /// Descriptor for `xsd:token`.
  static final XsdDatatype<String> token = XsdStringDatatype(
    iri: XsdIris.token,
    localName: 'token',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: normalizedString,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 5,
    ),
    kind: XsdStringKind.token,
  );

  /// Descriptor for `xsd:language`.
  static final XsdDatatype<String> language = XsdStringDatatype(
    iri: XsdIris.language,
    localName: 'language',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: token,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 1,
    ),
    kind: XsdStringKind.language,
  );

  /// Descriptor for `xsd:NMTOKEN`.
  static final XsdDatatype<String> nmToken = XsdStringDatatype(
    iri: XsdIris.nmToken,
    localName: 'NMTOKEN',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: token,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 4,
    ),
    kind: XsdStringKind.nmToken,
  );

  /// Descriptor for `xsd:Name`.
  static final XsdDatatype<String> name = XsdStringDatatype(
    iri: XsdIris.name,
    localName: 'Name',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: token,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 3,
    ),
    kind: XsdStringKind.name,
  );

  /// Descriptor for `xsd:NCName`.
  static final XsdDatatype<String> ncName = XsdStringDatatype(
    iri: XsdIris.ncName,
    localName: 'NCName',
    primitiveSpace: XsdPrimitiveSpace.string,
    baseDatatype: name,
    setMetadata: const XsdSetMetadata(
      subKind: XsdSetSubKind.stringChain,
      stringRank: 2,
    ),
    kind: XsdStringKind.ncName,
  );

  /// Descriptor for `xsd:anyURI`.
  static final XsdDatatype<String> anyUri = const XsdStringDatatype(
    iri: XsdIris.anyUri,
    localName: 'anyURI',
    primitiveSpace: XsdPrimitiveSpace.anyUri,
    kind: XsdStringKind.xmlChar,
  );

  /// Descriptor for `xsd:boolean`.
  static final XsdDatatype<bool> boolean = const XsdBooleanDatatype(
    iri: XsdIris.boolean,
  );

  /// Descriptor for `xsd:decimal`.
  static final XsdDatatype<XsdDecimal> decimal = const XsdDecimalDatatype(
    iri: XsdIris.decimal,
  );

  /// Descriptor for `xsd:integer`.
  static final XsdDatatype<BigInt> integer = XsdBigIntDatatype(
    iri: XsdIris.integer,
    localName: 'integer',
    baseDatatype: decimal,
  );

  /// Descriptor for `xsd:long` (`-2^63 .. 2^63 - 1`).
  static final XsdDatatype<BigInt> long = XsdBigIntDatatype(
    iri: XsdIris.long,
    localName: 'long',
    baseDatatype: integer,
    minInclusive: BigInt.parse('-9223372036854775808'),
    maxInclusive: BigInt.parse('9223372036854775807'),
    minAbsDecimalDigits: '9223372036854775808',
    maxDecimalDigits: '9223372036854775807',
  );

  /// Descriptor for `xsd:int` (`-2^31 .. 2^31 - 1`).
  static final XsdDatatype<core.int> int = XsdIntDatatype(
    iri: XsdIris.int,
    localName: 'int',
    baseDatatype: long,
    minInclusive: -2147483648,
    maxInclusive: 2147483647,
  );

  /// Descriptor for `xsd:short` (`-32768 .. 32767`).
  static final XsdDatatype<core.int> short = XsdIntDatatype(
    iri: XsdIris.short,
    localName: 'short',
    baseDatatype: int,
    minInclusive: -32768,
    maxInclusive: 32767,
  );

  /// Descriptor for `xsd:byte` (`-128 .. 127`).
  static final XsdDatatype<core.int> byte = XsdIntDatatype(
    iri: XsdIris.byte,
    localName: 'byte',
    baseDatatype: short,
    minInclusive: -128,
    maxInclusive: 127,
  );

  /// Descriptor for `xsd:nonNegativeInteger` (`>= 0`).
  static final XsdDatatype<BigInt> nonNegativeInteger = XsdBigIntDatatype(
    iri: XsdIris.nonNegativeInteger,
    localName: 'nonNegativeInteger',
    baseDatatype: integer,
    minInclusive: BigInt.zero,
  );

  /// Descriptor for `xsd:unsignedLong` (`0 .. 2^64 - 1`).
  static final XsdDatatype<BigInt> unsignedLong = XsdBigIntDatatype(
    iri: XsdIris.unsignedLong,
    localName: 'unsignedLong',
    baseDatatype: nonNegativeInteger,
    minInclusive: BigInt.zero,
    maxInclusive: BigInt.parse('18446744073709551615'),
    maxDecimalDigits: '18446744073709551615',
  );

  /// Descriptor for `xsd:unsignedInt` (`0 .. 2^32 - 1`).
  static final XsdDatatype<core.int> unsignedInt = XsdIntDatatype(
    iri: XsdIris.unsignedInt,
    localName: 'unsignedInt',
    baseDatatype: unsignedLong,
    minInclusive: 0,
    maxInclusive: 4294967295,
  );

  /// Descriptor for `xsd:unsignedShort` (`0 .. 65535`).
  static final XsdDatatype<core.int> unsignedShort = XsdIntDatatype(
    iri: XsdIris.unsignedShort,
    localName: 'unsignedShort',
    baseDatatype: unsignedInt,
    minInclusive: 0,
    maxInclusive: 65535,
  );

  /// Descriptor for `xsd:unsignedByte` (`0 .. 255`).
  static final XsdDatatype<core.int> unsignedByte = XsdIntDatatype(
    iri: XsdIris.unsignedByte,
    localName: 'unsignedByte',
    baseDatatype: unsignedShort,
    minInclusive: 0,
    maxInclusive: 255,
  );

  /// Descriptor for `xsd:positiveInteger` (`>= 1`).
  static final XsdDatatype<BigInt> positiveInteger = XsdBigIntDatatype(
    iri: XsdIris.positiveInteger,
    localName: 'positiveInteger',
    baseDatatype: nonNegativeInteger,
    minInclusive: BigInt.one,
  );

  /// Descriptor for `xsd:nonPositiveInteger` (`<= 0`).
  static final XsdDatatype<BigInt> nonPositiveInteger = XsdBigIntDatatype(
    iri: XsdIris.nonPositiveInteger,
    localName: 'nonPositiveInteger',
    baseDatatype: integer,
    maxInclusive: BigInt.zero,
  );

  /// Descriptor for `xsd:negativeInteger` (`<= -1`).
  static final XsdDatatype<BigInt> negativeInteger = XsdBigIntDatatype(
    iri: XsdIris.negativeInteger,
    localName: 'negativeInteger',
    baseDatatype: nonPositiveInteger,
    maxInclusive: -BigInt.one,
  );

  /// Descriptor for `xsd:double`.
  static final XsdDatatype<core.double> double = const XsdFloatDatatype(
    iri: XsdIris.double,
    localName: 'double',
    primitiveSpace: XsdPrimitiveSpace.double,
    isFloat32: false,
  );

  /// Descriptor for `xsd:float`.
  static final XsdDatatype<core.double> float = const XsdFloatDatatype(
    iri: XsdIris.float,
    localName: 'float',
    primitiveSpace: XsdPrimitiveSpace.float,
    isFloat32: true,
  );

  /// Descriptor for `xsd:dateTime`.
  static final XsdDatatype<XsdDateTime> dateTime = const XsdDateTimeDatatype(
    iri: XsdIris.dateTime,
    localName: 'dateTime',
    setMetadata: XsdSetMetadata(subKind: XsdSetSubKind.dateTimeAll),
    requireTimezone: false,
  );

  /// Descriptor for `xsd:dateTimeStamp`.
  static final XsdDatatype<XsdDateTime> dateTimeStamp = XsdDateTimeDatatype(
    iri: XsdIris.dateTimeStamp,
    localName: 'dateTimeStamp',
    baseDatatype: dateTime,
    setMetadata: const XsdSetMetadata(subKind: XsdSetSubKind.dateTimeStamped),
    requireTimezone: true,
  );

  /// Descriptor for `xsd:date`.
  static final XsdDatatype<XsdDate> date =
      const XsdPartialCalendarDatatype<XsdDate>(
        iri: XsdIris.date,
        localName: 'date',
        primitiveSpace: XsdPrimitiveSpace.date,
        scanFn: scanXsdDate,
      );

  /// Descriptor for `xsd:time`.
  static final XsdDatatype<XsdTime> time =
      const XsdPartialCalendarDatatype<XsdTime>(
        iri: XsdIris.time,
        localName: 'time',
        primitiveSpace: XsdPrimitiveSpace.time,
        scanFn: scanXsdTime,
      );

  /// Descriptor for `xsd:gYear`.
  static final XsdDatatype<XsdGYear> gYear =
      const XsdPartialCalendarDatatype<XsdGYear>(
        iri: XsdIris.gYear,
        localName: 'gYear',
        primitiveSpace: XsdPrimitiveSpace.gYear,
        scanFn: scanXsdGYear,
      );

  /// Descriptor for `xsd:gYearMonth`.
  static final XsdDatatype<XsdGYearMonth> gYearMonth =
      const XsdPartialCalendarDatatype<XsdGYearMonth>(
        iri: XsdIris.gYearMonth,
        localName: 'gYearMonth',
        primitiveSpace: XsdPrimitiveSpace.gYearMonth,
        scanFn: scanXsdGYearMonth,
      );

  /// Descriptor for `xsd:gMonth`.
  static final XsdDatatype<XsdGMonth> gMonth =
      const XsdPartialCalendarDatatype<XsdGMonth>(
        iri: XsdIris.gMonth,
        localName: 'gMonth',
        primitiveSpace: XsdPrimitiveSpace.gMonth,
        scanFn: scanXsdGMonth,
      );

  /// Descriptor for `xsd:gMonthDay`.
  static final XsdDatatype<XsdGMonthDay> gMonthDay =
      const XsdPartialCalendarDatatype<XsdGMonthDay>(
        iri: XsdIris.gMonthDay,
        localName: 'gMonthDay',
        primitiveSpace: XsdPrimitiveSpace.gMonthDay,
        scanFn: scanXsdGMonthDay,
      );

  /// Descriptor for `xsd:gDay`.
  static final XsdDatatype<XsdGDay> gDay =
      const XsdPartialCalendarDatatype<XsdGDay>(
        iri: XsdIris.gDay,
        localName: 'gDay',
        primitiveSpace: XsdPrimitiveSpace.gDay,
        scanFn: scanXsdGDay,
      );

  /// Descriptor for `xsd:duration`.
  static final XsdDatatype<XsdDuration> duration = const XsdDurationDatatype(
    iri: XsdIris.duration,
    localName: 'duration',
    setMetadata: XsdSetMetadata(subKind: XsdSetSubKind.durationAll),
    lexicalKind: XsdDurationLexicalKind.all,
  );

  /// Descriptor for `xsd:yearMonthDuration`.
  static final XsdDatatype<XsdDuration> yearMonthDuration = XsdDurationDatatype(
    iri: XsdIris.yearMonthDuration,
    localName: 'yearMonthDuration',
    baseDatatype: duration,
    setMetadata: const XsdSetMetadata(subKind: XsdSetSubKind.durationYearMonth),
    lexicalKind: XsdDurationLexicalKind.yearMonthOnly,
  );

  /// Descriptor for `xsd:dayTimeDuration`.
  static final XsdDatatype<XsdDuration> dayTimeDuration = XsdDurationDatatype(
    iri: XsdIris.dayTimeDuration,
    localName: 'dayTimeDuration',
    baseDatatype: duration,
    setMetadata: const XsdSetMetadata(subKind: XsdSetSubKind.durationDayTime),
    lexicalKind: XsdDurationLexicalKind.dayTimeOnly,
  );

  /// Descriptor for `xsd:hexBinary`.
  static final XsdDatatype<XsdBytes> hexBinary = const XsdHexBinaryDatatype(
    iri: XsdIris.hexBinary,
  );

  /// Descriptor for `xsd:base64Binary`.
  static final XsdDatatype<XsdBytes> base64Binary =
      const XsdBase64BinaryDatatype(iri: XsdIris.base64Binary);

  /// Unmodifiable 39-element catalog of all RDF-compatible XSD 1.1 datatypes.
  static final List<XsdDatatype<Object>> values =
      List<XsdDatatype<Object>>.unmodifiable(<XsdDatatype<Object>>[
        string,
        normalizedString,
        token,
        language,
        nmToken,
        name,
        ncName,
        anyUri,
        boolean,
        decimal,
        integer,
        long,
        int,
        short,
        byte,
        nonNegativeInteger,
        unsignedLong,
        unsignedInt,
        unsignedShort,
        unsignedByte,
        positiveInteger,
        nonPositiveInteger,
        negativeInteger,
        double,
        float,
        dateTime,
        dateTimeStamp,
        date,
        time,
        gYear,
        gYearMonth,
        gMonth,
        gMonthDay,
        gDay,
        duration,
        yearMonthDuration,
        dayTimeDuration,
        hexBinary,
        base64Binary,
      ]);

  static final Map<String, XsdDatatype<Object>> _byLocalName = {
    for (final dt in values) dt.localName: dt,
  };

  /// Looks up a recognized RDF-compatible XSD 1.1 datatype by full IRI slice
  /// `iri.substring(start, end)` without allocating a substring on mismatch.
  static XsdDatatype<Object>? byIri(
    String iri, [
    core.int start = 0,
    core.int? end,
  ]) {
    final resolvedEnd = RangeError.checkValidRange(start, end, iri.length);
    const ns = XsdIris.namespace;
    const nsLen = ns.length;
    if (resolvedEnd - start <= nsLen) {
      return null;
    }
    for (var k = 0; k < nsLen; k++) {
      if (iri.codeUnitAt(start + k) != ns.codeUnitAt(k)) {
        return null;
      }
    }
    return _matchLocalNameSlice(iri, start + nsLen, resolvedEnd);
  }

  /// Looks up a recognized RDF-compatible XSD 1.1 datatype by exact XSD local
  /// name slice `localName.substring(start, end)` (`'string'`, `'NMTOKEN'`,
  /// `'anyURI'`, etc.), returning `null` for unrecognized or excluded XML-only
  /// types (`QName`, `ENTITY`, `ID`, `IDREF`, `NOTATION`, `IDREFS`, `ENTITIES`,
  /// `NMTOKENS`).
  static XsdDatatype<Object>? byLocalName(
    String localName, [
    core.int start = 0,
    core.int? end,
  ]) {
    final resolvedEnd = RangeError.checkValidRange(
      start,
      end,
      localName.length,
    );
    if (start == 0 && resolvedEnd == localName.length) {
      return _byLocalName[localName];
    }
    return _matchLocalNameSlice(localName, start, resolvedEnd);
  }

  static XsdDatatype<Object>? _matchLocalNameSlice(
    String buf,
    core.int start,
    core.int end,
  ) {
    final len = end - start;
    if (len < 3 || len > 18) {
      return null;
    }
    final first = buf.codeUnitAt(start);
    for (final dt in values) {
      final candidate = dt.localName;
      if (candidate.length == len && candidate.codeUnitAt(0) == first) {
        var match = true;
        for (var k = 1; k < len; k++) {
          if (buf.codeUnitAt(start + k) != candidate.codeUnitAt(k)) {
            match = false;
            break;
          }
        }
        if (match) {
          return dt;
        }
      }
    }
    return null;
  }
}
