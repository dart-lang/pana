// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:pana/pana.dart';
import 'package:pana/src/internal_model.dart';
import 'package:pana/src/package_context.dart';
import 'package:pana/src/report/multi_platform.dart';
import 'package:pana/src/tag/tagger.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../package_descriptor.dart';

void main() {
  group('Out-of-tree platform scoring and reporting', () {
    ReportSection buildReport({
      required List<String> tags,
      List<Explanation> explanations = const [],
      bool usesFlutter = true,
    }) {
      return multiPlatformFromAnalysis(
        usesFlutter: usesFlutter,
        analysisResult: AnalyzeToolResult(
          items: const [],
          tags: tags,
          explanations: explanations,
        ),
        hasPackageConfig: true,
        basePath: '/tmp/my_package',
      );
    }

    test('awards full points for a single out-of-tree platform', () {
      final section = buildReport(
        tags: [PanaTags.sdkFlutter, 'platform:tizen', PanaTags.isPlugin],
        explanations: [
          Explanation(
            'Package does not support platform `Android`.',
            'Because:\n* `package:my_pkg/my_pkg.dart` that declares support for platforms: `tizen`.',
            tag: PanaTags.platformAndroid,
          ),
        ],
      );

      expect(section.grantedPoints, 20);
      expect(section.maxPoints, 20);
      expect(section.status, ReportStatus.passed);
      expect(
        section.summary,
        contains('### [*] 20/20 points: Supports 1 platform (**tizen**)'),
      );
      expect(section.summary, contains('* ✓ tizen'));
      expect(section.summary, isNot(contains('Supports 0 of 6')));
      expect(section.summary, contains('These platforms are not supported:'));
      expect(
        section.summary,
        contains('Package does not support platform `Android`.'),
      );
    });

    test(
      'awards full points and deduplicates multiple out-of-tree platforms',
      () {
        final section = buildReport(
          tags: [
            PanaTags.sdkFlutter,
            'platform:tizen',
            'platform:webos',
            'platform:tizen',
          ],
        );

        expect(section.grantedPoints, 20);
        expect(section.status, ReportStatus.passed);
        expect(
          section.summary,
          contains(
            '### [*] 20/20 points: Supports 2 platforms (**tizen**, **webos**)',
          ),
        );
        expect('* ✓ tizen'.allMatches(section.summary).length, 1);
        expect(section.summary, contains('* ✓ webos'));
      },
    );

    test('combines standard and out-of-tree platforms in report', () {
      final section = buildReport(
        tags: [PanaTags.sdkFlutter, PanaTags.platformAndroid, 'platform:tizen'],
      );

      expect(section.grantedPoints, 20);
      expect(section.status, ReportStatus.passed);
      expect(
        section.summary,
        contains(
          '### [*] 20/20 points: Supports 1 of 6 possible platforms '
          '(iOS, **Android**, Web, Windows, macOS, Linux) and **tizen**',
        ),
      );
      expect(section.summary, contains('* ✓ Android'));
      expect(section.summary, contains('* ✓ tizen'));
    });

    test('still applies partial score for non-WASM web with out-of-tree', () {
      final section = buildReport(
        tags: [PanaTags.sdkFlutter, PanaTags.platformWeb, 'platform:tizen'],
      );

      expect(section.grantedPoints, 10);
      expect(section.status, ReportStatus.partial);
      expect(
        section.summary,
        contains(
          '### [~] 10/20 points: Supports 1 of 6 possible platforms '
          '(iOS, Android, **Web**, Windows, macOS, Linux) and **tizen**',
        ),
      );
    });

    test(
      'still applies partial score for Darwin legacy build with out-of-tree',
      () {
        final section = buildReport(
          tags: [
            PanaTags.sdkFlutter,
            PanaTags.platformIos,
            'platform:tizen',
            PanaTags.isDarwinLegacyNativeBuild,
          ],
        );

        expect(section.grantedPoints, 10);
        expect(section.status, ReportStatus.partial);
      },
    );

    test('scores 0 when no platforms are supported', () {
      final section = buildReport(
        tags: [PanaTags.sdkDart, 'platform:'],
        usesFlutter: false,
      );

      expect(section.grantedPoints, 0);
      expect(section.status, ReportStatus.failed);
      expect(
        section.summary,
        contains(
          '### [x] 0/20 points: Supports 0 of 6 possible platforms '
          '(iOS, Android, Web, Windows, macOS, Linux)',
        ),
      );
    });

    test('keeps existing wording for standard-only platforms', () {
      final section = buildReport(
        tags: [
          PanaTags.sdkDart,
          PanaTags.platformAndroid,
          PanaTags.platformLinux,
        ],
        usesFlutter: false,
      );

      expect(section.grantedPoints, 20);
      expect(section.status, ReportStatus.passed);
      expect(
        section.summary,
        contains(
          '### [*] 20/20 points: Supports 2 of 6 possible platforms '
          '(iOS, **Android**, Web, Windows, macOS, **Linux**)',
        ),
      );
    });
  });

  group('Kotlin built-in detection in report', () {
    test('Shows warning if legacy Kotlin is used', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          sdkConstraint: '^3.0.0',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'android': <String, dynamic>{'pluginClass': 'MyPlugin'},
                },
              },
            },
          },
          extraFiles: [
            d.dir('android', [
              d.file('build.gradle', '''
                apply plugin: 'com.android.library'
                apply plugin: 'kotlin-android'
              '''),
            ]),
          ],
        ),
      ]);
      await descriptor.create();

      final reportSection = await multiPlatform(
        PackageContext(
          sharedContext: SharedAnalysisContext(
            toolEnvironment: await ToolEnvironment.create(),
          ),
          packageDir: '${descriptor.io.path}/my_package',
        ),
      );

      expect(
        reportSection.grantedPoints,
        20,
      ); // Score should not be affected yet
      expect(
        reportSection.summary,
        contains(
          'Legacy Kotlin configuration detected in `android/build.gradle`.',
        ),
      );
      expect(
        reportSection.summary,
        contains('In the future, this might affect scoring.'),
      );
    });

    test('No warning if modern Kotlin is used', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          sdkConstraint: '^3.0.0',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'android': <String, dynamic>{'pluginClass': 'MyPlugin'},
                },
              },
            },
          },
          extraFiles: [
            d.dir('android', [
              d.file('build.gradle', '''
                plugins {
                    id("com.android.library")
                }
              '''),
            ]),
          ],
        ),
      ]);
      await descriptor.create();

      final reportSection = await multiPlatform(
        PackageContext(
          sharedContext: SharedAnalysisContext(
            toolEnvironment: await ToolEnvironment.create(),
          ),
          packageDir: '${descriptor.io.path}/my_package',
        ),
      );

      expect(reportSection.grantedPoints, 20);
      expect(
        reportSection.summary,
        isNot(contains('Legacy Kotlin plugin DSL detected')),
      );
      expect(reportSection.summary, contains('Built-in Kotlin-ready'));
    });
  });
}
