import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one CI workflow covers every platform and rebuilds WebAssembly', () {
    final ci = File('.github/workflows/ci.yml').readAsStringSync();

    expect(ci, contains('flutter build apk --release'));
    expect(ci, contains('flutter build linux --release'));
    expect(ci, contains('flutter build windows --release'));
    expect(ci, contains('bash tool/build_web_wasm.sh Release'));
    expect(ci, contains('flutter build web --release'));
    expect(ci, contains('backend: [CPU, VULKAN]'));
    expect(ci, contains('spirv-headers'));
    expect(ci, contains("if: matrix.backend == 'VULKAN'"));
    expect(ci, contains('flutter build ios --simulator'));
    expect(ci, contains('flutter build ios --release --no-codesign'));
    expect(ci, contains('flutter build macos --release'));
    expect(ci, contains('runs-on: macos-15'));
    expect(File('.github/workflows/apple.yml').existsSync(), isFalse);
    expect(File('.github/workflows/release.yml').existsSync(), isFalse);
  });

  test('Web CI support ships a portable builder and isolation headers', () {
    final builder = File('tool/build_web_wasm.sh').readAsStringSync();
    final headers = File('example/web/_headers').readAsStringSync();

    expect(builder, contains('set -euo pipefail'));
    expect(builder, contains('emcmake cmake'));
    expect(builder, contains('build_variant flutter_whisper OFF'));
    expect(builder, contains('build_variant flutter_whisper_webgpu ON'));
    expect(
      File('lib/src/web_whisper_backend.dart').readAsStringSync(),
      contains('assets/packages/flutter_whisper_ggml/assets/web'),
    );
    expect(headers, contains('Cross-Origin-Opener-Policy: same-origin'));
    expect(headers, contains('Cross-Origin-Embedder-Policy: require-corp'));
  });

  test('publication excludes upstream source and stages compiled binaries', () {
    final pubignore = File('.pubignore').readAsStringSync();
    final gitignore = File('.gitignore').readAsStringSync();

    final ci = File('.github/workflows/ci.yml').readAsStringSync();

    expect(pubignore, contains('build/'));
    expect(gitignore, contains('build/'));
    expect(ci, contains('WHISPER_VERSION: v1.9.5'));
    expect(ci, contains('git clone --depth 1 --branch'));
    expect(ci, contains('/build/whisper.cpp'));
    expect(ci, contains(r'"$FLUTTER_WHISPER_CPP_DIR"'));
    expect(ci, contains("java-version: '17'"));
    expect(ci, contains('dart pub publish --dry-run'));
    expect(ci, contains(r'working-directory: ${{ runner.temp }}/pub-package'));
    expect(ci, contains("--exclude='*/flutter/ephemeral'"));
    expect(ci, contains('flutter_whisper_ggml-pub-package'));
    expect(File('LICENSE-whisper.cpp').existsSync(), isTrue);
    expect(File('LICENSE').readAsStringSync(), contains('2026 Ruan Dias'));
  });
}
