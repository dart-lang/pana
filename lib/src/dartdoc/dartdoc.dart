// Copyright (c) 2023, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model.dart';
import '../report/_common.dart';
import 'dartdoc_index.dart';
import 'index_to_pubdata.dart';
import 'pub_dartdoc_data.dart';

final _dartdocSubsectionHeadline =
    '20% or more of the public API has dartdoc comments';

/// Parses `index.json` in [dartdocOutputDir] and writes `pub-data.json`.
///
/// Throws a [FileSystemException] if `index.json` is not a regular file or if
/// `pub-data.json` exists as anything other than a regular file, without
/// following symlinks.
Future<PubDartdocData> generateAndSavePubDataJson(
  String dartdocOutputDir,
) async {
  final indexPath = p.join(dartdocOutputDir, 'index.json');
  final indexType = await FileSystemEntity.type(indexPath, followLinks: false);
  if (indexType != FileSystemEntityType.file) {
    throw FileSystemException(
      'Expected regular file, found $indexType.',
      indexPath,
    );
  }
  final content = await File(indexPath).readAsString();
  final index = DartdocIndex.parseJsonText(content);
  final data = dataFromDartdocIndex(index);
  final pubDataPath = p.join(dartdocOutputDir, 'pub-data.json');
  final pubDataType = await FileSystemEntity.type(
    pubDataPath,
    followLinks: false,
  );
  if (pubDataType != FileSystemEntityType.notFound &&
      pubDataType != FileSystemEntityType.file) {
    throw FileSystemException(
      'Expected regular file or missing path, found $pubDataType.',
      pubDataPath,
    );
  }
  final pubDataFile = File(pubDataPath);
  if (pubDataType == FileSystemEntityType.notFound) {
    await pubDataFile.create(exclusive: true);
  }
  await pubDataFile.writeAsString(json.encode(data.toJson()));
  return data;
}

Subsection dartdocFailedSubsection(String reason) {
  return Subsection(
    _dartdocSubsectionHeadline,
    [RawParagraph(reason)],
    0,
    10,
    ReportStatus.failed,
  );
}

Future<Subsection> createDocumentationCoverageSection(
  PubDartdocData data,
) async {
  final documented = data.coverage?.documented ?? 0;
  final total = data.coverage?.total ?? 0;
  final symbolsMissingDocumentation =
      data.coverage?.symbolsMissingDocumentation;

  final maxPoints = 10;
  final ratio = total <= 0 ? 1.0 : documented / total;
  final accepted = ratio >= 0.2;
  final percent = (100.0 * ratio).toStringAsFixed(1);
  final summary = StringBuffer();
  final grantedPoints = accepted ? maxPoints : 0;
  summary.write(
    '$documented out of $total API elements ($percent %) have documentation comments.',
  );

  if (!accepted) {
    summary.write(
      '\n\n'
      'Providing good documentation for libraries, classes, functions, and other API '
      'elements improves code readability and helps developers find and use your API. '
      'Document at least 20% of the public API elements.'
      '\n\n'
      'To highlight public API members missing documentation consider enabling the '
      '[`public_member_api_docs`](https://dart.dev/tools/linter-rules/public_member_api_docs) lint.',
    );
  }

  if (symbolsMissingDocumentation != null &&
      symbolsMissingDocumentation.isNotEmpty) {
    summary.write(
      '\n\n'
      'Some symbols that are missing documentation: '
      '${symbolsMissingDocumentation.take(5).map((e) => '`$e`').join(', ')}.',
    );
  }

  return Subsection(
    _dartdocSubsectionHeadline,
    [RawParagraph(summary.toString())],
    grantedPoints,
    maxPoints,
    grantedPoints == maxPoints ? ReportStatus.passed : ReportStatus.partial,
  );
}
