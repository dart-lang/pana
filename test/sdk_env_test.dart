// Copyright (c) 2018, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:pana/src/sdk_env.dart';
import 'package:pana/src/utils.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

void main() {
  test('parsing SDK version', () {
    final version =
        'Dart VM version: 2.0.0-dev.49.0 (Wed Apr 18 20:41:36 2018 +0200) on "macos_x64"';
    final sdkInfo = DartSdkInfo.parse(version);
    expect(sdkInfo.version, Version.parse('2.0.0-dev.49.0'));
    expect(sdkInfo.dateString, 'Wed Apr 18 20:41:36 2018 +0200');
    expect(sdkInfo.platform, 'macos_x64');
  });

  test('parsing SDK version  new style', () {
    final version =
        'Dart VM version: 2.8.0-edge.b8b4a16179653c18f49bc31abab016595a1245b2 (be) (Fri Mar 27 10:16:29 2020 +0000) on "linux_x64"';
    final sdkInfo = DartSdkInfo.parse(version);
    expect(
      sdkInfo.version,
      Version.parse('2.8.0-edge.b8b4a16179653c18f49bc31abab016595a1245b2'),
    );
    expect(sdkInfo.dateString, 'Fri Mar 27 10:16:29 2020 +0000');
    expect(sdkInfo.platform, 'linux_x64');
  });

  test('parsing SDK version newest style', () {
    final version =
        'Dart SDK version: 2.15.0-edge.e8ddc0219f1e8f1ad784143fec693890e2b81954 (be) (Fri Aug 13 13:27:41 2021 +0000) on "macos_x64"';
    final sdkInfo = DartSdkInfo.parse(version);
    expect(
      sdkInfo.version,
      Version.parse('2.15.0-edge.e8ddc0219f1e8f1ad784143fec693890e2b81954'),
    );
    expect(sdkInfo.dateString, 'Fri Aug 13 13:27:41 2021 +0000');
    expect(sdkInfo.platform, 'macos_x64');
  });

  test('fail to parse', () {
    expect(() => DartSdkInfo.parse('-'), throwsA(isA<FormatException>()));
    expect(
      () => DartSdkInfo.parse(
        'Dart VM version: 2.0.0.0 (Wed Apr 18 20:41:36 2018 +0200) on "macos_x64"',
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'ToolEnvironment.create resolves dartSdkPath when SdkConfig.rootPath is null',
    () async {
      final toolEnv = await ToolEnvironment.create(dartSdkConfig: SdkConfig());
      expect(toolEnv.dartSdkPath, isNotNull);
      expect(Directory(toolEnv.dartSdkPath!).existsSync(), isTrue);
    },
  );

  test(
    'filesNeedingFormat handles dangling symlink analysis_options.yaml safely',
    () async {
      final toolEnv = await ToolEnvironment.create();
      await withTempDir((dir) async {
        final outsideDir = await Directory.systemTemp.createTemp('outside_');
        try {
          final outsideTarget = p.join(outsideDir.path, 'canary.txt');
          final symlink = Link(p.join(dir, 'analysis_options.yaml'));
          await symlink.create(outsideTarget);

          final pubspec = File(p.join(dir, 'pubspec.yaml'));
          await pubspec.writeAsString('''
name: test_pkg
version: 1.0.0
environment:
  sdk: '>=3.0.0 <4.0.0'
''');
          final libDir = Directory(p.join(dir, 'lib'))..createSync();
          File(
            p.join(libDir.path, 'test_pkg.dart'),
          ).writeAsStringSync('void main() {}\n');

          expect(await File(outsideTarget).exists(), isFalse);

          await toolEnv.filesNeedingFormat(dir, false);

          // Target file outside should not be created.
          expect(await File(outsideTarget).exists(), isFalse);
        } finally {
          await outsideDir.delete(recursive: true);
        }
      });
    },
  );
  test(
    'filesNeedingFormat runs dart format in the package directory',
    () async {
      await withTempDir((dir) async {
        final packageDir = p.join(dir, 'test_pkg');
        final libDir = Directory(p.join(packageDir, 'lib'))
          ..createSync(recursive: true);
        File(p.join(packageDir, 'pubspec.yaml')).writeAsStringSync('''
name: test_pkg
version: 1.0.0
environment:
  sdk: '>=3.0.0 <4.0.0'
''');
        File(
          p.join(libDir.path, 'test_pkg.dart'),
        ).writeAsStringSync('void   main( ) {}\n');

        final log = File(p.join(dir, 'sandbox.log'));
        final sandboxRunner = File(p.join(dir, 'sandbox_runner.sh'))
          ..writeAsStringSync(
            '#!/bin/sh\n'
            'echo "\$(pwd -P) \$*" >> "${log.path}"\n'
            'exec "\$@"\n',
          );
        await Process.run('chmod', ['+x', sandboxRunner.path]);

        final toolEnv = await ToolEnvironment.create(
          sandboxRunner: sandboxRunner.path,
        );
        final files = await toolEnv.filesNeedingFormat(packageDir, false);
        expect(files, ['lib/test_pkg.dart']);

        final formatCall = log.readAsLinesSync().singleWhere(
          (line) => line.contains(' format '),
        );
        expect(
          formatCall,
          startsWith('${Directory(packageDir).resolveSymbolicLinksSync()} '),
        );
      });
    },
    skip: Platform.isWindows ? 'The sandbox runner is a shell script.' : false,
  );
  group('stripAndAugmentPubspecYaml', () {
    test(
      'keeps SDK and standard dev_dependencies, strips path/git/hosted',
      () async {
        final toolEnv = await ToolEnvironment.create();
        await withTempDir((dir) async {
          final pubspec = File(p.join(dir, 'pubspec.yaml'));
          await pubspec.writeAsString('''
name: test_pkg
version: 1.0.0
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  meta: ^1.0.0
dev_dependencies:
  test: ^1.24.0
  lints:
  custom_version_map:
    version: ^2.0.0
  flutter_test:
    sdk: flutter
  path_dep:
    path: ../path_dep
  git_dep:
    git: git://github.com/org/repo.git
  hosted_string:
    hosted: https://custom-pub.org
  hosted_map:
    hosted:
      url: https://pub.dev
      name: hosted_map
dependency_overrides:
  meta: 1.1.0
workspace:
  - pkgs/a
resolution: workspace
''');

          final backup = await toolEnv.stripAndAugmentPubspecYaml(dir);
          expect(await backup.exists(), isTrue);

          final strippedContent = await pubspec.readAsString();
          final stripped = yamlToJson(strippedContent)!;

          expect(stripped['name'], 'test_pkg');
          expect(stripped['dependencies'], {'meta': '^1.0.0'});
          expect(stripped.containsKey('dependency_overrides'), isFalse);
          expect(stripped.containsKey('workspace'), isFalse);
          expect(stripped.containsKey('resolution'), isFalse);

          final devDeps = stripped['dev_dependencies'] as Map<String, dynamic>;
          expect(devDeps['test'], '^1.24.0');
          expect(devDeps.containsKey('lints'), isTrue);
          expect(devDeps['custom_version_map'], {'version': '^2.0.0'});
          expect(devDeps['flutter_test'], {'sdk': 'flutter'});

          // Excluded dependencies
          expect(devDeps.containsKey('path_dep'), isFalse);
          expect(devDeps.containsKey('git_dep'), isFalse);
          expect(devDeps.containsKey('hosted_string'), isFalse);
          expect(devDeps.containsKey('hosted_map'), isFalse);
        });
      },
    );
  });
}
