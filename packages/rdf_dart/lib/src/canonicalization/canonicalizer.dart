import 'dart:convert';
import 'dart:typed_data';

import '../codec/canonical_writer.dart';
import '../dataset.dart';
import '../diagnostics.dart';
import '../graph.dart';
import '../model.dart';
import 'canonicalization_types.dart';
import 'code_point_order.dart';
import 'identifier_issuer.dart';
import 'multiset_permutation.dart';

/// Default W3C RDFC-1.0 canonicalizer (`SHA-256`, bounded work and recursion
/// depth).
const RdfCanonicalizer rdfc10 = RdfCanonicalizer();

/// Converts RDF 1.1 [Dataset] instances into W3C RDFC-1.0 Canonical N-Quads.
///
/// Extends `dart:convert` [Converter] so callers can invoke [convert] for
/// one-shot string output, [canonicalize] when inspecting blank-node identifier
/// maps ([CanonicalizedDataset]), [encodeTo] for `StringSink` writing, or
/// `.fuse(utf8.encoder)` for chunked UTF-8 byte streaming.
///
/// Enforces strict RDF 1.1 dataset conformance (throwing
/// [CanonicalizationProfileException] on RDF 1.2 [TripleTerm] or directional
/// `@lang--dir` literals) and deterministic dataset-poisoning bounds
/// ([maxWorkSteps] and [maxRecursionDepth], throwing
/// [CanonicalizationComplexityException]) without mutating the input [Dataset]
/// or materializing secondary `POS`/`OSP` indexes on its graphs.
final class RdfCanonicalizer extends Converter<Dataset, String> {
  /// Default maximum cumulative N-degree work steps (`100,000`) permitted per
  /// dataset canonicalization call.
  static const int defaultMaxWorkSteps = 100000;

  /// Default maximum active N-degree recursion depth (`512`) permitted on the
  /// heap-allocated frame stack.
  static const int defaultMaxRecursionDepth = 512;

  /// Cryptographic digest strategy (`SHA-256` by default).
  final RdfHashAlgorithm hashAlgorithm;

  /// Maximum cumulative N-degree work steps (frame pushes, related-blank-node
  /// digests, and distinct multiset permutations) permitted per call.
  final int maxWorkSteps;

  /// Maximum active N-degree gossip-path recursion depth permitted per call.
  final int maxRecursionDepth;

  /// Creates an [RdfCanonicalizer].
  ///
  /// Both [maxWorkSteps] and [maxRecursionDepth] must be strictly positive
  /// (`> 0`).
  const RdfCanonicalizer({
    this.hashAlgorithm = RdfHashAlgorithm.sha256,
    this.maxWorkSteps = defaultMaxWorkSteps,
    this.maxRecursionDepth = defaultMaxRecursionDepth,
  });

  void _validateBounds() {
    if (maxWorkSteps <= 0) {
      throw RangeError.value(
        maxWorkSteps,
        'maxWorkSteps',
        'Must be greater than 0.',
      );
    }
    if (maxRecursionDepth <= 0) {
      throw RangeError.value(
        maxRecursionDepth,
        'maxRecursionDepth',
        'Must be greater than 0.',
      );
    }
  }

