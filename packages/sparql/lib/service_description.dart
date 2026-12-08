/// Transport-free W3C SPARQL 1.2 Service Description vocabularies ([Sd],
/// [SparqlVersions], [W3cFormats], [W3cEntailmentRegimes], [Owl2Profiles], and
/// their `const String` `*Iris` companions) and the flat
/// [buildSparqlServiceDescription] RDF `Graph` factory.
///
/// Compiles with zero dependency on `package:http`, `package:http_parser`, HTTP
/// clients or server handlers, `.srj` codecs, or RDF text parsers/serializers.
/// Pass the resulting `Graph` (or a `Graph` decoded from a static `.ttl` file)
/// to `SparqlHttpHandler(serviceDescription: ...)` in
/// `package:sparql/protocol_server.dart`.
///
/// {@canonicalFor service_description_builder.buildSparqlServiceDescription}
/// {@canonicalFor service_description_vocab.Owl2ProfileIris}
/// {@canonicalFor service_description_vocab.Owl2Profiles}
/// {@canonicalFor service_description_vocab.Sd}
/// {@canonicalFor service_description_vocab.SdIris}
/// {@canonicalFor service_description_vocab.SparqlVersionIris}
/// {@canonicalFor service_description_vocab.SparqlVersions}
/// {@canonicalFor service_description_vocab.W3cEntailmentRegimeIris}
/// {@canonicalFor service_description_vocab.W3cEntailmentRegimes}
/// {@canonicalFor service_description_vocab.W3cFormatIris}
/// {@canonicalFor service_description_vocab.W3cFormats}
library;

import 'src/service_description/service_description_builder.dart';
import 'src/service_description/service_description_vocab.dart';

export 'src/service_description/service_description_builder.dart'
    show buildSparqlServiceDescription;
export 'src/service_description/service_description_vocab.dart'
    show
        Owl2ProfileIris,
        Owl2Profiles,
        Sd,
        SdIris,
        SparqlVersionIris,
        SparqlVersions,
        W3cEntailmentRegimeIris,
        W3cEntailmentRegimes,
        W3cFormatIris,
        W3cFormats;
