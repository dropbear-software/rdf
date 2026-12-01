/// W3C Resource Description Framework (RDF) 1.2 in-memory data model, standard
/// `rdf:`, `rdfs:`, and `xsd:` vocabulary catalogs, and synchronous indexed
/// `Graph` and `Dataset` collections.
library;

export 'package:iri/iri.dart';
export 'package:xsd/xsd.dart';

export 'src/dataset.dart'
    show
        AllGraphsTarget,
        Dataset,
        DefaultGraphTarget,
        GraphTarget,
        InMemoryDataset,
        NamedGraphTarget,
        UnmodifiableDatasetView;
export 'src/diagnostics.dart'
    show
        findUnpairedSurrogateOffset,
        formatDiagnosticExcerpt,
        writeNTriplesString;
export 'src/graph.dart'
    show Graph, InMemoryGraph, RdfVersionProfile, UnmodifiableGraphView;
export 'src/language_tag.dart' show BaseDirection, LanguageTag;
export 'src/model.dart'
    show
        BlankNode,
        IriTerm,
        Literal,
        Quad,
        RdfGraphName,
        RdfSubject,
        RdfTerm,
        Triple,
        TripleTerm;
export 'src/vocab/iris.dart' show RdfIris, RdfsIris;
export 'src/vocab/rdf_vocab.dart' show Rdf;
export 'src/vocab/rdfs_vocab.dart' show Rdfs;
export 'src/vocab/xsd_vocab.dart' show Xsd;
