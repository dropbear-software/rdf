import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    final rawRocksDb = input.userDefines['rocksdb'];
    final enableRocksDb = switch (rawRocksDb) {
      null || true || 'true' => true,
      false || 'false' => false,
      _ => throw ArgumentError.value(
        rawRocksDb,
        'hooks.user_defines.oxigraph.rocksdb',
        'Must be true or false (or omitted).',
      ),
    };
    await RustBuilder(
      assetName: 'src/ffi/bindings.dart',
      enableDefaultFeatures: enableRocksDb,
    ).run(input: input, output: output);
  });
}
