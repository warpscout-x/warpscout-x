import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> arguments) async {
  await build(arguments, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final library = switch ((code.targetOS, code.targetArchitecture)) {
      (OS.iOS, Architecture.arm64) => 'ios/libwarpscout.dylib',
      (OS.android, Architecture.arm64) => 'android-arm64/libwarpscout.so',
      (OS.linux, Architecture.x64) => 'linux-x64/libwarpscout.so',
      (OS.windows, Architecture.x64) => 'windows-x64/warpscout.dll',
      _ => throw UnsupportedError(
        'Unsupported native core target: ${code.targetOS} ${code.targetArchitecture}',
      ),
    };
    final file = input.packageRoot.resolve('native/$library');
    output.dependencies.add(file);
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'core.dart',
        linkMode: DynamicLoadingBundled(),
        file: file,
      ),
    );
  });
}
