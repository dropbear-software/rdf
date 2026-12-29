/// Forward-compatible immutable Abstract Syntax Tree (AST) for compiled W3C
/// SHACL 1.2 shapes graphs and node expressions.
///
/// Type sealing follows the W3C SHACL 1.2 specification suite's closed-vs.-open
/// grammar boundary so companion extension profiles (`Node Expressions`,
/// `Dynamic SHACL`, `Inference Rules`, and `SPARQL-Related Features`) remain
/// additive without breaking exhaustive `switch` expressions:
///
/// * **Closed Core grammars (`sealed`):** [Shape] ([NodeShape] |
///   [PropertyShape]) and the 7-operator property-path algebra [ShaclPath].
/// * **Extensible hook contracts (`abstract interface class`):**
///   [ShaclConstraint], [ShaclTarget], [ShaclNodeExpression], and
///   [ShaclSourceConstraint].
///
/// Because SHACL shapes graphs permit cyclic shape-to-shape references
/// (`sh:node`, `sh:property`, `sh:or`, `sh:condition`, `sh:targetWhere`),
/// [NodeShape] and [PropertyShape] are allocated as identity-stable shells via
/// [createNodeShapeShell] and [createPropertyShapeShell] before their compiled
/// expressions, targets, conditions, constraints, and static-analysis metadata
/// are sealed via [sealShapeExpressions], [sealCompiledShape], and
/// [sealShapeAnalysis].
library;

import 'package:rdf_dart/rdf_dart.dart';

import '../diagnostics.dart';
import '../quotas.dart';
import '../vocab/shacl_vocab.dart';
import '../vocab/shnex_vocab.dart';

/// canonical `"true"` boolean literal used to test strict SHACL boolean flags.
final Literal _kTrueBooleanLiteral = Literal.boolean(true);

/// Compile-time options controlling resource ceilings, non-fatal warnings, and
/// Dynamic SHACL support during `ShapesGraph.compile`.
///
/// When only SHACL 1.2 Core constraints are needed, prefer
/// `ShapesGraph.compileCore` so JavaScript and WebAssembly compilers can omit
/// the Node Expressions and cryptographic hash libraries.
final class CompileOptions {
  /// Creates compile-time options for `ShapesGraph.compile`.
  const CompileOptions({
    this.quotas = ShaclQuotas.defaults,
    this.onWarning,
    this.enableDynamicShacl = true,
  });

  /// The resource ceilings enforced while compiling the shapes graph.
  final ShaclQuotas quotas;

  /// An optional callback invoked synchronously with non-fatal compile-time
  /// [ShaclWarning] diagnostics.
  final ShaclWarningCallback? onWarning;

  /// Whether blank-node node expressions are permitted inside eligible SHACL
  /// 1.2 Core constraint parameter slots (W3C SHACL 1.2 Node Expressions §8).
  ///
  /// Defaults to `true`. When `false`, expression-valued Core constraint
  /// parameters fail compilation with `ShaclUnsupportedProfileException`.
  final bool enableDynamicShacl;
}

/// Extensible SHACL 1.2 validation result severity wrapper around an [IriTerm].
///
/// Covers all five W3C SHACL 1.2 built-in severity individuals ([violation],
/// [warning], [info], [debug], and [trace]) as well as arbitrary domain-specific
/// custom severity IRIs via [ShaclSeverity.custom].
final class ShaclSeverity {
  /// Wraps a built-in or custom severity [iri].
  const ShaclSeverity.custom(this.iri);

  /// Underlying RDF [IriTerm] identifying this severity (`sh:Violation`,
  /// `sh:Warning`, `sh:Info`, `sh:Debug`, `sh:Trace`, or a custom IRI).
  final IriTerm iri;

  /// `sh:Violation`.
  static final ShaclSeverity violation = ShaclSeverity.custom(
    Shacl.severityViolation,
  );

  /// `sh:Warning`.
  static final ShaclSeverity warning = ShaclSeverity.custom(
    Shacl.severityWarning,
  );

  /// `sh:Info`.
  static final ShaclSeverity info = ShaclSeverity.custom(Shacl.severityInfo);

  /// SHACL 1.2 `sh:Debug`.
  static final ShaclSeverity debug = ShaclSeverity.custom(Shacl.severityDebug);

  /// SHACL 1.2 `sh:Trace`.
  static final ShaclSeverity trace = ShaclSeverity.custom(Shacl.severityTrace);

  /// Default SHACL 1.2 Core §6.9.1.2 disallowed severity set
  /// (`{sh:Violation, sh:Warning, sh:Info}`).
  static final Set<ShaclSeverity> defaultDisallowed =
      Set<ShaclSeverity>.unmodifiable(<ShaclSeverity>{
        violation,
        warning,
        info,
      });

  /// SHACL 1.0-compatible disallowed severity preset (`{sh:Violation}`).
  static final Set<ShaclSeverity> violationsOnly =
      Set<ShaclSeverity>.unmodifiable(<ShaclSeverity>{violation});

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is ShaclSeverity && iri == other.iri);

  @override
  int get hashCode => iri.hashCode;

  @override
  String toString() => 'ShaclSeverity(<${scrubDiagnosticIri(iri.iri)}>)';
}

