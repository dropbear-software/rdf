import 'package:iri/iri.dart';

void main() {
  // Exact code-point equality per W3C RDF 1.2 Concepts §3.3:
  final upper = Iri.parse('HTTP://Example.ORG:80/館');
  final lower = Iri.parse('http://example.org/館');
  assert(upper != lower);

  // Buffer-slice forward resolution against an RDF @base IRI:
  final base = Iri.parse('https://example.org/Dataset/catalog.ttl');
  const token = '<../items/図書#v1>';
  final itemIri = base.resolveString(token, 1, token.length - 1);
  print('Resolved IRI: $itemIri');

  // Conservative round-trip-safe relativization for Turtle/JSON-LD serializers:
  final child = Iri.parse('https://example.org/Dataset/foo:bar');
  final relative = base.tryRelativize(child);
  print('Relativized: $relative'); // ./foo:bar
  assert(base.resolve(relative!) == child);

  // Guarded conversion to dart:core Uri with custom IDNA hostEncoder:
  final idnIri = Iri.parse('https://bücher.example/館?q=1');
  final dartUri = idnIri.toUri(
    hostEncoder: (host) =>
        host == 'bücher.example' ? 'xn--bcher-kva.example' : host,
  );
  print('Converted Uri: $dartUri');
}