  /// Canonicalizes [dataset] per W3C RDFC-1.0 and returns the sorted Canonical
  /// N-Quads document alongside input and issued blank-node identifier maps.
  ///
  /// Throws [RangeError] if [maxWorkSteps] or [maxRecursionDepth] is `<= 0`.
  /// Throws [CanonicalizationProfileException] on the first non-RDF-1.1 quad.
  /// Throws [CanonicalizationComplexityException] if [maxWorkSteps] or
  /// [maxRecursionDepth] is exceeded.
  CanonicalizedDataset canonicalize(Dataset dataset) {
    _validateBounds();
    final state = _runCanonicalization(dataset);
    if (state.sortedLines.isEmpty) {
      return createCanonicalizedDataset(
        canonicalNQuads: '',
        quadCount: 0,
        blankNodeLabels: const <BlankNode, String>{},
        inputBlankNodeIdentifierMap: const <BlankNode, String>{},
        issuedIdentifiersMap: const <String, String>{},
      );
    }

    final canonicalNQuads = state.sortedLines.join();
    final nodes = state.nodesByDenseId;
    final issuer = state.canonicalIssuer;
    if (nodes.isEmpty || issuer == null) {
      return createCanonicalizedDataset(
        canonicalNQuads: canonicalNQuads,
        quadCount: state.sortedLines.length,
        blankNodeLabels: const <BlankNode, String>{},
        inputBlankNodeIdentifierMap: const <BlankNode, String>{},
        issuedIdentifiersMap: const <String, String>{},
      );
    }

    final bCount = nodes.length;
    final inputIds = buildInputBlankNodeIdentifiers(nodes);
    final blankNodeLabels = <BlankNode, String>{
      for (var id = 0; id < bCount; id++) nodes[id]: issuer.lookup(id)!,
    };
    final inputBlankNodeIdentifierMap = <BlankNode, String>{
      for (var id = 0; id < bCount; id++) nodes[id]: inputIds[id],
    };
    final issuedIdentifiersMap = <String, String>{
      for (final id in issuer.issuedDenseIds) inputIds[id]: issuer.lookup(id)!,
    };

    return createCanonicalizedDataset(
      canonicalNQuads: canonicalNQuads,
      quadCount: state.sortedLines.length,
      blankNodeLabels: blankNodeLabels,
      inputBlankNodeIdentifierMap: inputBlankNodeIdentifierMap,
      issuedIdentifiersMap: issuedIdentifiersMap,
    );
  }

  /// Converts [input] into a globally sorted W3C Canonical N-Quads string
  /// without allocating blank-node inspection maps.
  @override
  String convert(Dataset input) {
    _validateBounds();
    final state = _runCanonicalization(input);
    if (state.sortedLines.isEmpty) {
      return '';
    }
    return state.sortedLines.join();
  }

  /// Canonicalizes [dataset] and writes the sorted Canonical N-Quads lines to
  /// [out] without allocating blank-node inspection maps.
  ///
  /// Exception-atomic: nothing is written to [out] if validation or complexity
  /// bounds fail.
  void encodeTo(Dataset dataset, StringSink out) {
    _validateBounds();
    final state = _runCanonicalization(dataset);
    final lines = state.sortedLines;
    for (var i = 0; i < lines.length; i++) {
      out.write(lines[i]);
    }
  }

  /// Starts a single-dataset chunked conversion forwarding ~32 KB string
  /// batches to [sink].
  ///
  /// Throws [RangeError] eagerly if [maxWorkSteps] or [maxRecursionDepth] is
  /// `<= 0`. Throws [StateError] if `add` is called more than once or after
  /// `close`.
  @override
  Sink<Dataset> startChunkedConversion(Sink<String> sink) {
    _validateBounds();
    return SingleValueEncoderSink<Dataset>(
      sink,
      encodeTo,
      encoderName: 'RdfCanonicalizer',
      valueTypeName: 'Dataset',
    );
  }