/// Returns the canonical [ShaclSeverity] singleton when [iri] matches one of
/// the five built-in SHACL 1.2 severities, or wraps [iri] via
/// [ShaclSeverity.custom] otherwise.
ShaclSeverity resolveShaclSeverity(IriTerm iri) {
  if (iri == Shacl.severityViolation) {
    return ShaclSeverity.violation;
  }
  if (iri == Shacl.severityWarning) {
    return ShaclSeverity.warning;
  }
  if (iri == Shacl.severityInfo) {
    return ShaclSeverity.info;
  }
  if (iri == Shacl.severityDebug) {
    return ShaclSeverity.debug;
  }
  if (iri == Shacl.severityTrace) {
    return ShaclSeverity.trace;
  }
  return ShaclSeverity.custom(iri);
}

/// Common interface for compiled W3C SHACL 1.2 node expressions.
///
/// Constant expressions ([IriNodeExpression], [LiteralNodeExpression],
/// [TripleTermNodeExpression]) and empty blank-node expressions
/// ([EmptyNodeExpression]) can be constructed directly; composite `shnex:*`,
/// `sparql:*`, and custom function expressions are produced by
/// `ShapesGraph.compile` or `ShapesGraph.compileExpression`.
abstract interface class ShaclNodeExpression {
  /// The W3C SHACL 1.2 function IRI identifying this node expression's operator.
  IriTerm get functionIri;
}

/// SHACL 1.2 Core constant IRI node expression (`sh:IRIExpression`).
final class IriNodeExpression implements ShaclNodeExpression {
  /// Creates a constant [IriNodeExpression] producing [iri].
  const IriNodeExpression(this.iri);

  /// Constant [IriTerm] yielded by this expression.
  final IriTerm iri;

  @override
  IriTerm get functionIri => Shacl.iriExpression;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IriNodeExpression && iri == other.iri);

  @override
  int get hashCode => iri.hashCode;

  @override
  String toString() => 'IriNodeExpression(${scrubDiagnosticTerm(iri)})';
}

/// SHACL 1.2 Core constant literal node expression (`sh:LiteralExpression`).
final class LiteralNodeExpression implements ShaclNodeExpression {
  /// Creates a constant [LiteralNodeExpression] producing [literal].
  const LiteralNodeExpression(this.literal);

  /// Constant [Literal] yielded by this expression.
  final Literal literal;

  @override
  IriTerm get functionIri => Shacl.literalExpression;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LiteralNodeExpression && literal == other.literal);

  @override
  int get hashCode => literal.hashCode;

  @override
  String toString() => 'LiteralNodeExpression(${scrubDiagnosticTerm(literal)})';
}

/// SHACL 1.2 RDF 1.2 constant triple-term node expression
/// (`sh:TripleTermExpression`).
final class TripleTermNodeExpression implements ShaclNodeExpression {
  /// Creates a constant [TripleTermNodeExpression] producing [tripleTerm].
  const TripleTermNodeExpression(this.tripleTerm);

  /// Constant [TripleTerm] yielded by this expression.
  final TripleTerm tripleTerm;

  @override
  IriTerm get functionIri => Shacl.tripleTermExpression;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TripleTermNodeExpression && tripleTerm == other.tripleTerm);

  @override
  int get hashCode => tripleTerm.hashCode;

  @override
  String toString() =>
      'TripleTermNodeExpression(${scrubDiagnosticTerm(tripleTerm)})';
}

/// W3C SHACL 1.2 Node Expressions empty node expression
/// (`shnex:EmptyExpression`), compiled from zero-outgoing-triple blank nodes
/// `[]` and evaluating to zero RDF terms `()`.
final class EmptyNodeExpression implements ShaclNodeExpression {
  /// Creates an [EmptyNodeExpression] evaluating to zero RDF terms `()`.
  const EmptyNodeExpression();

  @override
  IriTerm get functionIri => Shnex.emptyExpression;

  @override
  bool operator ==(Object other) => other is EmptyNodeExpression;

  @override
  int get hashCode => 0x5E4E1F00;

  @override
  String toString() => 'EmptyNodeExpression()';
}

