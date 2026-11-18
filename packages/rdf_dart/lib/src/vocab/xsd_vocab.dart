import 'package:xsd/xsd.dart' show XsdIris;

import '../model.dart';

/// W3C XML Schema 1.1 (`http://www.w3.org/2001/XMLSchema#`) lazy [IriTerm]
/// vocabulary catalog for all 39 RDF-compatible built-in datatypes.
///
/// Constructs each [IriTerm] lazily from `XsdIris` string constants without
/// referencing `XsdDatatypes`, so accessing `Xsd.*` retains no XSD codec
/// classes in compiled JavaScript or WebAssembly output.
abstract final class Xsd {
  /// `xsd:string`.
  static final IriTerm string = kXsdStringIri;

  /// `xsd:normalizedString`.
  static final IriTerm normalizedString = IriTerm.parse(
    XsdIris.normalizedString,
  );

  /// `xsd:token`.
  static final IriTerm token = IriTerm.parse(XsdIris.token);

  /// `xsd:language`.
  static final IriTerm language = IriTerm.parse(XsdIris.language);

  /// `xsd:NMTOKEN`.
  static final IriTerm nmToken = IriTerm.parse(XsdIris.nmToken);

  /// `xsd:Name`.
  static final IriTerm name = IriTerm.parse(XsdIris.name);

  /// `xsd:NCName`.
  static final IriTerm ncName = IriTerm.parse(XsdIris.ncName);

  /// `xsd:anyURI`.
  static final IriTerm anyUri = IriTerm.parse(XsdIris.anyUri);

  /// `xsd:boolean`.
  static final IriTerm boolean = IriTerm.parse(XsdIris.boolean);

  /// `xsd:decimal`.
  static final IriTerm decimal = IriTerm.parse(XsdIris.decimal);

  /// `xsd:integer`.
  static final IriTerm integer = kXsdIntegerIri;

  /// `xsd:long`.
  static final IriTerm long = IriTerm.parse(XsdIris.long);

  /// `xsd:int`.
  static final IriTerm int = IriTerm.parse(XsdIris.int);

  /// `xsd:short`.
  static final IriTerm short = IriTerm.parse(XsdIris.short);

  /// `xsd:byte`.
  static final IriTerm byte = IriTerm.parse(XsdIris.byte);

  /// `xsd:nonNegativeInteger`.
  static final IriTerm nonNegativeInteger = IriTerm.parse(
    XsdIris.nonNegativeInteger,
  );

  /// `xsd:unsignedLong`.
  static final IriTerm unsignedLong = IriTerm.parse(XsdIris.unsignedLong);

  /// `xsd:unsignedInt`.
  static final IriTerm unsignedInt = IriTerm.parse(XsdIris.unsignedInt);

  /// `xsd:unsignedShort`.
  static final IriTerm unsignedShort = IriTerm.parse(XsdIris.unsignedShort);

  /// `xsd:unsignedByte`.
  static final IriTerm unsignedByte = IriTerm.parse(XsdIris.unsignedByte);

  /// `xsd:positiveInteger`.
  static final IriTerm positiveInteger = IriTerm.parse(XsdIris.positiveInteger);

  /// `xsd:nonPositiveInteger`.
  static final IriTerm nonPositiveInteger = IriTerm.parse(
    XsdIris.nonPositiveInteger,
  );

  /// `xsd:negativeInteger`.
  static final IriTerm negativeInteger = IriTerm.parse(XsdIris.negativeInteger);

  /// `xsd:double`.
  static final IriTerm double = IriTerm.parse(XsdIris.double);

  /// `xsd:float`.
  static final IriTerm float = IriTerm.parse(XsdIris.float);

  /// `xsd:dateTime`.
  static final IriTerm dateTime = IriTerm.parse(XsdIris.dateTime);

  /// `xsd:dateTimeStamp`.
  static final IriTerm dateTimeStamp = IriTerm.parse(XsdIris.dateTimeStamp);

  /// `xsd:date`.
  static final IriTerm date = IriTerm.parse(XsdIris.date);

  /// `xsd:time`.
  static final IriTerm time = IriTerm.parse(XsdIris.time);

  /// `xsd:gYear`.
  static final IriTerm gYear = IriTerm.parse(XsdIris.gYear);

  /// `xsd:gYearMonth`.
  static final IriTerm gYearMonth = IriTerm.parse(XsdIris.gYearMonth);

  /// `xsd:gMonth`.
  static final IriTerm gMonth = IriTerm.parse(XsdIris.gMonth);

  /// `xsd:gMonthDay`.
  static final IriTerm gMonthDay = IriTerm.parse(XsdIris.gMonthDay);

  /// `xsd:gDay`.
  static final IriTerm gDay = IriTerm.parse(XsdIris.gDay);

  /// `xsd:duration`.
  static final IriTerm duration = IriTerm.parse(XsdIris.duration);

  /// `xsd:yearMonthDuration`.
  static final IriTerm yearMonthDuration = IriTerm.parse(
    XsdIris.yearMonthDuration,
  );

  /// `xsd:dayTimeDuration`.
  static final IriTerm dayTimeDuration = IriTerm.parse(XsdIris.dayTimeDuration);

  /// `xsd:hexBinary`.
  static final IriTerm hexBinary = IriTerm.parse(XsdIris.hexBinary);

  /// `xsd:base64Binary`.
  static final IriTerm base64Binary = IriTerm.parse(XsdIris.base64Binary);
}