  _CanonicalizationOutput _runCanonicalization(Dataset dataset) {
    // W3C RDFC-1.0 §4.4 Step 2: Single pass over `dataset.quads` performing
    // fail-fast RDF 1.1 validation, non-InMemoryDataset Set<Quad>
    // deduplication, dense BlankNode ID indexing, and mention-set partitioning.
    final seenQuads = dataset is! InMemoryDataset ? <Quad>{} : null;
    final quads = <Quad>[];
    final denseIdOf = <BlankNode, int>{};
    final nodesByDenseId = <BlankNode>[];
    final blankNodeToQuads = <List<Quad>>[];
    final multiBlankNodeQuads = <List<Quad>>[];

    int registerBlankNode(BlankNode node) {
      final existing = denseIdOf[node];
      if (existing != null) {
        return existing;
      }
      final id = nodesByDenseId.length;
      denseIdOf[node] = id;
      nodesByDenseId.add(node);
      blankNodeToQuads.add(<Quad>[]);
      multiBlankNodeQuads.add(<Quad>[]);
      return id;
    }

    for (final quad in dataset.quads) {
      final obj = quad.object;
      if (obj is TripleTerm) {
        throw CanonicalizationProfileException(
          RdfVersionProfile.rdf12,
          formatDiagnosticExcerpt(quad.toString()),
        );
      }
      if (obj is Literal && obj.baseDirection != null) {
        throw CanonicalizationProfileException(
          RdfVersionProfile.rdf12Basic,
          formatDiagnosticExcerpt(quad.toString()),
        );
      }

      if (seenQuads != null && !seenQuads.add(quad)) {
        continue;
      }
      quads.add(quad);

      var id0 = -1;
      var id1 = -1;
      var id2 = -1;
      var distinctCount = 0;

      final subj = quad.subject;
      if (subj is BlankNode) {
        id0 = registerBlankNode(subj);
        distinctCount = 1;
      }
      if (obj is BlankNode) {
        final oid = registerBlankNode(obj);
        if (oid != id0) {
          if (distinctCount == 0) {
            id0 = oid;
          } else {
            id1 = oid;
          }
          distinctCount++;
        }
      }
      final gName = quad.graphName;
      if (gName is BlankNode) {
        final gid = registerBlankNode(gName);
        if (gid != id0 && gid != id1) {
          if (distinctCount == 0) {
            id0 = gid;
          } else if (distinctCount == 1) {
            id1 = gid;
          } else {
            id2 = gid;
          }
          distinctCount++;
        }
      }

      if (distinctCount >= 1) {
        blankNodeToQuads[id0].add(quad);
        if (distinctCount >= 2) {
          blankNodeToQuads[id1].add(quad);
          multiBlankNodeQuads[id0].add(quad);
          multiBlankNodeQuads[id1].add(quad);
          if (distinctCount == 3) {
            blankNodeToQuads[id2].add(quad);
            multiBlankNodeQuads[id2].add(quad);
          }
        }
      }
    }

    if (quads.isEmpty) {
      return const _CanonicalizationOutput(
        sortedLines: <String>[],
        nodesByDenseId: <BlankNode>[],
        canonicalIssuer: null,
      );
    }

    final lineBuf = StringBuffer();
    final bCount = nodesByDenseId.length;
    if (bCount == 0) {
      final groundLines = List<String>.generate(quads.length, (i) {
        lineBuf.clear();
        writeCanonicalQuad(lineBuf, quads[i], _unreachableBlankNode);
        return lineBuf.toString();
      }, growable: false);
      sortStringsByCodePoints(groundLines);
      return _CanonicalizationOutput(
        sortedLines: groundLines,
        nodesByDenseId: const <BlankNode>[],
        canonicalIssuer: null,
      );
    }

    // W3C RDFC-1.0 §4.4 Step 3 & §4.6: Hash First Degree Quads.
    final firstDegreeHashes = List<String>.filled(bCount, '');
    final hashToBlankNodes = <String, List<int>>{};

    for (var focusId = 0; focusId < bCount; focusId++) {
      final focusNode = nodesByDenseId[focusId];
      final mentionQuads = blankNodeToQuads[focusId];
      final lines = List<String>.generate(mentionQuads.length, (i) {
        lineBuf.clear();
        writeCanonicalQuad(
          lineBuf,
          mentionQuads[i],
          (b) => identical(b, focusNode) ? 'a' : 'z',
        );
        return lineBuf.toString();
      }, growable: false);
      sortStringsByCodePoints(lines);
      final hash = hashAlgorithm.hashUtf8(lines.join());
      firstDegreeHashes[focusId] = hash;
      (hashToBlankNodes[hash] ??= <int>[]).add(focusId);
    }

    // W3C RDFC-1.0 §4.4 Step 4: Canonically label unique first-degree hashes
    // in Unicode scalar code-point order.
    final canonicalIssuer = IdentifierIssuer('c14n');
    final sortedHashes = hashToBlankNodes.keys.toList(growable: false);
    sortStringsByCodePoints(sortedHashes);

    final sharedBuckets = <List<int>>[];
    for (var i = 0; i < sortedHashes.length; i++) {
      final bucket = hashToBlankNodes[sortedHashes[i]]!;
      if (bucket.length == 1) {
        canonicalIssuer.issue(bucket[0]);
      } else {
        sharedBuckets.add(bucket);
      }
    }

    // W3C RDFC-1.0 §4.4 Step 5 & §4.8: Hash N-Degree Quads over shared buckets.
    if (sharedBuckets.isNotEmpty) {
      final engine = _NDegreeEngine(
        hashAlgorithm: hashAlgorithm,
        maxWorkSteps: maxWorkSteps,
        maxRecursionDepth: maxRecursionDepth,
        denseIdOf: denseIdOf,
        multiBlankNodeQuads: multiBlankNodeQuads,
        firstDegreeHashes: firstDegreeHashes,
        canonicalIssuer: canonicalIssuer,
      );

      for (var bIdx = 0; bIdx < sharedBuckets.length; bIdx++) {
        final bucket = sharedBuckets[bIdx];
        final hashPathList = <_HashPathEntry>[];
        for (var i = 0; i < bucket.length; i++) {
          final n = bucket[i];
          if (canonicalIssuer.hasIssued(n)) {
            continue;
          }
          final tempIssuer = IdentifierIssuer('b')..issue(n);
          final (ndHash, chosenIssuer) = engine.run(n, tempIssuer);
          hashPathList.add(
            _HashPathEntry(ndHash, chosenIssuer, hashPathList.length),
          );
        }
        hashPathList.sort((a, b) {
          final cmp = compareCodePoints(a.hash, b.hash);
          return cmp != 0 ? cmp : a.insertionIndex.compareTo(b.insertionIndex);
        });
        for (var i = 0; i < hashPathList.length; i++) {
          for (final existingId in hashPathList[i].issuer.issuedDenseIds) {
            canonicalIssuer.issue(existingId);
          }
        }
      }
    }

    // W3C RDFC-1.0 §4.4 Step 7 & §5: Serialize canonical quads and sort lines
    // in Unicode scalar code-point order.
    final finalLines = List<String>.generate(quads.length, (i) {
      lineBuf.clear();
      writeCanonicalQuad(
        lineBuf,
        quads[i],
        (b) => canonicalIssuer.lookup(denseIdOf[b]!)!,
      );
      return lineBuf.toString();
    }, growable: false);
    sortStringsByCodePoints(finalLines);

    return _CanonicalizationOutput(
      sortedLines: finalLines,
      nodesByDenseId: nodesByDenseId,
      canonicalIssuer: canonicalIssuer,
    );
  }
}