/// Copies the outgoing blank-node subgraph rooted at [root] from [source] into
/// [target] without using Dart call-stack recursion.
///
/// Traverses outgoing triples of [root] and any transitively reached
/// [BlankNode] objects (including blank nodes nested inside non-ground RDF 1.2
/// [TripleTerm] objects) using an explicit visited set so cyclic blank-node
/// subgraphs terminate cleanly. Calls [onTripleCopied] once for each triple
/// newly inserted into [target].
void copyBlankNodeCbd(
  Graph source,
  BlankNode root,
  Graph target, {
  void Function()? onTripleCopied,
}) {
  final visited = <BlankNode>{root};
  final worklist = <BlankNode>[root];
  List<RdfTerm>? ttStack;

  while (worklist.isNotEmpty) {
    final current = worklist.removeLast();
    for (final triple in source.match(subject: current)) {
      if (target.add(triple)) {
        onTripleCopied?.call();
      }
      final obj = triple.object;
      if (obj is BlankNode) {
        if (visited.add(obj)) {
          worklist.add(obj);
        }
      } else if (obj is TripleTerm && !obj.isGround) {
        final stack = (ttStack ??= <RdfTerm>[])..add(obj);
        while (stack.isNotEmpty) {
          final term = stack.removeLast();
          if (term is BlankNode) {
            if (visited.add(term)) {
              worklist.add(term);
            }
          } else if (term is TripleTerm && !term.isGround) {
            stack
              ..add(term.object)
              ..add(term.subject);
          }
        }
      }
    }
  }
}

/// A `sh:sourceConstraint` descriptor attached to a `ValidationResult`.
///
/// Constraint components that report the specific expression or dynamically
/// selected shape responsible for a violation (such as `sh:expression` via
/// [ExpressionSourceConstraint] and `sh:nodeByExpression` via
/// [ShapeSourceConstraint]) implement this interface to serialize their
/// `sh:sourceConstraint` value into a validation report graph.
abstract interface class ShaclSourceConstraint {
  /// Materializes this source constraint into [targetGraph] and returns its
  /// root [RdfTerm].
  ///
  /// When this source constraint represents a blank-node subgraph, each call
  /// mints fresh blank nodes in [targetGraph] so repeated report serializations
  /// never share blank-node identifiers.
  RdfTerm materializeInto(Graph targetGraph);
}

/// Source constraint descriptor emitted by `sh:ExpressionConstraintComponent`
/// (`sh:expression`).
///
/// Pairs the compiled [expression] with a detached copy of its original
/// blank-node RDF subgraph (when the constraint in the shapes graph was a
/// blank node) so `ValidationReport.toGraph` reproduces the exact expression
/// structure required by W3C SHACL 1.2 Core §1.1 `Deep Copy` without retaining
/// a reference to the caller's input shapes [Graph].
final class ExpressionSourceConstraint implements ShaclSourceConstraint {
  const ExpressionSourceConstraint._(
    this.expression,
    this._cbdGraph,
    this._rootBlankNode,
  );

  /// The compiled node expression evaluated by `sh:expression`.
  final ShaclNodeExpression expression;

  /// Detached copy of the original blank-node expression subgraph, or `null`
  /// when [expression] was an IRI, literal, triple term, or empty `[]` node.
  final InMemoryGraph? _cbdGraph;

  /// Original root blank node inside [_cbdGraph] when [_cbdGraph] is non-null.
  final BlankNode? _rootBlankNode;

  @override
  RdfTerm materializeInto(Graph targetGraph) {
    final expr = expression;
    if (expr is IriNodeExpression) {
      return expr.iri;
    }
    if (expr is LiteralNodeExpression) {
      return expr.literal;
    }
    if (expr is TripleTermNodeExpression) {
      return expr.tripleTerm;
    }
    final cbd = _cbdGraph;
    if (cbd == null || cbd.isEmpty) {
      return BlankNode();
    }
    final remapped = targetGraph.mergeFrom(cbd);
    return remapped[_rootBlankNode!]!;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ExpressionSourceConstraint &&
          expression == other.expression &&
          identical(_cbdGraph, other._cbdGraph) &&
          _rootBlankNode == other._rootBlankNode);

  @override
  int get hashCode => Object.hash(
    ExpressionSourceConstraint,
    expression,
    identityHashCode(_cbdGraph),
    _rootBlankNode,
  );

  @override
  String toString() =>
      'ExpressionSourceConstraint('
      '${formatDiagnosticExcerpt(expression.toString(), maxCodeUnits: 220)})';
}

/// Constructs an [ExpressionSourceConstraint] with its optional detached
/// blank-node subgraph snapshot.
ExpressionSourceConstraint createExpressionSourceConstraint({
  required ShaclNodeExpression expression,
  InMemoryGraph? cbdGraph,
  BlankNode? rootBlankNode,
}) => ExpressionSourceConstraint._(expression, cbdGraph, rootBlankNode);

/// The number of triples stored in [constraint]'s detached blank-node subgraph
/// (`0` unless [constraint] is a non-empty blank-node
/// [ExpressionSourceConstraint]).
int sourceConstraintCbdTripleCount(ShaclSourceConstraint? constraint) =>
    constraint is ExpressionSourceConstraint
    ? (constraint._cbdGraph?.length ?? 0)
    : 0;

/// Source constraint emitted by `sh:NodeByExpressionConstraintComponent`
/// (`sh:nodeByExpression`), wrapping the non-conforming target [shapeIri].
final class ShapeSourceConstraint implements ShaclSourceConstraint {
  /// Creates a [ShapeSourceConstraint] referencing [shapeIri].
  const ShapeSourceConstraint(this.shapeIri);

  /// Target shape [IriTerm] serialized into `sh:sourceConstraint`.
  final IriTerm shapeIri;

