// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:pana/src/dartdoc/dartdoc_options.dart';
import 'package:pana/src/utils.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('normalizeDartdocOptionsYaml', () {
    test('normalizes existing dartdoc_options.yaml', () async {
      await withTempDir((dir) async {
        final file = File(p.join(dir, 'dartdoc_options.yaml'));
        await file.writeAsString('''
dartdoc:
  include: ['lib/foo.dart']
  custom_flag: true
''');

        await normalizeDartdocOptionsYaml(dir);

        final content =
            json.decode(await file.readAsString()) as Map<String, dynamic>;
        expect(content, {
          'dartdoc': {
            'include': ['lib/foo.dart'],
            'showUndocumentedCategories': true,
          },
        });
      });
    });

    test('creates default options if file does not exist', () async {
      await withTempDir((dir) async {
        final file = File(p.join(dir, 'dartdoc_options.yaml'));
        expect(await file.exists(), isFalse);

        await normalizeDartdocOptionsYaml(dir);

        expect(await file.exists(), isTrue);
        final content =
            json.decode(await file.readAsString()) as Map<String, dynamic>;
        expect(content, {
          'dartdoc': {'showUndocumentedCategories': true},
        });
      });
    });

    test(
      'replaces dangling symlink without creating out-of-tree target',
      () async {
        await withTempDir((dir) async {
          final outsideDir = await Directory.systemTemp.createTemp('outside_');
          try {
            final outsideTarget = p.join(outsideDir.path, 'canary.txt');
            final symlink = Link(p.join(dir, 'dartdoc_options.yaml'));
            await symlink.create(outsideTarget);

            expect(await File(outsideTarget).exists(), isFalse);

            await normalizeDartdocOptionsYaml(dir);

            // Target file outside should not be created.
            expect(await File(outsideTarget).exists(), isFalse);

            // Options file in package dir should now be a regular file.
            final optionsFile = File(p.join(dir, 'dartdoc_options.yaml'));
            expect(
              await FileSystemEntity.type(optionsFile.path, followLinks: false),
              FileSystemEntityType.file,
            );
            final content =
                json.decode(await optionsFile.readAsString())
                    as Map<String, dynamic>;
            expect(content, {
              'dartdoc': {'showUndocumentedCategories': true},
            });
          } finally {
            await outsideDir.delete(recursive: true);
          }
        });
      },
    );

    test(
      'replaces symlink to existing file without reading or modifying target',
      () async {
        await withTempDir((dir) async {
          final outsideDir = await Directory.systemTemp.createTemp('outside_');
          try {
            const outsideContent = '''
dartdoc:
  include: ['lib/outside.dart']
''';
            final outsideTarget = File(p.join(outsideDir.path, 'target.yaml'));
            await outsideTarget.writeAsString(outsideContent);

            final symlink = Link(p.join(dir, 'dartdoc_options.yaml'));
            await symlink.create(outsideTarget.path);

            await normalizeDartdocOptionsYaml(dir);

            // Target file outside should be unchanged.
            expect(await outsideTarget.readAsString(), outsideContent);

            // Options file in package dir should be a regular file with default
            // options rather than values read through the symlink.
            final optionsFile = File(p.join(dir, 'dartdoc_options.yaml'));
            expect(
              await FileSystemEntity.type(optionsFile.path, followLinks: false),
              FileSystemEntityType.file,
            );
            final content =
                json.decode(await optionsFile.readAsString())
                    as Map<String, dynamic>;
            expect(content, {
              'dartdoc': {'showUndocumentedCategories': true},
            });
          } finally {
            await outsideDir.delete(recursive: true);
          }
        });
      },
    );

    test('replaces regular file with invalid UTF-8 using defaults', () async {
      await withTempDir((dir) async {
        final file = File(p.join(dir, 'dartdoc_options.yaml'));
        await file.writeAsBytes([0xff, 0xfe, 0x00]);

        await normalizeDartdocOptionsYaml(dir);

        final content =
            json.decode(await file.readAsString()) as Map<String, dynamic>;
        expect(content, {
          'dartdoc': {'showUndocumentedCategories': true},
        });
      });
    });

    test('rejects directory at dartdoc_options.yaml', () async {
      await withTempDir((dir) async {
        await Directory(p.join(dir, 'dartdoc_options.yaml')).create();
        await expectLater(
          normalizeDartdocOptionsYaml(dir),
          throwsA(isA<FileSystemException>()),
        );
      });
    });

    test('rejects FIFO at dartdoc_options.yaml without blocking', () async {
      await withTempDir((dir) async {
        final fifoPath = p.join(dir, 'dartdoc_options.yaml');
        final result = await Process.run('mkfifo', [fifoPath]);
        expect(result.exitCode, 0);

        await expectLater(
          normalizeDartdocOptionsYaml(dir),
          throwsA(isA<FileSystemException>()),
        );
      });
    }, testOn: '!windows');
  });
}
