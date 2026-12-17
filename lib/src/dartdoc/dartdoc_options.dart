// Copyright (c) 2023, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils.dart' show yamlToJson;

/// Writes a normalized `dartdoc_options.yaml` in [packageDir] without reading
/// or writing through symlinks.
///
/// Replaces an existing symlink with a regular file containing the default
/// options. Throws a [FileSystemException] if `dartdoc_options.yaml` exists as
/// something other than a regular file or symlink.
Future<void> normalizeDartdocOptionsYaml(String packageDir) async {
  final optionsFile = File(p.join(packageDir, 'dartdoc_options.yaml'));
  final entityType = await FileSystemEntity.type(
    optionsFile.path,
    followLinks: false,
  );
  Map<String, dynamic>? originalContent;
  switch (entityType) {
    case FileSystemEntityType.file:
      try {
        originalContent = yamlToJson(await optionsFile.readAsString());
      } on IOException {
        // pass, ignore unreadable file
      } on FormatException {
        // pass, ignore broken file
      }
    case FileSystemEntityType.link:
    case FileSystemEntityType.notFound:
      break;
    default:
      throw FileSystemException(
        'Expected regular file, found $entityType.',
        optionsFile.path,
      );
  }
  final updatedContent = _customizeDartdocOptions(originalContent);
  if (entityType == FileSystemEntityType.link) {
    await Link(optionsFile.path).delete();
  }
  if (entityType != FileSystemEntityType.file) {
    await optionsFile.create(exclusive: true);
  }
  await optionsFile.writeAsString(json.encode(updatedContent));
}

/// Returns a new, pub-specific dartdoc options based on [original].
///
/// dartdoc_options.yaml allows to change how doc content is generated.
/// To provide uniform experience across the pub site, and to reduce the
/// potential attack surface (HTML-, and code-injections, code executions),
/// we do not support every option.
///
/// https://github.com/dart-lang/dartdoc#dartdoc_optionsyaml
///
/// Discussion on the enabled options:
/// https://github.com/dart-lang/pub-dev/issues/4521#issuecomment-779821098
Map<String, dynamic> _customizeDartdocOptions(Map<String, dynamic>? original) {
  final passThroughOptions = <String, dynamic>{};
  if (original != null &&
      original.containsKey('dartdoc') &&
      original['dartdoc'] is Map<String, dynamic>) {
    final dartdoc = original['dartdoc'] as Map<String, dynamic>;
    for (final key in _passThroughKeys) {
      if (dartdoc.containsKey(key)) {
        passThroughOptions[key] = dartdoc[key];
      }
    }
  }
  return <String, dynamic>{
    'dartdoc': <String, dynamic>{
      ...passThroughOptions,
      'showUndocumentedCategories': true,
    },
  };
}

final _passThroughKeys = <String>[
  'categories',
  'categoryOrder',
  // Note: consider enabling after checking that the relative path doesn't escape the package folder
  // 'examplePathPrefix',
  'exclude',
  'include',
  'nodoc',
];