  @override
  RdfTerm materializeInto(Graph targetGraph) => shapeIri;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShapeSourceConstraint && shapeIri == other.shapeIri);

  @override
  int get hashCode => Object.hash(ShapeSourceConstraint, shapeIri);

  @override
  String toString() =>
      'ShapeSourceConstraint(${scrubDiagnosticTerm(shapeIri)})';
}

/// Closed W3C SHACL 1.2 Core §6.3 property-path grammar (`7` path operators).
sealed class ShaclPath {
  /// Base constructor for [ShaclPath] subclasses.
  const ShaclPath();

  /// Materializes a fresh SHACL RDF representation of this path into
  /// [targetGraph] on an `O(1)` iterative heap stack and returns its root
  /// [RdfSubject] ([IriTerm] for [PredicatePath] or a freshly minted
  /// [BlankNode] for composite paths).
  RdfSubject materializeInto(Graph targetGraph) {
    if (this is PredicatePath) {
      return (this as PredicatePath).predicate;
    }

    final rootSlot = <RdfSubject?>[null];
    // Stack actions are closures/tasks operating in post-order / pre-order
    // without Dart call-stack recursion.
    final stack = <_PathMaterializeTask>[
      _PathMaterializeTask(this, (subj) => rootSlot[0] = subj),
    ];

    while (stack.isNotEmpty) {
      final task = stack.removeLast();
      final current = task.path;
      switch (current) {
        case PredicatePath(:final predicate):
          task.onDone(predicate);
        case InversePath(:final elt):
          final node = BlankNode();
          task.onDone(node);
          stack.add(
            _PathMaterializeTask(elt, (child) {
              targetGraph.add(Triple(node, Shacl.inversePath, child));
            }),
          );
        case ZeroOrMorePath(:final elt):
          final node = BlankNode();
          task.onDone(node);
          stack.add(
            _PathMaterializeTask(elt, (child) {
              targetGraph.add(Triple(node, Shacl.zeroOrMorePath, child));
            }),
          );
        case OneOrMorePath(:final elt):
          final node = BlankNode();
          task.onDone(node);
          stack.add(
            _PathMaterializeTask(elt, (child) {
              targetGraph.add(Triple(node, Shacl.oneOrMorePath, child));
            }),
          );
        case ZeroOrOnePath(:final elt):
          final node = BlankNode();
          task.onDone(node);
          stack.add(
            _PathMaterializeTask(elt, (child) {
              targetGraph.add(Triple(node, Shacl.zeroOrOnePath, child));
            }),
          );
        case SequencePath(:final members):
          final listHead = _enqueuePathList(targetGraph, members, stack);
          task.onDone(listHead);
        case AlternativePath(:final members):
          final node = BlankNode();
          final listHead = _enqueuePathList(targetGraph, members, stack);
          targetGraph.add(Triple(node, Shacl.alternativePath, listHead));
          task.onDone(node);
      }
    }
    return rootSlot[0]!;
  }

  static BlankNode _enqueuePathList(
    Graph targetGraph,
    List<ShaclPath> members,
    List<_PathMaterializeTask> stack,
  ) {
    // Allocate fresh `rdf:List` spine cells upfront and push element tasks in
    // reverse order so LIFO execution populates `rdf:first` triples from index
    // `0` to `members.length - 1`.
    final cells = List<BlankNode>.generate(members.length, (_) => BlankNode());
    for (var i = 0; i < members.length; i++) {
      final next = i + 1 < members.length ? cells[i + 1] : Rdf.nil;
      targetGraph.add(Triple(cells[i], Rdf.rest, next));
    }
    for (var i = members.length - 1; i >= 0; i--) {
      final cell = cells[i];
      stack.add(
        _PathMaterializeTask(members[i], (child) {
          targetGraph.add(Triple(cell, Rdf.first, child));
        }),
      );
    }
    return cells.first;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! ShaclPath) {
      return false;
    }
    final stackA = <ShaclPath>[this];
    final stackB = <ShaclPath>[other];
    while (stackA.isNotEmpty) {
      final a = stackA.removeLast();
      final b = stackB.removeLast();
      if (identical(a, b)) {
        continue;
      }
      switch ((a, b)) {
        case (
          PredicatePath(predicate: final pa),
          PredicatePath(predicate: final pb),
        ):
          if (pa != pb) {
            return false;
          }
        case (InversePath(elt: final ea), InversePath(elt: final eb)):
        case (ZeroOrMorePath(elt: final ea), ZeroOrMorePath(elt: final eb)):
        case (OneOrMorePath(elt: final ea), OneOrMorePath(elt: final eb)):
        case (ZeroOrOnePath(elt: final ea), ZeroOrOnePath(elt: final eb)):
          stackA.add(ea);
          stackB.add(eb);
        case (SequencePath(members: final ma), SequencePath(members: final mb)):
        case (
          AlternativePath(members: final ma),
          AlternativePath(members: final mb),
        ):
          if (ma.length != mb.length) {
            return false;
          }
          for (var i = ma.length - 1; i >= 0; i--) {
            stackA.add(ma[i]);
            stackB.add(mb[i]);
          }
        default:
          return false;
      }
    }
    return true;
  }

  @override
  int get hashCode {
    var hash = 0x1B873593;
    final stack = <ShaclPath>[this];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      switch (current) {
        case PredicatePath(:final predicate):
          hash = Object.hash(hash, 1, predicate);
        case SequencePath(:final members):
          hash = Object.hash(hash, 2, members.length);
          for (var i = members.length - 1; i >= 0; i--) {
            stack.add(members[i]);
          }
        case AlternativePath(:final members):
          hash = Object.hash(hash, 3, members.length);
          for (var i = members.length - 1; i >= 0; i--) {
            stack.add(members[i]);
          }
        case InversePath(:final elt):
          hash = Object.hash(hash, 4);
          stack.add(elt);
        case ZeroOrMorePath(:final elt):
          hash = Object.hash(hash, 5);
          stack.add(elt);
        case OneOrMorePath(:final elt):
          hash = Object.hash(hash, 6);
          stack.add(elt);
        case ZeroOrOnePath(:final elt):
          hash = Object.hash(hash, 7);
          stack.add(elt);
      }
    }
    return hash;
  }

  @override
  String toString() => scrubDiagnosticPath(this);
}