// Coverage note: unreachable because ground fast-path executes only when zero
// BlankNode terms exist in any quad.
String _unreachableBlankNode(BlankNode _) => ''; // coverage:ignore-line

final class _CanonicalizationOutput {
  final List<String> sortedLines;
  final List<BlankNode> nodesByDenseId;
  final IdentifierIssuer? canonicalIssuer;

  const _CanonicalizationOutput({
    required this.sortedLines,
    required this.nodesByDenseId,
    required this.canonicalIssuer,
  });
}

final class _HashPathEntry {
  final String hash;
  final IdentifierIssuer issuer;
  final int insertionIndex;

  const _HashPathEntry(this.hash, this.issuer, this.insertionIndex);
}

final class _NDegreeEngine {
  final RdfHashAlgorithm hashAlgorithm;
  final int maxWorkSteps;
  final int maxRecursionDepth;
  final Map<BlankNode, int> denseIdOf;
  final List<List<Quad>> multiBlankNodeQuads;
  final List<String> firstDegreeHashes;
  final IdentifierIssuer canonicalIssuer;

  int _workSteps = 0;

  _NDegreeEngine({
    required this.hashAlgorithm,
    required this.maxWorkSteps,
    required this.maxRecursionDepth,
    required this.denseIdOf,
    required this.multiBlankNodeQuads,
    required this.firstDegreeHashes,
    required this.canonicalIssuer,
  });

  void _chargeStep() {
    _workSteps++;
    if (_workSteps > maxWorkSteps) {
      throw CanonicalizationComplexityException(
        'maxWorkSteps',
        maxWorkSteps,
        _workSteps,
      );
    }
  }

