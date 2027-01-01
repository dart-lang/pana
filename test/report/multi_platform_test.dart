// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:pana/pana.dart';
import 'package:pana/src/package_context.dart';
import 'package:pana/src/report/multi_platform.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../package_descriptor.dart';

void main() {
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

  group('Native AOT (dart:mirrors) detection in report', () {
    test(
      'Partial score and explanation for direct dart:mirrors import',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            sdkConstraint: '^3.0.0',
            lib: [
              d.file('my_package.dart', '''
import 'dart:mirrors';

Object system() => currentMirrorSystem();
'''),
            ],
          ),
        ]);
        await descriptor.create();

        final reportSection = await multiPlatform(
          PackageContext(
            sharedContext: SharedAnalysisContext(
              toolEnvironment: await ToolEnvironment.create(),
            ),
            packageDir: p.join(descriptor.io.path, 'my_package'),
          ),
        );

        expect(reportSection.grantedPoints, 10);
        expect(reportSection.status, ReportStatus.partial);
        expect(reportSection.summary, contains('Native AOT compatibility:'));
        expect(
          reportSection.summary,
          contains('Package not compatible with runtime native-aot'),
        );
        expect(reportSection.summary, contains('* `dart:mirrors`'));
        expect(
          reportSection.summary,
          contains('https://dart.dev/resources/dart-4-migration#dart-mirrors'),
        );
        expect(
          reportSection.summary,
          contains('https://github.com/dart-lang/sdk/issues/44489'),
        );
      },
    );

    test(
      'Partial score and transitive import chain for indirect dart:mirrors',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'mirror_dep',
            sdkConstraint: '^3.0.0',
            lib: [
              d.file('mirror_dep.dart', '''
import 'dart:mirrors';

Object system() => currentMirrorSystem();
'''),
            ],
          ),
          packageWithPathDeps(
            'my_package',
            sdkConstraint: '^3.0.0',
            dependencies: ['mirror_dep'],
            lib: [
              d.file('my_package.dart', '''
import 'package:mirror_dep/mirror_dep.dart';

Object run() => system();
'''),
            ],
          ),
        ]);
        await descriptor.create();

        final reportSection = await multiPlatform(
          PackageContext(
            sharedContext: SharedAnalysisContext(
              toolEnvironment: await ToolEnvironment.create(),
            ),
            packageDir: p.join(descriptor.io.path, 'my_package'),
          ),
        );

        expect(reportSection.grantedPoints, 10);
        expect(reportSection.status, ReportStatus.partial);
        expect(
          reportSection.summary,
          contains('`package:mirror_dep/mirror_dep.dart`'),
        );
        expect(reportSection.summary, contains('* `dart:mirrors`'));
      },
    );

    test(
      'Full score and no mirrors warning for AOT-compatible package',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            sdkConstraint: '^3.0.0',
            lib: [
              d.file('my_package.dart', '''
import 'dart:io';

bool get isLinux => Platform.isLinux;
'''),
            ],
          ),
        ]);
        await descriptor.create();

        final reportSection = await multiPlatform(
          PackageContext(
            sharedContext: SharedAnalysisContext(
              toolEnvironment: await ToolEnvironment.create(),
            ),
            packageDir: p.join(descriptor.io.path, 'my_package'),
          ),
        );

        expect(reportSection.grantedPoints, 20);
        expect(reportSection.status, ReportStatus.passed);
        expect(
          reportSection.summary,
          isNot(contains('Native AOT compatibility:')),
        );
        expect(reportSection.summary, isNot(contains('dart:mirrors')));
      },
    );

    test(
      'Full score and no mirrors warning for web-only WASM package',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            sdkConstraint: '^3.3.0',
            lib: [
              d.file('my_package.dart', '''
import 'dart:js_interop';

@JS()
external String get greeting;
'''),
            ],
          ),
        ]);
        await descriptor.create();

        final reportSection = await multiPlatform(
          PackageContext(
            sharedContext: SharedAnalysisContext(
              toolEnvironment: await ToolEnvironment.create(),
            ),
            packageDir: p.join(descriptor.io.path, 'my_package'),
          ),
        );

        expect(reportSection.grantedPoints, 20);
        expect(reportSection.status, ReportStatus.passed);
        expect(
          reportSection.summary,
          isNot(contains('Native AOT compatibility:')),
        );
        expect(reportSection.summary, isNot(contains('dart:mirrors')));
      },
    );
  });
}