/// Pending continuation frame for iterative [ShaclPath.materializeInto] graph
/// serialization.
final class _PathMaterializeTask {
  const _PathMaterializeTask(this.path, this.onDone);

  /// Sub-path expression to materialize into fresh RDF triples.
  final ShaclPath path;

  /// Callback receiving the materialized root [RdfSubject] of [path].
  final void Function(RdfSubject) onDone;
}

/// Direct predicate IRI path (`sh:path ex:p`).
final class PredicatePath extends ShaclPath {
  /// Creates a [PredicatePath] traversing [predicate].
  const PredicatePath(this.predicate);

  /// Predicate [IriTerm] traversed from subject to object.
  final IriTerm predicate;
}

/// Sequence property path (`sh:path ( p1 p2 ... )`, at least `2` members).
final class SequencePath extends ShaclPath {
  /// Creates an unmodifiable [SequencePath] from [members].
  ///
  /// Throws [ArgumentError] if [members] has fewer than `2` elements.
  SequencePath(Iterable<ShaclPath> members)
    : members = _validateMultiPathMembers(members, 'SequencePath');

  /// Ordered path steps (`length >= 2`).
  final List<ShaclPath> members;
}

/// Alternative property path (`[ sh:alternativePath ( p1 p2 ... ) ]`, at least
/// `2` members).
final class AlternativePath extends ShaclPath {
  /// Creates an unmodifiable [AlternativePath] from [members].
  ///
  /// Throws [ArgumentError] if [members] has fewer than `2` elements.
  AlternativePath(Iterable<ShaclPath> members)
    : members = _validateMultiPathMembers(members, 'AlternativePath');

  /// Alternative path branches (`length >= 2`).
  final List<ShaclPath> members;
}

/// Inverse property path (`[ sh:inversePath elt ]`).
final class InversePath extends ShaclPath {
  /// Creates an [InversePath] inverting [elt].
  const InversePath(this.elt);

  /// Inverted inner path expression.
  final ShaclPath elt;
}

/// Reflexive-transitive zero-or-more property path (`[ sh:zeroOrMorePath elt ]`).
final class ZeroOrMorePath extends ShaclPath {
  /// Creates a [ZeroOrMorePath] repeating [elt] zero or more times.
  const ZeroOrMorePath(this.elt);

  /// Repeated inner path expression.
  final ShaclPath elt;
}

/// Transitive one-or-more property path (`[ sh:oneOrMorePath elt ]`).
final class OneOrMorePath extends ShaclPath {
  /// Creates a [OneOrMorePath] repeating [elt] one or more times.
  const OneOrMorePath(this.elt);

  /// Repeated inner path expression.
  final ShaclPath elt;
}

/// Optional zero-or-one property path (`[ sh:zeroOrOnePath elt ]`).
final class ZeroOrOnePath extends ShaclPath {
  /// Creates a [ZeroOrOnePath] traversing [elt] zero or one time.
  const ZeroOrOnePath(this.elt);

  /// Optional inner path expression.
  final ShaclPath elt;
}

/// Copies [members] into an unmodifiable list and verifies that multi-branch
/// path operators ([SequencePath] and [AlternativePath]) contain at least `2`
/// elements per W3C SHACL 1.2 Core §6.12 `path-sequence` / `path-alternative`.
List<ShaclPath> _validateMultiPathMembers(
  Iterable<ShaclPath> members,
  String kind,
) {
  final list = List<ShaclPath>.unmodifiable(members);
  if (list.length < 2) {
    throw ArgumentError.value(
      list.length,
      'members',
      '$kind requires at least 2 members.',
    );
  }
  return list;
}

