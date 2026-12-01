import 'package:oxigraph/oxigraph.dart';
import 'package:rdf_dart/rdf_dart.dart';

Future<void> main() async {
  final store = OxigraphStore.memory();
  try {
    await store.update('''
      PREFIX ex: <https://example.org/>
      INSERT DATA {
        ex:alice ex:greeting "مرحبا"@ar--rtl .
      }
    ''');

    final results = await store.select(
      'SELECT ?who ?msg WHERE { ?who <https://example.org/greeting> ?msg }',
    );
    for (final row in results.bindings) {
      if (row case {'who': IriTerm(:final iri), 'msg': final Literal msg}) {
        print('${iri.value} -> ${msg.lexicalForm} (${msg.baseDirection})');
      }
    }
  } finally {
    await store.close();
  }
}
