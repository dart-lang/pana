// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:pana/src/dartdoc/dartdoc.dart';
import 'package:pana/src/utils.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _sampleIndexJson =
    '[{"name":"example","qualifiedName":"example","href":"example/","desc":"Docs."}]';

void main() {
  group('generateAndSavePubDataJson', () {
    test('writes and overwrites regular pub-data.json', () async {
      await withTempDir((dir) async {
        await File(p.join(dir, 'index.json')).writeAsString(_sampleIndexJson);

        final data = await generateAndSavePubDataJson(dir);
        expect(data.coverage?.documented, 1);
        expect(data.coverage?.total, 1);

        final pubDataFile = File(p.join(dir, 'pub-data.json'));
        expect(
          await FileSystemEntity.type(pubDataFile.path, followLinks: false),
          FileSystemEntityType.file,
        );
        final decoded =
            json.decode(await pubDataFile.readAsString())
                as Map<String, dynamic>;
        expect(decoded['apiElements'], isNotEmpty);

        await File(p.join(dir, 'index.json')).writeAsString('[]');
        final updated = await generateAndSavePubDataJson(dir);
        expect(updated.coverage?.total, 0);
        final updatedDecoded =
            json.decode(await pubDataFile.readAsString())
                as Map<String, dynamic>;
        expect(updatedDecoded['apiElements'], isEmpty);
      });
    });

    test('rejects symlinked pub-data.json pointing to existing file', () async {
      await withTempDir((dir) async {
        await withTempDir((outsideDir) async {
          final outsideTarget = File(p.join(outsideDir, 'target.txt'));
          await outsideTarget.writeAsString('original\n');
          await File(p.join(dir, 'index.json')).writeAsString(_sampleIndexJson);
          await Link(p.join(dir, 'pub-data.json')).create(outsideTarget.path);

          await expectLater(
            generateAndSavePubDataJson(dir),
            throwsA(isA<FileSystemException>()),
          );
          expect(await outsideTarget.readAsString(), 'original\n');
        });
      });
    });

    test('rejects dangling symlinked pub-data.json', () async {
      await withTempDir((dir) async {
        await withTempDir((outsideDir) async {
          final outsideTarget = p.join(outsideDir, 'created.txt');
          await File(p.join(dir, 'index.json')).writeAsString(_sampleIndexJson);
          await Link(p.join(dir, 'pub-data.json')).create(outsideTarget);

          await expectLater(
            generateAndSavePubDataJson(dir),
            throwsA(isA<FileSystemException>()),
          );
          expect(
            await FileSystemEntity.type(outsideTarget, followLinks: false),
            FileSystemEntityType.notFound,
          );
        });
      });
    });

    test('rejects directory at pub-data.json', () async {
      await withTempDir((dir) async {
        await File(p.join(dir, 'index.json')).writeAsString(_sampleIndexJson);
        await Directory(p.join(dir, 'pub-data.json')).create();

        await expectLater(
          generateAndSavePubDataJson(dir),
          throwsA(isA<FileSystemException>()),
        );
      });
    });

    test('rejects symlinked index.json', () async {
      await withTempDir((dir) async {
        await withTempDir((outsideDir) async {
          final outsideIndex = File(p.join(outsideDir, 'index.json'));
          await outsideIndex.writeAsString(_sampleIndexJson);
          await Link(p.join(dir, 'index.json')).create(outsideIndex.path);

          await expectLater(
            generateAndSavePubDataJson(dir),
            throwsA(isA<FileSystemException>()),
          );
          expect(
            await FileSystemEntity.type(
              p.join(dir, 'pub-data.json'),
              followLinks: false,
            ),
            FileSystemEntityType.notFound,
          );
        });
      });
    });

    test(
      'rejects FIFO index.json and pub-data.json without blocking',
      () async {
        await withTempDir((dir) async {
          final indexFifo = p.join(dir, 'index.json');
          final mkIndex = await Process.run('mkfifo', [indexFifo]);
          expect(mkIndex.exitCode, 0);

          await expectLater(
            generateAndSavePubDataJson(dir),
            throwsA(isA<FileSystemException>()),
          );
          await File(indexFifo).delete();

          await File(indexFifo).writeAsString(_sampleIndexJson);
          final pubDataFifo = p.join(dir, 'pub-data.json');
          final mkPubData = await Process.run('mkfifo', [pubDataFifo]);
          expect(mkPubData.exitCode, 0);

          await expectLater(
            generateAndSavePubDataJson(dir),
            throwsA(isA<FileSystemException>()),
          );
        });
      },
      testOn: '!windows',
    );
  });
}