/// Formats [path] iteratively in SPARQL path syntax (`<iri>`, `p1 / p2`,
/// `p1 | p2`, `^elt`, `elt*`, `elt+`, `elt?`), scrubbing every IRI via
/// [scrubDiagnosticIri] and halting traversal immediately at `256` UTF-16 code
/// units with `'...'`.
String scrubDiagnosticPath(ShaclPath path) {
  final buf = StringBuffer();
  final stack = <Object>[path];
  var truncated = false;

  while (stack.isNotEmpty) {
    if (buf.length > kMaxDiagnosticExcerptCodeUnits) {
      truncated = true;
      break;
    }
    final item = stack.removeLast();
    if (item is String) {
      buf.write(item);
      continue;
    }
    final current = item as ShaclPath;
    switch (current) {
      case PredicatePath(:final predicate):
        buf.write('<${scrubDiagnosticIri(predicate.iri)}>');
      case SequencePath(:final members):
        // In SPARQL path precedence, `|` binds looser than `/`, so only
        // `AlternativePath` children require parentheses inside a sequence.
        for (var i = members.length - 1; i >= 0; i--) {
          final m = members[i];
          final wrap = m is AlternativePath;
          if (wrap) {
            stack.add(')');
          }
          stack.add(m);
          if (wrap) {
            stack.add('(');
          }
          if (i > 0) {
            stack.add(' / ');
          }
        }
      case AlternativePath(:final members):
        for (var i = members.length - 1; i >= 0; i--) {
          stack.add(members[i]);
          if (i > 0) {
            stack.add(' | ');
          }
        }
      case InversePath(:final elt):
        final wrap = elt is! PredicatePath;
        if (wrap) {
          stack.add(')');
        }
        stack.add(elt);
        if (wrap) {
          stack.add('(');
        }
        stack.add('^');
      case ZeroOrMorePath(:final elt):
        final wrap = elt is! PredicatePath;
        stack.add('*');
        if (wrap) {
          stack.add(')');
        }
        stack.add(elt);
        if (wrap) {
          stack.add('(');
        }
      case OneOrMorePath(:final elt):
        final wrap = elt is! PredicatePath;
        stack.add('+');
        if (wrap) {
          stack.add(')');
        }
        stack.add(elt);
        if (wrap) {
          stack.add('(');
        }
      case ZeroOrOnePath(:final elt):
        final wrap = elt is! PredicatePath;
        stack.add('?');
        if (wrap) {
          stack.add(')');
        }
        stack.add(elt);
        if (wrap) {
          stack.add('(');
        }
    }
  }

  if (!truncated && buf.length <= kMaxDiagnosticExcerptCodeUnits) {
    return buf.toString();
  }
  return forceTruncateDiagnostic(buf.toString());
}

/// Unsealed base interface for SHACL 1.2 target declarations attached to a
/// [Shape].
abstract interface class ShaclTarget {}

/// Explicit node-expression target (`sh:targetNode`).
final class NodeTarget implements ShaclTarget {
  /// Creates a [NodeTarget] evaluating [expression].
  const NodeTarget(this.expression);

  /// Target node expression (`sh:IRIExpression`, `sh:LiteralExpression`, or an
  /// extension expression).
  final ShaclNodeExpression expression;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NodeTarget && expression == other.expression);

  @override
  int get hashCode => Object.hash(NodeTarget, expression);

  @override
  String toString() => 'NodeTarget($expression)';
}

/// Explicit (`sh:targetClass`) or implicit (`rdfs:Class` / `sh:ShapeClass`)
/// class target.
final class ClassTarget implements ShaclTarget {
  /// Creates a [ClassTarget] matching SHACL instances of [classIri].
  const ClassTarget(this.classIri, {required this.isImplicit});

  /// Target RDFS/SHACL class [IriTerm].
  final IriTerm classIri;

  /// Whether this target was derived implicitly from the shape itself being an
  /// IRI-identified `rdfs:Class` or `sh:ShapeClass`.
  final bool isImplicit;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ClassTarget &&
          classIri == other.classIri &&
          isImplicit == other.isImplicit);

  @override
  int get hashCode => Object.hash(ClassTarget, classIri, isImplicit);

  @override
  String toString() =>
      'ClassTarget(${scrubDiagnosticTerm(classIri)}, isImplicit: $isImplicit)';
}

/// Subjects-of-predicate target (`sh:targetSubjectsOf`).
final class SubjectsOfTarget implements ShaclTarget {
  /// Creates a [SubjectsOfTarget] selecting distinct subjects of [predicate].
  const SubjectsOfTarget(this.predicate);

  /// Predicate [IriTerm] whose distinct subjects are targeted.
  final IriTerm predicate;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SubjectsOfTarget && predicate == other.predicate);

  @override
  int get hashCode => Object.hash(SubjectsOfTarget, predicate);

  @override
  String toString() => 'SubjectsOfTarget(${scrubDiagnosticTerm(predicate)})';
}

/// Objects-of-predicate target (`sh:targetObjectsOf`).
final class ObjectsOfTarget implements ShaclTarget {
  /// Creates an [ObjectsOfTarget] selecting distinct objects of [predicate].
  const ObjectsOfTarget(this.predicate);

