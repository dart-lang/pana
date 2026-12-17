// Copyright (c) 2019, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:pana/src/tag/pana_tags.dart';
import 'package:pana/src/tag/tagger.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../package_descriptor.dart';

void _expectTagging(
  void Function(List<String>, List<Explanation>) f, {
  Object? tags = anything,
  Object? explanations = anything,
}) {
  final actualTags = <String>[];
  final actualExplanations = <Explanation>[];
  f(actualTags, actualExplanations);
  expect(actualTags, tags);
  if (explanations != null) {
    expect(actualExplanations, explanations);
  }
}

void main() {
  group('end2end tests', () {
    test('minimal', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [d.file('my_package.dart', 'int fourtyTwo() => 42;')],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.sdkTags,
        tags: {'sdk:dart', 'sdk:flutter'},
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.platformTags,
        tags: {
          'platform:ios',
          'platform:android',
          'platform:web',
          'platform:linux',
          'platform:windows',
          'platform:macos',
        },
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.runtimeTags,
        tags: {'runtime:native-jit', 'runtime:native-aot', 'runtime:web'},
        explanations: isEmpty,
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });
    test('analyzes the primary library', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('a.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
            d.file('my_package.dart', '''
import 'dart:html';
int fourtyThree() => 43;
'''),
            d.file('z.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:dart', 'sdk:flutter'});
      _expectTagging(tagger.platformTags, tags: {'platform:web'});
      _expectTagging(tagger.runtimeTags, tags: {'runtime:web'});
    });
    test('no library named after package', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('other.dart', '''
import 'dart:mirrors';
int fourtyTwo() => 42;
'''),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:dart'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:linux', 'platform:macos', 'platform:windows'},
      );
      _expectTagging(tagger.runtimeTags, tags: {'runtime:native-jit'});
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('flutter old style plugins', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('a.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'iosPrefix': 'my_package',
                'androidPackage': 'my,.android.package',
              },
            },
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:ios', 'platform:android'},
      );
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
    });

    test('flutter old style plugins2', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {'iosPrefix': 'my_package'},
            },
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:ios', 'platform:android'},
      );
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
    });

    test('using dart:mirrors disqualifies Flutter and aot', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:mirrors';
int fourtyTwo() => 42;
'''),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:dart'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:linux', 'platform:macos', 'platform:windows'},
      );
      _expectTagging(tagger.runtimeTags, tags: {'runtime:native-jit'});
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });
    test('using flutter plugin', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          dependencies: ['my_dependency'],
          lib: [
            d.file('my_package.dart', '''
import "package:my_dependency/my_dependency.dart";
import "dart:io";
int fourtyTwo() => fourtyThree() - 1;
'''),
          ],
        ),
        packageWithPathDeps(
          'my_dependency',
          lib: [d.file('my_dependency.dart', 'int fourtyThree() => 43;')],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, String>{},
                  'ios': <String, String>{},
                },
              },
            },
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(tagger.platformTags, tags: {'platform:ios'});
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });
    test('using flutter plugin2', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          dependencies: ['my_dependency'],
          lib: [
            d.file('my_package.dart', '''
import "package:my_dependency/my_dependency.dart";
import "dart:html";
int fourtyTwo() => fourtyThree() - 1;
'''),
          ],
        ),
        packageWithPathDeps(
          'my_dependency',
          lib: [d.file('my_dependency.dart', 'int fourtyThree() => 43;')],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, String>{},
                  'ios': <String, String>{},
                },
              },
            },
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(tagger.platformTags, tags: {'platform:web'});
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });
    test('Flutter plugins declarations are respected', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:io';
import 'package:my_package_linux/my_package_linux.dart';
int fourtyTwo() => 42;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, String>{},
                  'ios': <String, String>{},
                },
              },
            },
          },
          dependencies: ['my_package_linux'],
          extraFiles: [
            d.file('.packages', '''
my_package:lib/
my_package_linux:../my_package_linux/lib/
'''),
          ],
        ),
        packageWithPathDeps(
          'my_package_linux',
          lib: [
            d.file('my_package_linux.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, String>{},
                  'linux': <String, String>{},
                },
              },
            },
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:ios', 'platform:web'},
      );
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
    });

    test('Declaring top-level platforms', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'platforms': {'windows': null, 'android': null},
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter', 'sdk:dart'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:windows', 'platform:android'},
      );
      _expectTagging(
        tagger.runtimeTags,
        tags: ['runtime:native-aot', 'runtime:native-jit', 'runtime:web'],
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('Top-level platforms in dependency', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:io';
import 'package:my_package_linux/my_package_linux.dart';
int fourtyTwo() => 42;
'''),
          ],
          dependencies: ['my_package_linux'],
          extraFiles: [
            d.file('.packages', '''
my_package:lib/
my_package_linux:../my_package_linux/lib/
'''),
          ],
        ),
        packageWithPathDeps(
          'my_package_linux',
          lib: [
            d.file('my_package_linux.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'platforms': {'linux': null},
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(tagger.platformTags, tags: {'platform:linux'});
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('Using mirrors', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import "package:my_dependency/my_dependency.dart";
import "dart:io";
int fourtyTwo() => fourtyThree() - 1;
'''),
          ],
          dependencies: ['my_dependency'],
        ),
        packageWithPathDeps(
          'my_dependency',
          lib: [
            d.file('my_dependency.dart', '''
import 'dart:mirrors';
int fourtyThree() => 43;
'''),
            d.file('my_dependency_web.dart', '''
import 'dart:js';
int fourtyThree() => 43;
'''),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.sdkTags,
        tags: {'sdk:dart'},
        explanations: [
          _explanation(
            finding: 'Package is not compatible with the Flutter SDK.',
            explanation: startsWith(
              'Package is not compatible with the Flutter SDK. Because:',
            ),
          ),
        ],
      );
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:linux', 'platform:macos', 'platform:windows'},
        explanations: contains(
          _explanation(finding: 'Package not compatible with platform Android'),
        ),
      );
      _expectTagging(
        tagger.runtimeTags,
        tags: {'runtime:native-jit'},
        explanations: {
          _explanation(
            finding: 'Package not compatible with runtime native-aot',
            explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `package:my_dependency/my_dependency.dart` that imports:
* `dart:mirrors`''',
          ),
          _explanation(
            finding: 'Package not compatible with runtime js',
            explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:io`''',
          ),
        },
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('Configurable import', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import "package:my_dependency/my_dependency.dart" if (dart.library.js) "package:my_dependency/my_dependency_web.dart";;
int fourtyTwo() => fourtyThree() - 1;
'''),
          ],
          dependencies: ['my_dependency'],
        ),
        packageWithPathDeps(
          'my_dependency',
          lib: [
            d.file('my_dependency.dart', '''
import 'dart:io';
int fourtyThree() => 43;
'''),
            d.file('my_dependency_web.dart', '''
import 'dart:js';
int fourtyThree() => 43;
'''),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.sdkTags,
        tags: {'sdk:dart', 'sdk:flutter'},
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.platformTags,
        tags: {
          'platform:android',
          'platform:ios',
          'platform:windows',
          'platform:linux',
          'platform:macos',
          'platform:web',
        },
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.runtimeTags,
        tags: {'runtime:native-aot', 'runtime:native-jit', 'runtime:web'},
        explanations: isEmpty,
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('file: imports are ignored', () async {
      final descriptor = d.dir('cache', [
        d.dir('my_package', [
          d.dir('lib', [
            d.file('my_package.dart', '''
import 'file:/abc/def.dart';
int fourtyTwo() => 42;
'''),
          ]),
          d.dir('.dart_tool', [
            d.file(
              'package_config.json',
              json.encode({
                'configVersion': 2,
                'packages': [
                  {
                    'name': 'my_package',
                    'rootUri': '..',
                    'packageUri': 'lib/',
                    'languageVersion': '2.12',
                  },
                ],
              }),
            ),
          ]),
          d.file('pubspec.yaml', '''
name: my_package
'''),
        ]),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.sdkTags,
        tags: {'sdk:dart', 'sdk:flutter'},
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.platformTags,
        tags: {
          'platform:ios',
          'platform:android',
          'platform:web',
          'platform:linux',
          'platform:windows',
          'platform:macos',
        },
        explanations: isEmpty,
      );

      _expectTagging(
        tagger.runtimeTags,
        tags: {'runtime:native-jit', 'runtime:native-aot', 'runtime:web'},
        explanations: isEmpty,
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('no dart files', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [d.file('asset.json', '{"status": "ok"}')],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.sdkTags,
        tags: {'sdk:dart', 'sdk:flutter'},
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.platformTags,
        tags: {
          'platform:ios',
          'platform:android',
          'platform:web',
          'platform:linux',
          'platform:windows',
          'platform:macos',
        },
        explanations: isEmpty,
      );
      _expectTagging(
        tagger.runtimeTags,
        tags: {'runtime:native-jit', 'runtime:native-aot', 'runtime:web'},
        explanations: isEmpty,
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });
    test('no dart files with Flutter plugins declarations', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [d.file('asset.json', '{"status": "ok"}')],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, String>{},
                  'ios': <String, String>{},
                },
              },
            },
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.sdkTags, tags: {'sdk:flutter'});
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:ios', 'platform:web'},
      );
      _expectTagging(tagger.runtimeTags, tags: isEmpty);
      _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
    });
  });

  group('out-of-tree platforms', () {
    test('PanaTags.platform formats tag', () {
      expect(PanaTags.platform('steamos'), 'platform:steamos');
    });

    test('top-level platforms with out-of-tree platform only', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'platforms': {'steamos': null},
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:steamos'},
        explanations: allOf(
          hasLength(6),
          everyElement(
            _explanation(
              explanation: contains(
                'that declares support for platforms: `steamos`.',
              ),
            ),
          ),
        ),
      );
    });

    test('top-level platforms with mixed in-tree and out-of-tree', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'platforms': {'android': null, 'steamos': null, 'my_os_2': null},
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:android', 'platform:steamos', 'platform:my_os_2'},
        explanations: allOf(
          hasLength(5),
          everyElement(
            _explanation(
              explanation: contains(
                'that declares support for platforms: `Android`, `steamos`, `my_os_2`.',
              ),
            ),
          ),
        ),
      );
    });

    test(
      'flutter.plugin.platforms with out-of-tree platforms and custom fields',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            pubspecExtras: {
              'environment': {'flutter': '>=3.0.0'},
              'flutter': {
                'plugin': {
                  'implements': 'url_launcher',
                  'platforms': {
                    'steamos': {
                      'pluginClass': 'UrlLauncherPlugin',
                      'steamosCustom': 'hello',
                    },
                    'tizen': {'tizenOnlyField': 42},
                    'watchos': {
                      'ffiPlugin': true,
                      'ffiSymbols': ['launch'],
                      'dartPluginClass': 'UrlLauncherWatchos',
                    },
                  },
                },
              },
            },
          ),
        ]);
        await descriptor.create();
        final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
        _expectTagging(
          tagger.platformTags,
          tags: {'platform:steamos', 'platform:tizen', 'platform:watchos'},
          explanations: allOf(
            hasLength(6),
            everyElement(
              _explanation(
                explanation: contains(
                  'that declares support for platforms: `steamos`, `tizen`, `watchos`.',
                ),
              ),
            ),
          ),
        );
        _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
      },
    );

    test(
      'flutter.plugin.platforms with mixed in-tree and out-of-tree',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            pubspecExtras: {
              'environment': {'flutter': '>=3.0.0'},
              'flutter': {
                'plugin': {
                  'platforms': {
                    'android': {'default_package': 'my_package_android'},
                    'steamos': {'default_package': 'my_package_steamos'},
                  },
                },
              },
            },
          ),
        ]);
        await descriptor.create();
        final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
        _expectTagging(
          tagger.platformTags,
          tags: {'platform:android', 'platform:steamos'},
        );
      },
    );

    test('no dart files with out-of-tree Flutter plugin platform', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [d.file('asset.json', '{"status": "ok"}')],
          pubspecExtras: {
            'environment': {'flutter': '>=3.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'steamos': {'pluginClass': 'MyPlugin'},
                },
              },
            },
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.platformTags,
        tags: {'platform:steamos'},
        explanations: allOf(
          hasLength(6),
          everyElement(
            _explanation(
              explanation: contains(
                'that declares support for platforms: `steamos`.',
              ),
            ),
          ),
        ),
      );
      _expectTagging(tagger.flutterPluginTags, tags: {'is:plugin'});
    });

    test(
      'top-level platforms takes precedence over flutter.plugin.platforms',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'narrow_to_in_tree',
            pubspecExtras: {
              'platforms': {'android': null},
              'flutter': {
                'plugin': {
                  'platforms': {
                    'android': {'pluginClass': 'MyPlugin'},
                    'steamos': {'pluginClass': 'MyPlugin'},
                  },
                },
              },
            },
          ),
          packageWithPathDeps(
            'override_to_oot',
            pubspecExtras: {
              'platforms': {'steamos': null},
              'flutter': {
                'plugin': {
                  'platforms': {
                    'android': {'pluginClass': 'MyPlugin'},
                  },
                },
              },
            },
          ),
        ]);
        await descriptor.create();

        final narrowTagger = Tagger(
          p.join(descriptor.io.path, 'narrow_to_in_tree'),
        );
        _expectTagging(narrowTagger.platformTags, tags: {'platform:android'});

        final overrideTagger = Tagger(
          p.join(descriptor.io.path, 'override_to_oot'),
        );
        _expectTagging(overrideTagger.platformTags, tags: {'platform:steamos'});
      },
    );

    test('malformed platform keys are ignored', () async {
      final descriptor = d.dir('cache', [
        d.dir('my_package', [
          d.dir('lib', [d.file('my_package.dart', 'int f() => 1;')]),
          d.dir('.dart_tool', [
            d.file(
              'package_config.json',
              json.encode({
                'configVersion': 2,
                'packages': [
                  {
                    'name': 'my_package',
                    'rootUri': '..',
                    'packageUri': 'lib/',
                    'languageVersion': '3.0',
                  },
                ],
              }),
            ),
          ]),
          d.file('pubspec.yaml', '''
name: my_package
flutter:
  plugin:
    platforms:
      steamos:
        pluginClass: Good
      SteamOS:
        pluginClass: BadUpper
      Android:
        pluginClass: BadInTreeUpper
      my-os:
        pluginClass: BadHyphen
      foo-:
        pluginClass: BadTrailingHyphen
      2os:
        pluginClass: BadLeadingDigit
      -foo:
        pluginClass: BadLeadingHyphen
      _bar:
        pluginClass: BadLeadingUnderscore
      foo.bar:
        pluginClass: BadDot
      "":
        pluginClass: BadEmpty
      123:
        pluginClass: BadNonString
      true:
        pluginClass: BadBoolKey
'''),
        ]),
        packageWithPathDeps(
          'top_level_malformed',
          pubspecExtras: {
            'platforms': {
              'steamos': null,
              'SteamOS': null,
              'my-os': null,
              'foo-': null,
              '2os': null,
              '-foo': null,
              '_bar': null,
              'foo.bar': null,
              '': null,
            },
          },
        ),
      ]);
      await descriptor.create();

      final pluginTagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(pluginTagger.platformTags, tags: {'platform:steamos'});

      final topLevelTagger = Tagger(
        p.join(descriptor.io.path, 'top_level_malformed'),
      );
      _expectTagging(topLevelTagger.platformTags, tags: {'platform:steamos'});
    });

    test(
      'non-map and empty-map values under flutter.plugin.platforms are ignored for out-of-tree keys',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            pubspecExtras: {
              'flutter': {
                'plugin': {
                  'platforms': {
                    'implements': 'maplibre',
                    'steamos': null,
                    'empty_os': <String, Object>{},
                    'web': {'pluginClass': 'MyWebPlugin'},
                  },
                },
              },
            },
          ),
        ]);
        await descriptor.create();
        final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
        _expectTagging(
          tagger.platformTags,
          tags: {'platform:web'},
          explanations: allOf(
            hasLength(5),
            everyElement(
              _explanation(
                explanation: contains(
                  'that declares support for platforms: `Web`.',
                ),
              ),
            ),
          ),
        );
      },
    );

    test('asset platform filters do not affect platform tags', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'flutter': {
              'assets': [
                {
                  'path': 'assets/icons/',
                  'platforms': ['android', 'steamos'],
                },
              ],
              'shaders': [
                {
                  'path': 'shaders/blur.frag',
                  'platforms': ['tizen'],
                },
              ],
              'deferred-components': [
                {
                  'name': 'gallery',
                  'assets': [
                    {
                      'path': 'assets/gallery/',
                      'platforms': ['webos'],
                    },
                  ],
                },
              ],
            },
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.platformTags,
        tags: {
          'platform:android',
          'platform:ios',
          'platform:windows',
          'platform:linux',
          'platform:macos',
          'platform:web',
        },
        explanations: isEmpty,
      );
      _expectTagging(tagger.flutterPluginTags, tags: isEmpty);
    });

    test('dependency declaring only out-of-tree platform explains it', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          dependencies: ['steamos_dep'],
          lib: [
            d.file('my_package.dart', '''
import 'package:steamos_dep/steamos_dep.dart';
int f() => g();
'''),
          ],
        ),
        packageWithPathDeps(
          'steamos_dep',
          lib: [d.file('steamos_dep.dart', 'int g() => 1;')],
          pubspecExtras: {
            'platforms': {'steamos': null},
          },
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger(p.join(descriptor.io.path, 'my_package'));
      _expectTagging(
        tagger.platformTags,
        tags: isEmpty,
        explanations: allOf(
          hasLength(6),
          everyElement(
            _explanation(
              explanation: contains(
                '* `package:steamos_dep/steamos_dep.dart` that declares support for platforms: `steamos`.',
              ),
            ),
          ),
        ),
      );
    });
  });

  group('swift package manager tag', () {
    test('Works with ios/<package_name>/Package.swift', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'ios': <String, dynamic>{'pluginClass': ''},
                },
              },
            },
          },
          extraFiles: [
            d.dir('ios', [
              d.dir('my_package', [d.file('Package.swift')]),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.swiftPackageManagerPluginTag,
        tags: contains('is:swiftpm-plugin'),
      );
    });

    test('Works with darwin/package_name/Package.swift', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'ios': <String, dynamic>{
                    'sharedDarwinSource': true,
                    'pluginClass': '',
                  },
                  'macos': <String, dynamic>{
                    'sharedDarwinSource': true,
                    'pluginClass': '',
                  },
                },
              },
            },
          },
          extraFiles: [
            d.dir('darwin', [
              d.dir('my_package', [d.file('Package.swift')]),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.swiftPackageManagerPluginTag,
        tags: contains('is:swiftpm-plugin'),
      );
    });

    test('Doesn\'t analyze when there is no pluginClass', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'ios': <String, dynamic>{'sharedDarwinSource': true},
                  'macos': <String, dynamic>{'sharedDarwinSource': true},
                },
              },
            },
          },
          extraFiles: [
            d.dir('darwin', [d.dir('my_package')]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.swiftPackageManagerPluginTag, tags: isEmpty);
    });

    test('Fails with the wrong os/package_name/Package.swift', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          pubspecExtras: {
            'flutter': {
              'plugin': {
                'platforms': {
                  'macos': <String, dynamic>{'pluginClass': ''},
                },
              },
            },
          },
          extraFiles: [
            d.dir('ios', [
              d.dir('my_package', [d.file('Package.swift')]),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.swiftPackageManagerPluginTag,
        tags: contains('is:darwin-legacy-native-build'),
        explanations: contains(
          isA<Explanation>().having((e) => e.tag, 'tag', 'is:swiftpm-plugin'),
        ),
      );
    });

    test('Does not complain about non-plugins', () async {
      final descriptor = d.dir('cache', [packageWithPathDeps('my_package')]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.swiftPackageManagerPluginTag,
        tags: isEmpty,
        explanations: isEmpty,
      );
    });
  });

  group('wasm tag', () {
    test('Excluded by web plugin using dart:html', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
int fourtyTwo() => 42;
'''),
            d.file('my_package_web.dart', '''
import 'dart:html';
int fourtyThree() => 43;
'''),
          ],
          pubspecExtras: {
            'environment': {'flutter': '>=1.2.0<=2.0.0'},
            'flutter': {
              'plugin': {
                'platforms': {
                  'web': <String, dynamic>{
                    'pluginClass': 'MyPackageWeb',
                    'fileName': 'my_package_web.dart',
                  },
                },
              },
            },
          },
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.wasmReadyTag,
        tags: isNot(contains('is:wasm-ready')),
        explanations: [
          _explanation(
            finding: 'Package not compatible with runtime wasm',
            explanation: '''
Because:
* `package:my_package/my_package_web.dart` that imports:
* `dart:html`''',
            tag: 'is:wasm-ready',
          ),
        ],
      );
    });

    test('Excluded with dart:js', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:js';
'''),
          ],
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.wasmReadyTag,
        tags: isNot(contains('is:wasm-ready')),
      );
    });

    test('Excluded with dart:js_util', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:js_util';
'''),
          ],
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.wasmReadyTag,
        tags: isNot(contains('is:wasm-ready')),
      );
    });
    test('Excluded with dart:html', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
import 'dart:html';
'''),
          ],
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.wasmReadyTag,
        tags: isNot(contains('is:wasm-ready')),
      );
    });

    test(
      'Included with dart:ui, dart:ui_web dart:js_interop dart:js_interop_unsafe',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
import 'dart:ui';
import 'dart:ui_web';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
'''),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(tagger.wasmReadyTag, tags: contains('is:wasm-ready'));
      },
    );

    test('Included with dart.library.js_interop conditional export', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
          lib: [
            d.file('my_package.dart', '''
export 'src/native.dart'
    if (dart.library.js_interop) 'src/web.dart';
'''),
            d.dir('src', [
              d.file('native.dart', '''
import 'dart:io';
'''),
              d.file('web.dart', '''
import 'dart:js_interop';
'''),
            ]),
          ],
        ),
      ]);

      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(tagger.wasmReadyTag, tags: contains('is:wasm-ready'));
    });

    test(
      'Excluded with dart.library.html conditional export falling back to stub',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
export 'src/stub.dart'
    if (dart.library.html) 'src/web.dart';
'''),
              d.dir('src', [
                d.file('stub.dart', '''
int fourtyTwo() => 42;
'''),
                d.file('web.dart', '''
import 'dart:js_interop';
int fourtyTwo() => 42;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(
          tagger.wasmReadyTag,
          tags: isNot(contains('is:wasm-ready')),
          explanations: [
            _explanation(
              finding: 'Package not compatible with runtime wasm',
              explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:html`''',
              tag: 'is:wasm-ready',
            ),
          ],
        );
      },
    );

    test(
      'Excluded with dart.library.js_util conditional import alongside dart.library.io',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
import 'src/stub.dart'
    if (dart.library.io) 'src/native.dart'
    if (dart.library.js_util) 'src/web.dart';
'''),
              d.dir('src', [
                d.file('stub.dart', '''
int fourtyTwo() => 42;
'''),
                d.file('native.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
                d.file('web.dart', '''
import 'dart:js_interop';
int fourtyTwo() => 42;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(
          tagger.wasmReadyTag,
          tags: isNot(contains('is:wasm-ready')),
          explanations: [
            _explanation(
              finding: 'Package not compatible with runtime wasm',
              explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:js_util`''',
              tag: 'is:wasm-ready',
            ),
          ],
        );
      },
    );

    test(
      'Included with dual-branch dart.library.js_interop and dart.library.html conditional export',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
export 'src/stub.dart'
    if (dart.library.js_interop) 'src/web.dart'
    if (dart.library.html) 'src/web_legacy.dart';
export 'src/stub.dart'
    if (dart.library.html) 'src/web_legacy.dart'
    if (dart.library.js_interop) 'src/web.dart';
'''),
              d.dir('src', [
                d.file('stub.dart', '''
int fourtyTwo() => 42;
'''),
                d.file('web.dart', '''
import 'dart:js_interop';
int fourtyTwo() => 42;
'''),
                d.file('web_legacy.dart', '''
import 'dart:html';
int fourtyTwo() => 42;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(tagger.wasmReadyTag, tags: contains('is:wasm-ready'));
      },
    );

    test(
      'Excluded with dart.library.html conditional import falling back to dart:io default',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
import 'src/native_a.dart'
    if (dart.library.html) 'src/web_a.dart';
import 'src/native_b.dart'
    if (dart.library.html) 'src/web_b.dart';
'''),
              d.dir('src', [
                d.file('native_a.dart', '''
import 'dart:io';
int fourtyTwo() => 42;
'''),
                d.file('web_a.dart', '''
import 'dart:js_interop';
int fourtyTwo() => 42;
'''),
                d.file('native_b.dart', '''
import 'dart:io';
int fourtyThree() => 43;
'''),
                d.file('web_b.dart', '''
import 'dart:js_interop';
int fourtyThree() => 43;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(
          tagger.wasmReadyTag,
          tags: isNot(contains('is:wasm-ready')),
          explanations: [
            _explanation(
              finding: 'Package not compatible with runtime wasm',
              explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:html`''',
              tag: 'is:wasm-ready',
            ),
          ],
        );
      },
    );

    test(
      'Excluded with explicit dart.library.html == "true" conditional import',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
import 'src/stub.dart'
    if (dart.library.html == "true") 'src/web.dart';
'''),
              d.dir('src', [
                d.file('stub.dart', '''
int fourtyTwo() => 42;
'''),
                d.file('web.dart', '''
import 'dart:js_interop';
int fourtyTwo() => 42;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(
          tagger.wasmReadyTag,
          tags: isNot(contains('is:wasm-ready')),
          explanations: [
            _explanation(
              finding: 'Package not compatible with runtime wasm',
              explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:html`''',
              tag: 'is:wasm-ready',
            ),
          ],
        );
      },
    );

    test(
      'Excluded with 3-way dart.library.html and dart.library.ui conditional import',
      () async {
        final descriptor = d.dir('cache', [
          packageWithPathDeps(
            'my_package',
            lib: [
              d.file('my_package.dart', '''
import 'src/stub.dart'
    if (dart.library.html) 'src/web.dart'
    if (dart.library.ui) 'src/flutter_native.dart';
'''),
              d.dir('src', [
                d.file('stub.dart', '''
int fourtyTwo() => 42;
'''),
                d.file('web.dart', '''
import 'dart:html';
int fourtyTwo() => 42;
'''),
                d.file('flutter_native.dart', '''
import 'dart:ui';
int fourtyTwo() => 42;
'''),
              ]),
            ],
          ),
        ]);

        await descriptor.create();
        final tagger = Tagger('${descriptor.io.path}/my_package');
        _expectTagging(
          tagger.wasmReadyTag,
          tags: isNot(contains('is:wasm-ready')),
          explanations: [
            _explanation(
              finding: 'Package not compatible with runtime wasm',
              explanation: '''
Because:
* `package:my_package/my_package.dart` that imports:
* `dart:html`''',
              tag: 'is:wasm-ready',
            ),
          ],
        );
      },
    );
  });

  group('kotlin plugin tag', () {
    test('No legacy Kotlin -> no tag', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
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
                    // No KGP
                }
              '''),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.kotlinPluginTag,
        tags: contains('is:built-in-kotlin'),
      );
    });

    test('Legacy Kotlin KGP in Groovy -> tag and explanation', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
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
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.kotlinPluginTag,
        tags: isNot(contains('is:built-in-kotlin')),
        explanations: contains(
          _explanation(
            finding: contains(
              'Legacy Kotlin configuration detected in `android/build.gradle`.',
            ),
            tag: 'is:built-in-kotlin',
          ),
        ),
      );
    });

    test('Legacy Kotlin KGP in Kotlin DSL -> tag and explanation', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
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
              d.file('build.gradle.kts', '''
                plugins {
                    id("com.android.library")
                    id("org.jetbrains.kotlin.android")
                }
              '''),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.kotlinPluginTag,
        tags: isNot(contains('is:built-in-kotlin')),
        explanations: contains(
          _explanation(
            finding: contains(
              'Legacy Kotlin configuration detected in `android/build.gradle.kts`.',
            ),
            tag: 'is:built-in-kotlin',
          ),
        ),
      );
    });

    test('Legacy kotlinOptions in Groovy -> tag and explanation', () async {
      final descriptor = d.dir('cache', [
        packageWithPathDeps(
          'my_package',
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
                android {
                    kotlinOptions {
                        jvmTarget = '1.8'
                    }
                }
              '''),
            ]),
          ],
        ),
      ]);
      await descriptor.create();
      final tagger = Tagger('${descriptor.io.path}/my_package');
      _expectTagging(
        tagger.kotlinPluginTag,
        tags: isNot(contains('is:built-in-kotlin')),
        explanations: contains(
          _explanation(
            finding: contains(
              'Legacy Kotlin configuration detected in `android/build.gradle`.',
            ),
            tag: 'is:built-in-kotlin',
          ),
        ),
      );
    });
  });
}

Matcher _explanation({
  Object? finding = anything,
  Object? explanation = anything,
  Object? tag = anything,
}) {
  return allOf(HasFinding(finding), _HasDescription(explanation), _HasTag(tag));
}

class _HasDescription extends CustomMatcher {
  _HasDescription(Object? matcher)
    : super('Explanation with a', 'explanation', matcher);

  @override
  String? featureValueOf(Object? actual) => (actual as Explanation).explanation;
}

class HasFinding extends CustomMatcher {
  HasFinding(Object? matcher) : super('Explanation with a', 'finding', matcher);

  @override
  String featureValueOf(Object? actual) => (actual as Explanation).finding;
}

class _HasTag extends CustomMatcher {
  _HasTag(Object? matcher) : super('Explanation with a', 'tag', matcher);

  @override
  String? featureValueOf(Object? actual) => (actual as Explanation).tag;
}
