/// Standalone tree-shakeable W3C RDF Dataset Canonicalization 1.0 (`RDFC-1.0`)
/// implementation (`application/n-quads`).
///
/// Import this library alongside `package:rdf_dart/rdf_dart.dart` to convert
/// RDF 1.1 `Dataset` instances into deterministic, order-independent W3C
/// Canonical N-Quads strings (`rdfc10.convert(dataset)`), UTF-8 byte streams
/// (`rdfc10.fuse(utf8.encoder)`), or [CanonicalizedDataset] results exposing
/// input-to-canonical blank-node identifier mappings
/// (`rdfc10.canonicalize(dataset)`).
///
/// ### Scope, Normalization, and Complexity Bounds
///
/// * **RDF 1.1 Dataset Scope:** W3C `RDFC-1.0` is defined strictly over RDF 1.1
///   datasets. Datasets containing RDF 1.2 quoted `TripleTerm`s or directional
///   language-tagged literals (`@lang--dir`) fail fast with
///   [CanonicalizationProfileException].
/// * **Canonical N-Quads Language Normalization:** Per W3C `RDFC-1.0` §4.6 and
///   §5, language tags are normalized to lowercase ASCII (`"chat"@FR` ->
///   `"chat"@fr`) before hashing and final line sorting.
/// * **Complexity Quotas:** [RdfCanonicalizer] executes `Hash N-Degree Quads`
///   on a heap-allocated frame stack (`O(1)` native call stack) guarded by
///   [RdfCanonicalizer.maxWorkSteps] (`100,000` default) and
///   [RdfCanonicalizer.maxRecursionDepth] (`512` default), throwing
///   [CanonicalizationComplexityException] on adversarial poison datasets.
///   Callers canonicalizing large trusted homogeneous RDF Collections (`@list`
///   ladders) or tens of thousands of symmetric blank-node records can raise
///   both limits via the [RdfCanonicalizer] constructor.
/// * **Relationship to `nquads.dart` and `isomorphism.dart`:** Unlike
///   `nquads.encode` in `package:rdf_dart/nquads.dart` (which formats
///   statements in iteration order using encounter-order blank-node labels),
///   [rdfc10] assigns cryptographic `_:c14n*` blank-node identifiers and sorts
///   all output lines in Unicode scalar code-point order so any two isomorphic
///   RDF 1.1 datasets produce identical bytes. For pairwise in-memory
///   equivalence over RDF 1.2 datasets containing `TripleTerm`s or
///   `@lang--dir`, use `areDatasetsIsomorphic` in
///   `package:rdf_dart/isomorphism.dart`.
library;

export 'src/canonicalization/canonicalization_types.dart'
    show
        CanonicalizationComplexityException,
        CanonicalizationProfileException,
        CanonicalizedDataset,
        RdfDigestFunction,
        RdfHashAlgorithm;
export 'src/canonicalization/canonicalizer.dart' show RdfCanonicalizer, rdfc10;