  /// Predicate [IriTerm] whose distinct objects are targeted.
  final IriTerm predicate;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ObjectsOfTarget && predicate == other.predicate);

  @override
  int get hashCode => Object.hash(ObjectsOfTarget, predicate);

  @override
  String toString() => 'ObjectsOfTarget(${scrubDiagnosticTerm(predicate)})';
}

/// SHACL 1.2 filter-shape target (`sh:targetWhere`).
final class WhereTarget implements ShaclTarget {
  /// Creates a [WhereTarget] selecting data-graph nodes conforming to [shape].
  const WhereTarget(this.shape);

  /// Filter [Shape] tested against candidate data-graph nodes.
  final Shape shape;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WhereTarget && shape.id == other.shape.id);

  @override
  int get hashCode => Object.hash(WhereTarget, shape.id);

  @override
  String toString() => 'WhereTarget(${scrubDiagnosticTerm(shape.id)})';
}

/// Unsealed base interface for compiled SHACL 1.2 constraint components
/// attached to a [Shape], carrying optional RDF 1.2 reifier-level overrides.
abstract interface class ShaclConstraint {
  /// Constraint component IRI (for example, `sh:MinCountConstraintComponent` or
  /// `sh:ReifierShapeConstraintComponent`).
  IriTerm get constraintComponent;

  /// Optional reifier-level `sh:severity` override (SHACL 1.2 Core §3.1.4).
  ShaclSeverity? get severityOverride;

  /// Reifier-level `sh:message` overrides (SHACL 1.2 Core §3.1.5; empty when no
  /// reifier on the constraint's parameter triples declares `sh:message`).
  List<Literal> get messageOverrides;

  /// Reifier-level `sh:deactivated` expressions collected across the
  /// constraint's parameter triples (SHACL 1.2 Core §3.1.6).
  List<ShaclNodeExpression> get deactivatedOverrides;
}

/// Closed W3C SHACL 1.2 Core shape hierarchy ([NodeShape] | [PropertyShape]).
sealed class Shape {
  Shape._({
    required this.id,
    required this.severity,
    required List<Literal> messages,
    required this._deactivated,
  }) : messages = List<Literal>.unmodifiable(messages);

  /// Identifier ([IriTerm] or root shapes-graph [BlankNode]) of this shape.
  final RdfSubject id;

  /// Backing optional `sh:deactivated` expression populated at shell creation
  /// or by [sealShapeExpressions].
  ShaclNodeExpression? _deactivated;

  /// Backing unmodifiable target list populated once by [sealCompiledShape].
  List<ShaclTarget> _targets = const <ShaclTarget>[];

  /// Backing unmodifiable `sh:condition` list populated once by
  /// [sealCompiledShape].
  List<Shape> _conditions = const <Shape>[];

  /// Backing unmodifiable constraint list populated once by
  /// [sealCompiledShape].
  List<ShaclConstraint> _constraints = const <ShaclConstraint>[];

  /// Backing direct `sh:property / sh:path` predicate set sealed by
  /// [sealCompiledShape] when `sh:closed` is static `true` or dynamic.
  Set<IriTerm> _directClosedPredicates = const <IriTerm>{};

  /// Backing fallibility flag sealed by [sealShapeAnalysis].
  bool _mayProduceFailure = true;

  /// Backing conformance/derived-value determinism flag sealed by
  /// [sealShapeAnalysis].
  bool _isDeterministic = true;

  /// Backing target determinism flag sealed by [sealShapeAnalysis].
  bool _targetsAreDeterministic = true;

  /// Unmodifiable target declarations attached to this shape.
  List<ShaclTarget> get targets => _targets;

  /// Unmodifiable `sh:condition` guard shapes attached to this shape.
  List<Shape> get conditions => _conditions;

  /// Unmodifiable compiled constraints attached to this shape.
  List<ShaclConstraint> get constraints => _constraints;

  /// Default severity emitted for violations of this shape (`sh:Violation`
  /// unless overridden by `sh:severity`).
  final ShaclSeverity severity;

  /// Unmodifiable shape-level `sh:message` literals.
  final List<Literal> messages;

  /// Optional `sh:deactivated` node expression on this shape.
  ShaclNodeExpression? get deactivated => _deactivated;

  /// Whether [deactivated] is a [LiteralNodeExpression] equal to canonical
  /// `"true"^^xsd:boolean` (`Literal.boolean(true)` per W3C SHACL 1.2 Core
  /// §1.2 and §3.1.6).
  bool get isStaticallyDeactivated => switch (deactivated) {
    LiteralNodeExpression(:final literal) => literal == _kTrueBooleanLiteral,
    _ => false,
  };
}

/// Compiled SHACL 1.2 `sh:NodeShape` (including `sh:ShapeClass`).
final class NodeShape extends Shape {
  NodeShape._({
    required super.id,
    required super.severity,
    required super.messages,
    required super.deactivated,
  }) : super._();

  @override
  String toString() => 'NodeShape(${scrubDiagnosticTerm(id)})';
}

