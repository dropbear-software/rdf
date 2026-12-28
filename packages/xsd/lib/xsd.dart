/// W3C XML Schema Definition Language (XSD) 1.1 built-in datatype validation,
/// canonicalization, Dart value codecs, value-space identity, partial/timeline
/// ordering, and RDFS set-theoretic datatype relations for RDF 1.1, RDF 1.2,
/// and RDFS 1.2.
library;

export 'src/datatype.dart' show XsdDatatype;
export 'src/ordering.dart' show XsdOrdering;
export 'src/registry.dart' show XsdDatatypes, XsdIris;
export 'src/value_key.dart' show XsdPrimitiveSpace, XsdValueKey;
export 'src/values/xsd_bytes.dart' show XsdBytes;
export 'src/values/xsd_calendar_partials.dart'
    show
        XsdDate,
        XsdGDay,
        XsdGMonth,
        XsdGMonthDay,
        XsdGYear,
        XsdGYearMonth,
        XsdTime;
export 'src/values/xsd_date_time.dart' show XsdDateTime;
export 'src/values/xsd_decimal.dart' show XsdDecimal;
export 'src/values/xsd_duration.dart' show XsdDuration;
