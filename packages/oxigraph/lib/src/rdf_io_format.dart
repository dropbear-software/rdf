/// Multi-graph W3C RDF 1.2 dataset serialization formats.
enum RdfDatasetFormat {
  /// Line-oriented W3C RDF 1.2 N-Quads (`application/n-quads`).
  nquads(
    mediaType: 'application/n-quads',
    fileExtensions: <String>['.nq', '.nquads'],
  ),

  /// Prefixed W3C RDF 1.2 TriG (`application/trig`).
  trig(mediaType: 'application/trig', fileExtensions: <String>['.trig']);

  /// Canonical IANA media type for this dataset format.
  final String mediaType;

  /// Recognized lowercase file extensions (including leading `'.'`) mapped by
  /// [tryFromPath].
  final List<String> fileExtensions;

  const RdfDatasetFormat({
    required this.mediaType,
    required this.fileExtensions,
  });

  /// Infers [RdfDatasetFormat] from [path]'s case-insensitive basename
  /// extension, requiring a non-empty filename stem before the extension, or
  /// returns `null` if unrecognized.
  static RdfDatasetFormat? tryFromPath(String path) {
    final lowerBase = _extractBasename(path).toLowerCase();
    for (final format in values) {
      for (final ext in format.fileExtensions) {
        if (lowerBase.length > ext.length && lowerBase.endsWith(ext)) {
          return format;
        }
      }
    }
    return null;
  }
}

/// Single-graph W3C RDF 1.2 serialization formats.
enum RdfGraphFormat {
  /// Line-oriented W3C RDF 1.2 N-Triples (`application/n-triples`).
  ntriples(
    mediaType: 'application/n-triples',
    fileExtensions: <String>['.nt', '.ntriples'],
  ),

  /// Prefixed W3C RDF 1.2 Turtle (`text/turtle`).
  turtle(mediaType: 'text/turtle', fileExtensions: <String>['.ttl', '.turtle']);

  /// Canonical IANA media type for this single-graph format.
  final String mediaType;

  /// Recognized lowercase file extensions (including leading `'.'`) mapped by
  /// [tryFromPath].
  final List<String> fileExtensions;

  const RdfGraphFormat({required this.mediaType, required this.fileExtensions});

  /// Infers [RdfGraphFormat] from [path]'s case-insensitive basename extension,
  /// requiring a non-empty filename stem before the extension, or returns
  /// `null` if unrecognized.
  static RdfGraphFormat? tryFromPath(String path) {
    final lowerBase = _extractBasename(path).toLowerCase();
    for (final format in values) {
      for (final ext in format.fileExtensions) {
        if (lowerBase.length > ext.length && lowerBase.endsWith(ext)) {
          return format;
        }
      }
    }
    return null;
  }
}

/// Package-internal FFI format code tags (`0..3`) matching `rust/src/io.rs`.
int rdfDatasetFormatCode(RdfDatasetFormat format) => switch (format) {
  RdfDatasetFormat.nquads => 0,
  RdfDatasetFormat.trig => 1,
};

/// Package-internal FFI format code tags (`2..3`) matching `rust/src/io.rs`.
int rdfGraphFormatCode(RdfGraphFormat format) => switch (format) {
  RdfGraphFormat.ntriples => 2,
  RdfGraphFormat.turtle => 3,
};

String _extractBasename(String path) {
  var lastSep = -1;
  for (var i = 0; i < path.length; i++) {
    final cu = path.codeUnitAt(i);
    if (cu == 0x2F || cu == 0x5C) {
      lastSep = i;
    }
  }
  return lastSep < 0 ? path : path.substring(lastSep + 1);
}