  /// W3C RDFC-1.0 §4.7: Hash Related Blank Node (`#hrbn.1`–`#hrbn.5`).
  String _hashRelatedBlankNode(
    int relatedId,
    Quad quad,
    IdentifierIssuer issuer,
    String position,
  ) {
    final buf = StringBuffer(position);
    if (position != 'g') {
      buf
        ..writeCharCode(0x3C) // '<'
        ..write(quad.predicate.value)
        ..writeCharCode(0x3E); // '>'
    }
    final canonicalId = canonicalIssuer.lookup(relatedId);
    if (canonicalId != null) {
      buf
        ..write('_:')
        ..write(canonicalId);
    } else {
      final tempId = issuer.lookup(relatedId);
      if (tempId != null) {
        buf
          ..write('_:')
          ..write(tempId);
      } else {
        buf.write(firstDegreeHashes[relatedId]);
      }
    }
    return hashAlgorithm.hashUtf8(buf.toString());
  }

  _NQuadsFrame _createFrame(int focusId, IdentifierIssuer issuer) {
    _chargeStep();
    final hn = <String, List<int>>{};
    final quads = multiBlankNodeQuads[focusId];
    for (var i = 0; i < quads.length; i++) {
      final quad = quads[i];
      final subj = quad.subject;
      if (subj is BlankNode) {
        final relatedId = denseIdOf[subj]!;
        if (relatedId != focusId) {
          _chargeStep();
          final h = _hashRelatedBlankNode(relatedId, quad, issuer, 's');
          (hn[h] ??= <int>[]).add(relatedId);
        }
      }
      final obj = quad.object;
      if (obj is BlankNode) {
        final relatedId = denseIdOf[obj]!;
        if (relatedId != focusId) {
          _chargeStep();
          final h = _hashRelatedBlankNode(relatedId, quad, issuer, 'o');
          (hn[h] ??= <int>[]).add(relatedId);
        }
      }
      final gName = quad.graphName;
      if (gName is BlankNode) {
        final relatedId = denseIdOf[gName]!;
        if (relatedId != focusId) {
          _chargeStep();
          final h = _hashRelatedBlankNode(relatedId, quad, issuer, 'g');
          (hn[h] ??= <int>[]).add(relatedId);
        }
      }
    }

    final relatedHashes = hn.keys.toList(growable: false);
    sortStringsByCodePoints(relatedHashes);
    final buckets = List<Int32List>.generate(
      relatedHashes.length,
      (i) => Int32List.fromList(hn[relatedHashes[i]]!)..sort(),
      growable: false,
    );

    return _NQuadsFrame(
      issuer: issuer,
      relatedHashes: relatedHashes,
      buckets: buckets,
    );
  }

