// Copyright (c) 2021, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:io';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../internal_model.dart';
import '../model.dart';
import '../package_context.dart';
import '../tag/pana_tags.dart';
import '../tag/tagger.dart';
import '_common.dart';

const _platformTagPrefix = 'platform:';

Future<ReportSection> multiPlatform(PackageContext context) async {
  final flutterPackage = context.pubspec.usesFlutter;
  final analysisResult = await context.staticAnalysis;
  final hasPackageConfig = File(
    p.join(context.packageDir, '.dart_tool', 'package_config.json'),
  ).existsSync();
  return multiPlatformFromAnalysis(
    usesFlutter: flutterPackage,
    analysisResult: analysisResult,
    hasPackageConfig: hasPackageConfig,
    basePath: context.packageDir,
  );
}

@visibleForTesting
ReportSection multiPlatformFromAnalysis({
  required bool usesFlutter,
  required AnalyzeToolResult analysisResult,
  required bool hasPackageConfig,
  required String basePath,
}) {
  Subsection subsection;
  final analysisCompleted =
      analysisResult.items != null && !analysisResult.hasError;

  if (hasPackageConfig && analysisCompleted) {
    final tags = analysisResult.tags;
    final explanations = [...analysisResult.explanations];

    String platformList(List<String> tags, Map<String, String> tagNames) {
      return tagNames.entries
          .map((entry) {
            if (tags.contains(entry.key)) {
              return '**${entry.value}**';
            } else {
              return entry.value;
            }
          })
          .join(', ');
    }

    // Standard platforms with display names and automatic detection.
    const tagNames = {
      PanaTags.platformIos: 'iOS',
      PanaTags.platformAndroid: 'Android',
      PanaTags.platformWeb: 'Web',
      PanaTags.platformWindows: 'Windows',
      PanaTags.platformMacos: 'macOS',
      PanaTags.platformLinux: 'Linux',
    };
    final officialTags = tags.where(tagNames.containsKey).toList();
    final otherPlatforms = <String>{
      for (final tag in tags)
        if (tag.startsWith(_platformTagPrefix) &&
            tag.length > _platformTagPrefix.length &&
            !tagNames.containsKey(tag))
          tag.substring(_platformTagPrefix.length),
    }.toList();

    // Ignore some explanations that may be trivial in the given scope.
    final hasAnySdk = tags.any((tag) => tag.startsWith('sdk:'));
    final hasAnyPlatform = officialTags.isNotEmpty || otherPlatforms.isNotEmpty;
    final sdkExplanations = hasAnySdk
        ? <Explanation>[]
        : explanations
              .where((e) => e.tag != null && e.tag!.startsWith('sdk:'))
              .whereNot(
                (e) =>
                    hasAnyPlatform && usesFlutter && e.tag == PanaTags.sdkDart,
              );

    if (!usesFlutter) {
      // We don't want the native-aot runtime to be explained here.
      explanations.removeWhere(
        (explanation) => explanation.tag == Runtime.nativeAot.tag,
      );
    }

    // Get WASM and Swift PM information from static analysis
    final hasWebPlatform = tags.contains(PanaTags.platformWeb);
    final isWasmReady = tags.contains(PanaTags.isWasmReady);
    final wasmExplanations = explanations
        .where((e) => e.tag == PanaTags.isWasmReady)
        .toList();

    final isSwiftPmReady = tags.contains(PanaTags.isSwiftPmPlugin);
    final isDarwinLegacyNativeBuild = tags.contains(
      PanaTags.isDarwinLegacyNativeBuild,
    );
    final swiftPmExplanations = explanations
        .where((e) => e.tag == PanaTags.isSwiftPmPlugin)
        .toList();

    final isBuiltInKotlinReady = tags.contains(PanaTags.isBuiltInKotlin);
    final kotlinExplanations = explanations
        .where((e) => e.tag == PanaTags.isBuiltInKotlin)
        .toList();

    final platformExplanations = explanations.where(
      (e) => e.tag == null || e.tag!.startsWith(_platformTagPrefix),
    );
    final officialExplanations = platformExplanations.where(
      (e) =>
          !officialTags.contains(e.tag) &&
          (e.tag == null || tagNames.containsKey(e.tag)),
    );
    final trustExplanations = explanations.where((e) => tags.contains(e.tag));
    final paragraphs = <Paragraph>[
      if (sdkExplanations.isNotEmpty) ...[
        RawParagraph('SDK issues found:'),
        ...sdkExplanations.map(explanationToIssue),
        RawParagraph(''), // force empty line in markdown
      ],
      for (final tag in officialTags) RawParagraph('* ✓ ${tagNames[tag]}'),
      for (final platform in otherPlatforms) RawParagraph('* ✓ $platform'),
      if (officialExplanations.isNotEmpty) ...[
        RawParagraph('\nThese platforms are not supported:\n'),
        ...officialExplanations.map(explanationToIssue),
      ],
      if (trustExplanations.isNotEmpty) ...[
        RawParagraph(
          '\nThese issues are present but do not affect the score, because they may not originate in your package:\n',
        ),
        ...trustExplanations.map(explanationToIssue),
      ],
      // WASM
      if (hasWebPlatform && wasmExplanations.isNotEmpty) ...[
        RawParagraph('\nWASM compatibility:'),
        ...wasmExplanations.map(explanationToIssue),
      ],
      if (hasWebPlatform && !isWasmReady)
        RawParagraph(
          '\n**Note:** This package supports Web but is not WASM-compatible, '
          'resulting in a partial score. See https://dart.dev/web/wasm for details.',
        ),
      if (hasWebPlatform && isWasmReady)
        RawParagraph(
          '\n**WASM-ready:** This package is compatible with runtime `wasm`. '
          'See https://dart.dev/web/wasm for details.',
        ),
      // Swift Package Manager
      if ((isDarwinLegacyNativeBuild || isSwiftPmReady) &&
          swiftPmExplanations.isNotEmpty) ...[
        RawParagraph('\nSwift Package Manager support:'),
        ...swiftPmExplanations.map(explanationToIssue),
      ],
      if (isDarwinLegacyNativeBuild)
        RawParagraph(
          '\n**Note:** This iOS or macOS plugin does not support the Swift Package Manager, '
          'resulting in a partial score. See https://docs.flutter.dev/to/spm for details.',
        )
      else if (isSwiftPmReady)
        RawParagraph(
          '\n**Swift PM-ready:** This iOS or macOS plugin supports the Swift Package Manager. '
          'See https://docs.flutter.dev/to/spm for details.',
        ),
      // Built-in Kotlin
      if (isBuiltInKotlinReady || kotlinExplanations.isNotEmpty) ...[
        if (kotlinExplanations.isNotEmpty) ...[
          RawParagraph('\nBuilt-in Kotlin support:'),
          ...kotlinExplanations.map(explanationToIssue),
          RawParagraph(
            '\n**Note:** This Android plugin does not support built-in Kotlin. '
            'In the future, this might affect scoring. '
            'See https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-plugin-authors for details.',
          ),
        ] else if (isBuiltInKotlinReady) ...[
          RawParagraph(
            '\n**Built-in Kotlin-ready:** This Android plugin supports built-in Kotlin. '
            'See https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-plugin-authors for details.',
          ),
        ],
      ],
    ];

    // Determine score based on platforms, WASM, and Swift PM
    final int score;
    final ReportStatus status;

    if (!hasAnyPlatform) {
      // No platforms supported
      score = 0;
      status = ReportStatus.failed;
    } else if ((hasWebPlatform && !isWasmReady) || isDarwinLegacyNativeBuild) {
      // Web platform but not WASM-ready OR iOS/macOS but not Swift PM-ready = partial score
      score = 10;
      status = ReportStatus.partial;
    } else {
      // Full platform support (WASM-ready web and/or Swift PM-ready iOS/macOS, or other platforms)
      score = 20;
      status = ReportStatus.passed;
    }

    final platforms = platformList(tags, tagNames);
    final String description;
    if (otherPlatforms.isEmpty) {
      description =
          'Supports ${officialTags.length} of '
          '${tagNames.length} possible platforms ($platforms)';
    } else {
      final otherPlatformsText = otherPlatforms.map((p) => '**$p**').join(', ');
      if (officialTags.isEmpty) {
        final platformWord = otherPlatforms.length == 1
            ? 'platform'
            : 'platforms';
        description =
            'Supports ${otherPlatforms.length} $platformWord ($otherPlatformsText)';
      } else {
        description =
            'Supports ${officialTags.length} of '
            '${tagNames.length} possible platforms ($platforms) '
            'and $otherPlatformsText';
      }
    }
    subsection = Subsection(description, paragraphs, score, 20, status);
  } else {
    final toolErrorMessage = analysisResult.toolError?.message;
    subsection = Subsection(
      'Platform support detection failed',
      [
        Issue(
          'Could not determine supported platforms as package resolution failed.',
          suggestion:
              'Run `${usesFlutter ? 'flutter' : 'dart'} pub get` for more information.',
        ),
        if (toolErrorMessage != null)
          RawParagraph('```\n$toolErrorMessage\n```\n'),
      ],
      0,
      20,
      ReportStatus.failed,
    );
  }

  return makeSection(
    id: ReportSectionId.platform,
    title: 'Platform support',
    maxPoints: 20,
    basePath: basePath,
    subsections: [subsection],
    maxIssues: 20,
  );
}
