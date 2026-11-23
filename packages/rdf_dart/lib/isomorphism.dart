/// Standalone W3C RDF 1.2 Section 3.7 Graph and Section 4.1 Dataset blank-node
/// isomorphism functions and bounded-backtracking complexity exception.
///
/// Isolated from `package:rdf_dart/rdf_dart.dart` so web (`dart2js`) and
/// WebAssembly (`dart2wasm`) applications that do not import this library
/// retain zero isomorphism solver code in compiled output.
///
/// Use [areDatasetsIsomorphic] and [findDatasetIsomorphism] to compare two
/// in-memory datasets directly (including RDF 1.2 `TripleTerm` and directional
/// `@lang--dir` constructs). To produce a single order-independent Canonical
/// N-Quads byte representation or SHA-256/SHA-384 digest for an RDF 1.1
/// `Dataset`, use `rdfc10` in `package:rdf_dart/canonicalization.dart`.
library;

export 'src/isomorphism/solver.dart'
    show
        IsomorphismComplexityException,
        areDatasetsIsomorphic,
        areGraphsIsomorphic,
        findDatasetIsomorphism,
        findGraphIsomorphism;
