/// Standalone W3C RDF 1.2 Section 3.7 Graph and Section 4.1 Dataset blank-node
/// isomorphism functions and bounded-backtracking complexity exception.
///
/// Isolated from `package:rdf_dart/rdf_dart.dart` so web (`dart2js`) and
/// WebAssembly (`dart2wasm`) applications that do not import this library
/// retain zero isomorphism solver code in compiled output.
library;

export 'src/isomorphism/solver.dart'
    show
        IsomorphismComplexityException,
        areDatasetsIsomorphic,
        areGraphsIsomorphic,
        findDatasetIsomorphism,
        findGraphIsomorphism;
