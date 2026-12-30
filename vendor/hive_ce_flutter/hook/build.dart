import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const _zlibAssetName = 'src/zlib/zlib.dart';
const _aesAssetName = 'src/aes/aes.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final targetOS = input.config.code.targetOS;

    // [OHOS 改造] Flutter-OH 的 code_assets 不识别 ohos，会把鸿蒙目标按
    // targetOS=linux 传进 build hook（cCompiler 指向 DevEco 的 clang）。
    // 上游 2.8.0 因此走 Linux 分支：既注册鸿蒙上不存在的 libz.so.1，又用
    // `--target=aarch64-linux-gnu` 且不带 sysroot 的 clang 编译 AES C 代码，
    // 实测报 string.h not found 导致整个 HAP 构建失败。
    // 鸿蒙目标（编译器路径含 openharmony）直接跳过原生资产：hive_ce_flutter 的
    // useZlibCrc32 / useNativeAes256Cbc 探测失败后会自动回退 hive_ce 的 Dart 实现。
    final cCompilerPath =
        (input.config.code.cCompiler?.compiler.path ?? '').toLowerCase();
    if (targetOS == OS.linux && cCompilerPath.contains('openharmony')) {
      return;
    }

    void addSystemLibrary(String assetName, String library) {
      output.assets.code.add(
        CodeAsset(
          package: input.packageName,
          name: assetName,
          linkMode: DynamicLoadingSystem(Uri.file(library)),
        ),
      );
    }

    if ({OS.iOS, OS.macOS, OS.windows}.contains(targetOS) &&
        input.config.code.cCompiler != null) {
      await CBuilder.library(
        name: 'hive_ce_key_finalizer',
        assetName: 'src/aes/release_key.c',
        sources: ['src/aes/release_key.c'],
        libraries: [if (targetOS == OS.windows) 'bcrypt'],
      ).run(input: input, output: output);
    }

    if ({OS.iOS, OS.macOS}.contains(targetOS)) {
      addSystemLibrary(_zlibAssetName, '/usr/lib/libz.1.dylib');
      addSystemLibrary(_aesAssetName, '/usr/lib/libSystem.B.dylib');
    } else if (targetOS == OS.windows) {
      addSystemLibrary(_aesAssetName, 'bcrypt.dll');

      if (input.config.code.cCompiler == null) {
        stderr.writeln(
          'Warning: hive_ce_flutter is using Dart CRC32 on $targetOS '
          'because no C compiler is configured. Configure the target C '
          'toolchain to enable native acceleration.',
        );
      } else {
        await CBuilder.library(
          name: 'hive_ce_zlib',
          assetName: _zlibAssetName,
          sources: ['src/zlib/crc32.c'],
          defines: {'ZLIB_DLL': null},
        ).run(input: input, output: output);
      }
    } else if ({OS.android, OS.linux}.contains(targetOS)) {
      addSystemLibrary(
        _zlibAssetName,
        targetOS == OS.android ? 'libz.so' : 'libz.so.1',
      );

      if (input.config.code.cCompiler == null) {
        stderr.writeln(
          'Warning: hive_ce_flutter is using Dart AES-256-CBC on $targetOS '
          'because no C compiler is configured. Configure the target C '
          'toolchain to enable native acceleration.',
        );
      } else {
        await CBuilder.library(
          name: 'hive_ce_aes',
          assetName: _aesAssetName,
          sources: ['src/aes/aes256_cbc.c'],
        ).run(input: input, output: output);
      }
    }
  });
}