/// Compiled SHACL 1.2 `sh:PropertyShape` (any shape declaring `sh:path`).
final class PropertyShape extends Shape {
  PropertyShape._({
    required super.id,
    required this.path,
    required this._values,
    required this._defaultValue,
    required super.severity,
    required super.messages,
    required super.deactivated,
  }) : super._();

  /// Mandatory `sh:path` property path of this property shape.
  final ShaclPath path;

  /// Backing compiled `sh:values` node expression populated at shell creation
  /// or by [sealShapeExpressions].
  ShaclNodeExpression? _values;

  /// Backing compiled `sh:defaultValue` node expression populated at shell
  /// creation or by [sealShapeExpressions].
  ShaclNodeExpression? _defaultValue;

  /// Optional SHACL 1.2 `sh:values` node expression deriving value nodes for
  /// this property shape.
  ShaclNodeExpression? get values => _values;

  /// Optional SHACL 1.2 `sh:defaultValue` fallback node expression evaluated
  /// when asserted and `sh:values` nodes are empty.
  ShaclNodeExpression? get defaultValue => _defaultValue;

  @override
  String toString() =>
      'PropertyShape(${scrubDiagnosticTerm(id)}, path: ${scrubDiagnosticPath(path)})';
}

/// Creates an unlinked [NodeShape] shell prior to resolving cyclic shape and
/// expression references.
NodeShape createNodeShapeShell({
  required RdfSubject id,
  required ShaclSeverity severity,
  required List<Literal> messages,
  required ShaclNodeExpression? deactivated,
}) => NodeShape._(
  id: id,
  severity: severity,
  messages: messages,
  deactivated: deactivated,
);

/// Creates an unlinked [PropertyShape] shell prior to resolving cyclic shape
/// and expression references.
PropertyShape createPropertyShapeShell({
  required RdfSubject id,
  required ShaclPath path,
  required ShaclNodeExpression? values,
  required ShaclNodeExpression? defaultValue,
  required ShaclSeverity severity,
  required List<Literal> messages,
  required ShaclNodeExpression? deactivated,
}) => PropertyShape._(
  id: id,
  path: path,
  values: values,
  defaultValue: defaultValue,
  severity: severity,
  messages: messages,
  deactivated: deactivated,
);

/// Static-analysis and `sh:closed` metadata attached to a compiled [Shape] for
/// use by the compiler and validator (not exported from `package:shacl`).
extension ShapeInternalMetadata on Shape {
  /// The direct `sh:property / sh:path` predicate IRIs declared on this shape
  /// when `sh:closed` is `true` or dynamic, or an empty set otherwise.
  Set<IriTerm> get directClosedPredicates => _directClosedPredicates;

  /// Whether evaluating conformance of this shape can produce a 3-valued
  /// evaluation failure.
  bool get mayProduceFailure => _mayProduceFailure;

  /// Whether conformance and derived-property evaluation of this shape are
  /// free of non-deterministic functions (`sparql:rand`, `sparql:uuid`,
  /// `sparql:struuid`, and `sparql:bnode`).
  bool get isDeterministic => _isDeterministic;

  /// Whether target resolution of this shape is free of non-deterministic
  /// functions.
  bool get targetsAreDeterministic => _targetsAreDeterministic;
}

/// Binds compiled `sh:deactivated`, `sh:values`, and `sh:defaultValue`
/// expressions onto a pre-allocated [shape] shell once all shape shells and
/// custom expression functions have been discovered.
void sealShapeExpressions(
  Shape shape, {
  ShaclNodeExpression? deactivated,
  ShaclNodeExpression? values,
  ShaclNodeExpression? defaultValue,
}) {
  shape._deactivated = deactivated;
  if (shape is PropertyShape) {
    shape
      .._values = values
      .._defaultValue = defaultValue;
  }
}

/// Freezes immutable [targets], [conditions], [constraints], and
/// [directClosedPredicates] collections onto [shape] before compilation
/// completes.
void sealCompiledShape(
  Shape shape, {
  required Iterable<ShaclTarget> targets,
  required Iterable<Shape> conditions,
  required Iterable<ShaclConstraint> constraints,
  Set<IriTerm> directClosedPredicates = const <IriTerm>{},
}) {
  shape
    .._targets = List<ShaclTarget>.unmodifiable(targets)
    .._conditions = List<Shape>.unmodifiable(conditions)
    .._constraints = List<ShaclConstraint>.unmodifiable(constraints)
    .._directClosedPredicates = directClosedPredicates.isEmpty
        ? const <IriTerm>{}
        : Set<IriTerm>.unmodifiable(directClosedPredicates);
}

/// Binds static fallibility and determinism analysis flags onto [shape].
void sealShapeAnalysis(
  Shape shape, {
  required bool mayProduceFailure,
  required bool isDeterministic,
  required bool targetsAreDeterministic,
}) {
  shape
    .._mayProduceFailure = mayProduceFailure
    .._isDeterministic = isDeterministic
    .._targetsAreDeterministic = targetsAreDeterministic;
}
