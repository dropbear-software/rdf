import 'package:xsd/xsd.dart';

void main() {
  // 1. Codec<T, String> decoding and XSD 1.1 canonical serialization:
  final price = XsdDatatypes.decimal.decode('0019.900');
  print('Canonical decimal: ${XsdDatatypes.decimal.encode(price)}'); // 19.9

  // 2. Single-step IEEE-754 binary32 rounding on xsd:float:
  print(
    'Single-step float: ${XsdDatatypes.float.tryCanonicalize("16777206.5000000001")}',
  ); // 1.6777207E7

  // 3. Zero-allocation [start, end) lexical validation on raw RDF buffers:
  const line = '_:item <http://example.org/qty> " 3 "^^xsd:int .';
  final valid = XsdDatatypes.int.isValidLexical(line, 33, 36);
  print('Untrimmed " 3 " valid in RDF xsd:int: $valid'); // false

  // 4. Cross-datatype D-entailment equivalence via XsdValueKey:
  final keys = <XsdValueKey>{
    XsdDatatypes.byte.valueKey(10),
    XsdDatatypes.unsignedLong.valueKey(BigInt.from(10)),
    XsdDatatypes.decimal.valueKey(XsdDecimal.parse('10.00')),
  };
  print('Distinct D-entailment values for 10: ${keys.length}'); // 1

  // 5. RDFS 1.2 set-theoretic datatype subsumption and disjointness:
  print(
    'unsignedByte ⊆ short: '
    '${XsdDatatypes.unsignedByte.isValueSpaceSubsetOf(XsdDatatypes.short)}',
  ); // true
  print(
    'positiveInteger ∩ nonPositiveInteger = ∅: '
    '${XsdDatatypes.positiveInteger.isValueSpaceDisjointWith(XsdDatatypes.nonPositiveInteger)}',
  ); // true
}