  /// W3C RDFC-1.0 §4.8: Iterative frame-stack `Hash N-Degree Quads`
  /// (`#hndq.1`–`#hndq.6`) running in `O(1)` native Dart call-stack space.
  (String, IdentifierIssuer) run(int rootId, IdentifierIssuer rootIssuer) {
    final frames = <_NQuadsFrame>[_createFrame(rootId, rootIssuer)];
    (String, IdentifierIssuer)? pendingChildResult;

    while (true) {
      final frame = frames.last;

      if (frame.inRecursionLoop) {
        final (childHash, childIssuer) = pendingChildResult!;
        pendingChildResult = null;

        final related = frame.recursionList![frame.recursionIndex];
        final issuedId = frame.issuerCopy!.issue(related);
        frame.pathBuf!
          ..write('_:')
          ..write(issuedId)
          ..writeCharCode(0x3C) // '<'
          ..write(childHash)
          ..writeCharCode(0x3E); // '>'
        frame.issuerCopy = childIssuer;

        final currentPath = frame.pathBuf!.toString();
        final chosen = frame.chosenPath;
        if (chosen != null &&
            currentPath.length >= chosen.length &&
            compareCodePoints(currentPath, chosen) > 0) {
          frame.inRecursionLoop = false;
          continue;
        }

        frame.recursionIndex++;
        if (frame.recursionIndex < frame.recursionList!.length) {
          if (frames.length >= maxRecursionDepth) {
            throw CanonicalizationComplexityException(
              'maxRecursionDepth',
              maxRecursionDepth,
              frames.length + 1,
            );
          }
          frames.add(
            _createFrame(
              frame.recursionList![frame.recursionIndex],
              frame.issuerCopy!,
            ),
          );
          continue;
        }

        if (chosen == null || compareCodePoints(currentPath, chosen) < 0) {
          frame.chosenPath = currentPath;
          frame.chosenIssuer = frame.issuerCopy;
        }
        frame.inRecursionLoop = false;
        continue;
      }

      if (frame.bucketIndex >= frame.relatedHashes.length) {
        final resultHash = hashAlgorithm.hashUtf8(frame.dataToHash.toString());
        final resultIssuer = frame.issuer;
        frames.removeLast();
        if (frames.isEmpty) {
          return (resultHash, resultIssuer);
        }
        pendingChildResult = (resultHash, resultIssuer);
        continue;
      }

      if (!frame.bucketStarted) {
        frame.dataToHash.write(frame.relatedHashes[frame.bucketIndex]);
        frame.chosenPath = null;
        frame.chosenIssuer = null;
        frame.firstPerm = true;
        frame.bucketStarted = true;
      }

      final perm = frame.buckets[frame.bucketIndex];
      if (frame.firstPerm) {
        frame.firstPerm = false;
      } else if (!nextMultisetPermutation(perm)) {
        frame.dataToHash.write(frame.chosenPath!);
        frame.issuer = frame.chosenIssuer!;
        frame.bucketStarted = false;
        frame.bucketIndex++;
        continue;
      }

      // #hndq.5.4: Evaluate current distinct multiset permutation.
      _chargeStep();
      final issuerCopy = frame.issuer.copy();
      final pathBuf = StringBuffer();
      final recursionList = <int>[];
      var pruned = false;

      for (var i = 0; i < perm.length; i++) {
        final related = perm[i];
        final canonicalId = canonicalIssuer.lookup(related);
        if (canonicalId != null) {
          pathBuf
            ..write('_:')
            ..write(canonicalId);
        } else {
          if (!issuerCopy.hasIssued(related)) {
            recursionList.add(related);
          }
          pathBuf
            ..write('_:')
            ..write(issuerCopy.issue(related));
        }

        final chosen = frame.chosenPath;
        if (chosen != null && pathBuf.length >= chosen.length) {
          final currentPath = pathBuf.toString();
          if (compareCodePoints(currentPath, chosen) > 0) {
            pruned = true;
            break;
          }
        }
      }

      if (pruned) {
        continue;
      }

      if (recursionList.isEmpty) {
        final finalPath = pathBuf.toString();
        final chosen = frame.chosenPath;
        if (chosen == null || compareCodePoints(finalPath, chosen) < 0) {
          frame.chosenPath = finalPath;
          frame.chosenIssuer = issuerCopy;
        }
        continue;
      }

      if (frames.length >= maxRecursionDepth) {
        throw CanonicalizationComplexityException(
          'maxRecursionDepth',
          maxRecursionDepth,
          frames.length + 1,
        );
      }
      frame.issuerCopy = issuerCopy;
      frame.pathBuf = pathBuf;
      frame.recursionList = recursionList;
      frame.recursionIndex = 0;
      frame.inRecursionLoop = true;
      frames.add(_createFrame(recursionList[0], issuerCopy));
    }
  }
}

final class _NQuadsFrame {
  IdentifierIssuer issuer;
  final List<String> relatedHashes;
  final List<Int32List> buckets;
  final StringBuffer dataToHash = StringBuffer();

  int bucketIndex = 0;
  bool bucketStarted = false;
  bool firstPerm = true;
  String? chosenPath;
  IdentifierIssuer? chosenIssuer;

  bool inRecursionLoop = false;
  IdentifierIssuer? issuerCopy;
  StringBuffer? pathBuf;
  List<int>? recursionList;
  int recursionIndex = 0;

  _NQuadsFrame({
    required this.issuer,
    required this.relatedHashes,
    required this.buckets,
  });
}
