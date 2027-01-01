// Copyright (c) 2017, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cli_util/cli_util.dart' as cli;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'analysis_options.dart';
import 'code_problem.dart';
import 'internal_model.dart';
import 'logging.dart';
import 'model.dart' show PanaRuntimeInfo;
import 'package_analyzer.dart' show InspectOptions;
import 'sandbox_runner.dart';
import 'tool/format_output_parser.dart';
import 'tool/run_constrained.dart';
import 'utils.dart';
import 'version.dart';

const _dartFormatTimeout = Duration(minutes: 5);
const _defaultMaxFileCount = 10 * 1000 * 1000; // 10 million files
const _defaultMaxTotalLengthBytes = 2 * 1024 * 1024 * 1024; // 2 GiB

/// Configuration class for the SDKs.
class SdkConfig {
  /// The root directory of the SDK (in which there should be a `bin/` directory).
  final String? rootPath;

  /// The path (usually in `$HOME/.config` on Linux) where applications may
  /// store their local configuration data. This can be separately configured
  /// for each SDK, to prevent conflicting overrides of their own settings.
  final String? configHomePath;

  /// The SDK-specific environment.
  final Map<String, String> environment;

  SdkConfig({
    this.rootPath,
    this.configHomePath,
    this.environment = const <String, String>{},
  });

  /// Resolves symbolic links in the specified paths and extends [environment].
  Future<SdkConfig> _resolveAndExtend({
    required Map<String, String> environment,
  }) async {
    final resolvedRootPath = await _resolve(rootPath);
    final resolvedConfigHomePath = await _resolve(configHomePath);
    return SdkConfig(
      rootPath: resolvedRootPath,
      configHomePath: resolvedConfigHomePath,
      environment: {
        ...this.environment,
        ...environment,
        'XDG_CONFIG_HOME': ?resolvedConfigHomePath,
      },
    );
  }
}

class ToolEnvironment {
  final String? pubCacheDir;
  final _DartSdk _dartSdk;
  PanaRuntimeInfo? _runtimeInfo;
  final List<String>? _dartdocCommand;
  final String? _dartdocVersion;
  final List<String>? _apitoolCommand;
  final String? _apitoolVersion;
  final SandboxRunner _sandboxRunner;

  bool _globalDartdocActivated = false;
  bool _globalApitoolActivated = false;

  ToolEnvironment._(
    this.pubCacheDir,
    this._dartSdk,
    this._dartdocCommand,
    this._dartdocVersion,
    this._apitoolCommand,
    this._apitoolVersion,
    this._sandboxRunner,
  );

  ToolEnvironment.fake({
    this.pubCacheDir,
    Map<String, String> environment = const <String, String>{},
    required PanaRuntimeInfo runtimeInfo,
  }) : _dartSdk = _DartSdk._(SdkConfig(environment: environment)),
       _dartdocCommand = null,
       _dartdocVersion = null,
       _apitoolCommand = null,
       _apitoolVersion = null,
       _runtimeInfo = runtimeInfo,
       _sandboxRunner = SandboxRunner(null);

  PanaRuntimeInfo get runtimeInfo => _runtimeInfo!;

  /// Root directory of the configured Dart SDK, if explicitly set.
  String? get dartSdkDir => _dartSdk._config.rootPath;

  Future<void> _init() async {
    final dartVersionResult = await _sandboxRunner.runSandboxed(
      [..._dartSdk.dartCmd, '--version'],
      environment: _dartSdk.environment,
      throwOnError: true,
      writableConfigHome: true,
    );
    final dartSdkInfo = DartSdkInfo.parse(dartVersionResult.asJoinedOutput);
    Map<String, dynamic>? flutterVersions;
    try {
      flutterVersions = await _getFlutterVersion();
    } catch (e) {
      log.warning('Unable to detect Flutter version.', e);
    }
    _runtimeInfo = PanaRuntimeInfo(
      panaVersion: packageVersion,
      sdkVersion: dartSdkInfo.version.toString(),
      flutterVersions: flutterVersions,
    );
  }

  static Future<ToolEnvironment> create({
    SdkConfig? dartSdkConfig,
    SdkConfig? flutterSdkConfig,
    String? pubCacheDir,
    String? pubHostedUrl,

    /// When specified, this binary will be used to generate the documentation.
    ///
    /// When specified, the dartdoc version parameter will be ignored
    /// (`pub global activate` will not run).
    List<String>? dartdocCommand,

    /// When specified, this version of `dartdoc` will be initialized
    /// through `dart pub global activate` and used with `dart pub global run`,
    /// otherwise the SDK's will be used.
    ///
    /// Note: To use the latest `dartdoc`, use the version value `any`.
    String? dartdocVersion,

    /// When specified, this binary will be used to compute public API diffs.
    List<String>? apitoolCommand,

    /// When specified, this version of `api_summary` will be initialized
    /// through `dart pub global activate`.
    String? apitoolVersion,

    /// When true, the analysis_options.yaml's `include` references will be used.
    bool? useAnalysisIncludes,

    /// When a sandbox environment is present, this identifies the executable path
    /// which will be used to prepend subprocess calls.
    String? sandboxRunner,
  }) async {
    dartSdkConfig = SdkConfig(
      rootPath: dartSdkConfig?.rootPath ?? cli.sdkPath,
      configHomePath: dartSdkConfig?.configHomePath,
      environment: dartSdkConfig?.environment ?? const <String, String>{},
    );
    flutterSdkConfig ??= SdkConfig();
    final resolvedPubCache = await _resolve(pubCacheDir);

    final origPubEnvValue = Platform.environment[_pubEnvironmentKey] ?? '';
    final origPubEnvValues = origPubEnvValue
        .split(':')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);

    final env = <String, String>{
      'CI': 'true', // suppresses analytics for both Dart and Flutter
      _pubCacheKey: ?resolvedPubCache,
      'PUB_HOSTED_URL': ?pubHostedUrl,
      _pubEnvironmentKey: [...origPubEnvValues, 'bot.pkg_pana'].join(':'),
    };

    final resolvedFlutterRoot = await _resolve(
      flutterSdkConfig.rootPath ?? Platform.environment['FLUTTER_ROOT'],
    );
    if (resolvedFlutterRoot == null) {
      log.warning(
        'Flutter SDK path was not specified, pana will use the default '
        'Dart SDK to run `dart analyze` on Flutter packages.',
      );
    }
    final toolEnv = ToolEnvironment._(
      resolvedPubCache,
      await _DartSdk.detect(dartSdkConfig, {
        ...env,
        'FLUTTER_ROOT': ?resolvedFlutterRoot,
      }),
      dartdocCommand,
      dartdocVersion,
      apitoolCommand,
      apitoolVersion,
      SandboxRunner(sandboxRunner),
    );
    await toolEnv._init();
    return toolEnv;
  }

  /// Downloads and unpacks a package archive into the [outputDir] path
  /// using the `dart pub unpack` command.
  Future<void> unpack({
    required String package,
    String? version,
    String? pubHostedUrl,
    required String outputDir,
  }) async {
    final param = [package, ?version].join(':');
    final targetDir = Directory(outputDir);
    if (await targetDir.exists()) {
      await targetDir.delete(recursive: true);
    }
    await withTempDir((downloadDir) async {
      Future<PanaProcessResult> runPubUnpack({bool verbose = false}) async {
        return await _sandboxRunner.runSandboxed(
          [
            ..._dartSdk.pubCmd,
            'unpack',
            param,
            '--output',
            downloadDir,
            '--no-resolve',
          ],
          environment: {
            ..._dartSdk.environment,
            'PUB_HOSTED_URL': ?pubHostedUrl,
          },
          throwOnError: !verbose,
          outputFolder: downloadDir,
          needsNetwork: true,
          writableConfigHome: true,
          writablePubCacheDir: true,
        );
      }

      final firstRun = await runPubUnpack();
      if (firstRun.wasError) {
        await runPubUnpack(verbose: true); // will throw exception on error
      }
      final subdir = Directory(
        downloadDir,
      ).listSync(followLinks: false).whereType<Directory>().single;
      await subdir.rename(targetDir.path);
    });
  }

  Future<T> _withRestrictedAnalysisOptions<T>(
    String packageDir,
    Future<T> Function() fn,
  ) async {
    final optionsPath = p.join(packageDir, 'analysis_options.yaml');
    final originalOptions = await readRegularFileOrNull(optionsPath);
    final rawOptionsContent = await getDefaultAnalysisOptionsYaml();
    final customOptionsContent = updatePassthroughOptions(
      original: originalOptions,
      custom: rawOptionsContent,
    );
    var completed = false;
    try {
      await writeRegularFile(
        optionsPath,
        customOptionsContent,
        replaceLink: true,
      );
      final result = await fn();
      completed = true;
      return result;
    } finally {
      try {
        if (originalOptions == null) {
          await deleteFileOrLink(optionsPath);
        } else {
          await writeRegularFile(
            optionsPath,
            originalOptions,
            replaceLink: true,
          );
        }
      } on FileSystemException {
        if (completed) rethrow;
      }
    }
  }

  /// Runs `dart analyze --format machine` and returns the parsed [CodeProblem]s that apply.
  Future<List<CodeProblem>> runAnalyze(
    String packageDir,
    bool usesFlutter, {
    required InspectOptions inspectOptions,
  }) async {
    return await runAnalyzer(
      packageDir,
      '.',
      usesFlutter,
      inspectOptions: inspectOptions,
    );
  }

  /// Runs `dart analyze --format machine` and returns the parsed [CodeProblem]s that apply.
  ///
  /// Warning: the method takes [dir] as a generic parameter, but all real-world usage should
  ///          call it only with `.`, the parameter is kept only for API-level backwards compatibility,
  ///          and will be removed in a future breaking change.
  @Deprecated('Call `runAnalyze` without the [dir] parameter instead.')
  Future<List<CodeProblem>> runAnalyzer(
    String packageDir,
    String dir,
    bool usesFlutter, {
    required InspectOptions inspectOptions,
  }) async {
    return await _withRestrictedAnalysisOptions(packageDir, () async {
      final problemSink = _AnalyzerProblemSink(projectDir: packageDir);
      final proc = await _sandboxRunner.runSandboxed(
        [
          ..._dartSdk.dartAnalyzeCmd,
          '--format',
          'machine',
          '--no-plugins',
          dir,
        ],
        environment: _dartSdk.environment,
        workingDirectory: packageDir,
        timeout: const Duration(minutes: 5),
        stdoutSink: problemSink,
      );
      if (proc.wasOutputExceeded) {
        throw ToolException(
          'Running `dart analyze` produced too large output.',
          proc,
        );
      }
      // `stdout` was consumed by [problemSink]; the joined output is `stderr`.
      final output = proc.asJoinedOutput;
      if (proc.wasTimeout) {
        throw ToolException('Running `dart analyze` timed out.', proc);
      }
      if ('\n$output'.contains('\nUnhandled exception:\n')) {
        if (output.contains('No dart files found at: .')) {
          log.warning('`dart analyze` found no files to analyze.');
        } else {
          log.severe('Bad input?: $output');
        }
        var errorMessage = '\n$output'
            .split('\nUnhandled exception:\n')[1]
            .split('\n')
            .first;
        throw ToolException('dart analyze exception: $errorMessage', proc);
      }
      final parseError = problemSink.parseError;
      if (parseError != null) {
        Error.throwWithStackTrace(parseError, problemSink.parseStackTrace!);
      }
      final problems = problemSink.problems.toSet().toList();
      problems.sort();
      return problems;
    });
  }

  Future<List<String>> filesNeedingFormat(
    String packageDir,
    bool usesFlutter,
  ) async {
    return _withRestrictedAnalysisOptions(packageDir, () async {
      await runPub(packageDir, usesFlutter: usesFlutter, command: 'get');

      final params = <String>[
        'format',
        '--output=none',
        '--set-exit-if-changed',
        '.',
      ];

      final result = await _sandboxRunner.runSandboxed(
        [..._dartSdk.dartCmd, ...params],
        workingDirectory: packageDir,
        environment: _dartSdk.environment,
        timeout: _dartFormatTimeout,
      );
      final output = result.asJoinedOutput;
      if (result.exitCode == 0 &&
          !output.contains('No file or directory found')) {
        return [];
      }

      return parseDartFormatOutput(
        packageDir: packageDir,
        exitCode: result.exitCode,
        output: output,
        result: result,
      );
    });
  }

  Future<Map<String, dynamic>> _getFlutterVersion() async {
    final rootPath = _dartSdk.environment['FLUTTER_ROOT'];
    if (rootPath != null) {
      final versionFile = File(
        p.join(rootPath, 'bin', 'cache', 'flutter.version.json'),
      );
      if (await versionFile.exists()) {
        final content = await versionFile.readAsString();
        return json.decode(content) as Map<String, dynamic>;
      }
      final oldVersionFile = File(p.join(rootPath, 'version'));
      if (await oldVersionFile.exists()) {
        return {'flutterVersion': await oldVersionFile.readAsString()};
      }
    }
    throw Exception('Flutter rootPath is missing');
  }

  Future<PanaProcessResult> runPub(
    String packageDir, {
    required bool usesFlutter,
    required String command,
    bool verbose = false,
    bool throwOnError = false,
    bool stripAllDevDependencies = false,
  }) async {
    return await _withStripAndAugmentPubspecYaml(packageDir, () async {
      return await _sandboxRunner.runSandboxed(
        [
          ..._dartSdk.pubCmd,
          ...[command, '--no-example', if (verbose) '--verbose'],
        ],
        workingDirectory: packageDir,
        environment: {..._dartSdk.environment},
        needsNetwork: true,
        writableConfigHome: true,
        writablePubCacheDir: true,
        writableCurrentDir: true,
        throwOnError: throwOnError,
      );
    }, stripAllDevDependencies: stripAllDevDependencies);
  }

  Future<Outdated> runPubOutdated(
    String packageDir, {
    List<String> args = const [],
    required bool usesFlutter,
  }) async {
    final pubCmd = _dartSdk.pubCmd;
    final cmdLabel = usesFlutter ? 'flutter' : 'dart';
    return await _withStripAndAugmentPubspecYaml(packageDir, () async {
      Future<PanaProcessResult> runPubGet({bool verbose = false}) async {
        final pr = await _sandboxRunner.runSandboxed(
          [...pubCmd, 'get', '--no-example', if (verbose) '--verbose'],
          environment: _dartSdk.environment,
          workingDirectory: packageDir,
          needsNetwork: true,
          writableConfigHome: true,
          writableCurrentDir: true,
          writablePubCacheDir: true,
        );
        return pr;
      }

      var pubGetOutput = await runPubGet();
      // Flutter on CI may download additional assets, which will change
      // the output and won't match the expected on in the golden files.
      // Running a second `pub get` will make sure that the output is consistent.
      if (usesFlutter) {
        pubGetOutput = await runPubGet();
      }
      // Fail if it is still an error.
      if (pubGetOutput.wasError) {
        log.info('Re-running with verbose output:');
        final rerun = await runPubGet(verbose: true);
        log.info(rerun.asJoinedOutput);

        // Stripping extra verbose log lines which make Flutter differ on different environment.
        final stderr = ProcessOutput.from(
          pubGetOutput.stderr.asString
              .split('---- Log transcript ----\n')
              .first
              .split('pub get failed (1;')
              .first,
        );
        final pr = pubGetOutput.change(stderr: stderr);
        throw ToolException(
          '`$cmdLabel pub get` failed:\n\n```\n${pr.asTrimmedOutput}\n```',
          pr,
        );
      }

      Future<PanaProcessResult> runPubOutdated({bool verbose = false}) async {
        return await _sandboxRunner.runSandboxed(
          [...pubCmd, 'outdated', if (verbose) '--verbose', ...args],
          environment: _dartSdk.environment,
          workingDirectory: packageDir,
          needsNetwork: true,
          writableConfigHome: true,
          writableCurrentDir: true,
          writablePubCacheDir: true,
        );
      }

      final result = await runPubOutdated();
      // Fail if it is still an error.
      if (result.wasError) {
        log.info('Re-running with verbose output:');
        final rerun = await runPubOutdated(verbose: true);
        log.info(rerun.asJoinedOutput);

        throw ToolException(
          '`$cmdLabel pub outdated` failed:\n\n```\n${result.asTrimmedOutput}\n```',
          result,
        );
      } else {
        final outdated = Outdated.fromJson(result.parseJson());
        final lockContent =
            yamlToJson(
              await readRegularFile(p.join(packageDir, 'pubspec.lock')),
            ) ??
            const {};
        final lockPackages = lockContent['packages'];
        if (lockPackages is! Map<String, dynamic>) {
          throw ToolException(
            '`$cmdLabel pub outdated` failed to generate a valid `pubspec.lock`.',
          );
        }
        final sdkPackages = lockPackages.entries
            .where((e) {
              final data = e.value;
              if (data is! Map<String, dynamic>) {
                return false;
              }
              return data['source'] == 'sdk';
            })
            .map((e) => e.key)
            .toSet();
        return Outdated(
          outdated.packages
              .where((p) => !sdkPackages.contains(p.package))
              .toList(),
        );
      }
    }, stripAllDevDependencies: true);
  }

  Future<PanaProcessResult> dartdoc(
    String packageDir,
    String outputDir, {
    Duration? timeout,
    required bool usesFlutter,
  }) async {
    final sdkDir = usesFlutter
        ? (_dartSdk.flutterRootEnvVar != null
              ? p.join(_dartSdk.flutterRootEnvVar!, 'bin', 'cache', 'dart-sdk')
              : null)
        : _dartSdk._config.rootPath;
    final optOutDartdocSanitizeHtml =
        Platform.environment['PANA_OPT_OUT_DARTDOC_SANITIZE_HTML'] == 'true';
    final args = [
      '--output',
      outputDir,
      if (!optOutDartdocSanitizeHtml) '--sanitize-html',
      '--max-file-count',
      '$_defaultMaxFileCount',
      '--max-total-size',
      '$_defaultMaxTotalLengthBytes',
      '--no-validate-links',
      if (sdkDir != null) ...['--sdk-dir', sdkDir],
    ];

    if (_dartdocCommand != null && _dartdocCommand.isNotEmpty) {
      return await _sandboxRunner.runSandboxed(
        [..._dartdocCommand, ...args],
        workingDirectory: packageDir,
        environment: _dartSdk.environment,
        timeout: timeout,
        outputFolder: outputDir,
      );
    }

    if (_dartdocVersion == 'sdk') {
      return await _sandboxRunner.runSandboxed(
        [..._dartSdk.dartCmd, 'doc', ...args],
        workingDirectory: packageDir,
        environment: _dartSdk.environment,
        timeout: timeout,
        outputFolder: outputDir,
        writableConfigHome: true,
        writablePubCacheDir: true,
      );
    } else {
      final command = _dartSdk.pubCmd;
      if (!_globalDartdocActivated) {
        await _sandboxRunner.runSandboxed(
          [
            ...command,
            'global',
            'activate',
            'dartdoc',
            if (_dartdocVersion != null) _dartdocVersion,
          ],
          environment: {
            ..._dartSdk.environment,
            'PUB_HOSTED_URL': 'https://pub.dev',
          },
          throwOnError: true,
          needsNetwork: true,
          writableConfigHome: true,
          writablePubCacheDir: true,
        );
        _globalDartdocActivated = true;
      }
      return await _sandboxRunner.runSandboxed(
        [...command, 'global', 'run', 'dartdoc', ...args],
        workingDirectory: packageDir,
        environment: {
          ..._dartSdk.environment,
          'PUB_HOSTED_URL': 'https://pub.dev',
        },
        timeout: timeout,
        outputFolder: outputDir,
        writableConfigHome: true,
        writablePubCacheDir: true,
      );
    }
  }

  /// Runs `api_summary diff` as a sandboxed subprocess between [oldPackageDir]
  /// and [newPackageDir], writing a JSON report to [reportFilePath] and
  /// optionally the canonical `api.json` of [newPackageDir] to
  /// [newSummaryOutputPath].
  Future<PanaProcessResult> apiSummaryDiff({
    required String oldPackageDir,
    required String newPackageDir,
    required String reportFilePath,
    String? newSummaryOutputPath,
    Duration? timeout,
  }) async {
    final sdkDir = _dartSdk._config.rootPath;
    final args = [
      'diff',
      '--old',
      oldPackageDir,
      '--new',
      newPackageDir,
      if (sdkDir != null) ...['--sdk-path', sdkDir],
      if (newSummaryOutputPath != null) ...[
        '--new-summary-output',
        newSummaryOutputPath,
      ],
      '--output',
      reportFilePath,
    ];
    return _runApiSummaryArgs(
      args,
      outputDir: p.dirname(reportFilePath),
      timeout: timeout,
    );
  }

  /// Runs `api_summary` on a single [packageDir], writing its canonical
  /// `api.json` summary to [outputFilePath].
  Future<PanaProcessResult> apiSummaryExtract({
    required String packageDir,
    required String outputFilePath,
    Duration? timeout,
  }) async {
    final sdkDir = _dartSdk._config.rootPath;
    final args = [
      '--package-path',
      packageDir,
      '--format',
      'json',
      if (sdkDir != null) ...['--sdk-path', sdkDir],
      '--output',
      outputFilePath,
    ];
    return _runApiSummaryArgs(
      args,
      outputDir: p.dirname(outputFilePath),
      timeout: timeout,
    );
  }

  Future<PanaProcessResult> _runApiSummaryArgs(
    List<String> args, {
    required String outputDir,
    Duration? timeout,
  }) async {
    final sdkDir = _dartSdk._config.rootPath;
    final sdkBinDir = sdkDir != null ? p.join(sdkDir, 'bin') : null;
    final currentPath = Platform.environment['PATH'] ?? '';
    final env = <String, String>{
      ..._dartSdk.environment,
      if (sdkBinDir != null)
        'PATH': [
          sdkBinDir,
          if (currentPath.isNotEmpty) currentPath,
        ].join(Platform.isWindows ? ';' : ':'),
    };

    if (_apitoolCommand != null && _apitoolCommand.isNotEmpty) {
      return await _sandboxRunner.runSandboxed(
        [..._apitoolCommand, ...args],
        environment: env,
        timeout: timeout,
        outputFolder: outputDir,
        writableConfigHome: true,
        writablePubCacheDir: true,
      );
    }

    final homeDir = Platform.environment['HOME'];
    final candidates = <String>[
      if (Platform.environment['API_SUMMARY_BINARY'] case final envBin?
          when envBin.isNotEmpty)
        envBin,
      if (!Platform.isWindows) '/home/worker/bin/api_summary',
      if (homeDir != null && homeDir.isNotEmpty)
        p.join(
          homeDir,
          '.pub-cache',
          'bin',
          Platform.isWindows ? 'api_summary.bat' : 'api_summary',
        ),
    ];
    if (_apitoolVersion == null) {
      for (final candidate in candidates) {
        if (await File(candidate).exists()) {
          return await _sandboxRunner.runSandboxed(
            [candidate, ...args],
            environment: env,
            timeout: timeout,
            outputFolder: outputDir,
            writableConfigHome: true,
            writablePubCacheDir: true,
          );
        }
      }
    }

    final command = _dartSdk.pubCmd;
    if (!_globalApitoolActivated) {
      await _sandboxRunner.runSandboxed(
        [
          ...command,
          'global',
          'activate',
          'api_summary',
          if (_apitoolVersion != null) _apitoolVersion,
        ],
        environment: {...env, 'PUB_HOSTED_URL': 'https://pub.dev'},
        throwOnError: true,
        needsNetwork: true,
        writableConfigHome: true,
        writablePubCacheDir: true,
      );
      _globalApitoolActivated = true;
    }
    return await _sandboxRunner.runSandboxed(
      [...command, 'global', 'run', 'api_summary', ...args],
      environment: {...env, 'PUB_HOSTED_URL': 'https://pub.dev'},
      timeout: timeout,
      outputFolder: outputDir,
      writableConfigHome: true,
      writablePubCacheDir: true,
    );
  }

  Future<R> _withStripAndAugmentPubspecYaml<R>(
    String packageDir,
    FutureOr<R> Function() fn, {
    bool stripAllDevDependencies = false,
  }) async {
    final now = DateTime.now();
    final pubspecBackup = await _stripAndAugmentPubspecYaml(
      packageDir,
      stripAllDevDependencies: stripAllDevDependencies,
    );

    // Create a backup of the pubspec_overrides.yaml entry without following
    // symlinks so dangling links are also moved aside and restored.
    final pubspecOverridesPath = p.join(packageDir, 'pubspec_overrides.yaml');
    final pubspecOverridesType = await FileSystemEntity.type(
      pubspecOverridesPath,
      followLinks: false,
    );
    FileSystemEntity? pubspecOverridesBackup;
    try {
      if (pubspecOverridesType != FileSystemEntityType.notFound) {
        final backupPath = p.join(
          packageDir,
          'pana-${now.millisecondsSinceEpoch}-pubspec_overrides.yaml',
        );
        final entity = switch (pubspecOverridesType) {
          FileSystemEntityType.link => Link(pubspecOverridesPath),
          FileSystemEntityType.directory => Directory(pubspecOverridesPath),
          _ => File(pubspecOverridesPath),
        };
        pubspecOverridesBackup = await entity.rename(backupPath);
      }
      return await fn();
    } finally {
      await pubspecOverridesBackup?.rename(pubspecOverridesPath);
      await pubspecBackup.rename(p.join(packageDir, 'pubspec.yaml'));
    }
  }

  /// Removes aspects of `pubspec.yaml` that are irrelevant when consuming the
  /// package or when preparing for analysis.
  ///
  /// * When [stripAllDevDependencies] is false, includes `dev_dependencies` that
  ///   are either from the SDK or have a version constraint without custom
  ///   host/path/git source, and removes path, git, or hosted `dev_dependencies`.
  ///   When [stripAllDevDependencies] is true, removes all `dev_dependencies`.
  /// * Removes `dependency_overrides`, `workspace`, and `resolution`.
  ///
  /// Returns the backup file with the original content.
  Future<File> _stripAndAugmentPubspecYaml(
    String packageDir, {
    bool stripAllDevDependencies = false,
  }) async {
    final now = DateTime.now();
    final backup = File(
      p.join(packageDir, 'pana-${now.millisecondsSinceEpoch}-pubspec.yaml'),
    );

    final pubspec = File(p.join(packageDir, 'pubspec.yaml'));
    final original = await readRegularFile(pubspec.path);
    final parsed = yamlToJson(original) ?? <String, dynamic>{};
    final oldDevDependencies = parsed.remove('dev_dependencies');
    if (!stripAllDevDependencies &&
        oldDevDependencies is Map<String, dynamic>) {
      final keptDevDependencies = <String, dynamic>{};
      for (final name in oldDevDependencies.keys) {
        final value = oldDevDependencies[name];

        // Do not keep path, git, or custom hosted dependencies.
        if (value is Map &&
            (value.containsKey('path') ||
                value.containsKey('git') ||
                value.containsKey('hosted'))) {
          continue;
        }

        keptDevDependencies[name] = value;
      }
      if (keptDevDependencies.isNotEmpty) {
        parsed['dev_dependencies'] = keptDevDependencies;
      }
    }

    parsed.remove('dependency_overrides');
    parsed.remove('workspace');
    parsed.remove('resolution');

    await pubspec.rename(backup.path);
    await writeRegularFile(pubspec.path, json.encode(parsed));

    return backup;
  }
}

class DartSdkInfo {
  static final _sdkRegexp = RegExp(
    r'Dart \w+ version:\s([^\s]+)(?:\s\((?:[^\)]+)\))?\s\(([^\)]+)\) on "(\w+)"',
  );

  // TODO: parse an actual `DateTime` here. Likely requires using pkg/intl
  final String? dateString;
  final String? platform;
  final Version version;

  DartSdkInfo._(this.version, this.dateString, this.platform);

  factory DartSdkInfo.parse(String versionOutput) {
    final match = _sdkRegexp.firstMatch(versionOutput);
    if (match == null) {
      throw FormatException('Couldn\'t parse Dart SDK version: $versionOutput');
    }
    final version = Version.parse(match[1]!);
    final dateString = match[2];
    final platform = match[3];

    return DartSdkInfo._(version, dateString, platform);
  }
}

const _pubCacheKey = 'PUB_CACHE';
const _pubEnvironmentKey = 'PUB_ENVIRONMENT';

String _join(String? path, String binDir, String executable) {
  var cmd = path == null ? executable : p.join(path, binDir, executable);
  if (Platform.isWindows) {
    final ext = executable == 'dart' ? 'exe' : 'bat';
    cmd = '$cmd.$ext';
  }
  return cmd;
}

Future<String?> _resolve(String? dir) async {
  if (dir == null) return null;
  return Directory(dir).resolveSymbolicLinks();
}

class _DartSdk {
  final SdkConfig _config;
  Map<String, String> get environment => _config.environment;

  _DartSdk._(this._config);

  static Future<_DartSdk> detect(
    SdkConfig config,
    Map<String, String> environment,
  ) async {
    final resolved = await config._resolveAndExtend(environment: environment);
    return _DartSdk._(resolved);
  }

  late final dartCmd = [_join(_config.rootPath, 'bin', 'dart')];

  late final dartAnalyzeCmd = [...dartCmd, 'analyze'];

  late final pubCmd = [...dartCmd, 'pub'];

  late final flutterRootEnvVar = environment['FLUTTER_ROOT'];
}

extension SandboxRunnerProviderExt on ToolEnvironment {
  SandboxRunner get sandboxRunner => _sandboxRunner;
  String? get dartSdkPath => _dartSdk._config.rootPath;

  @visibleForTesting
  Future<File> stripAndAugmentPubspecYaml(
    String packageDir, {
    bool stripAllDevDependencies = false,
  }) => _stripAndAugmentPubspecYaml(
    packageDir,
    stripAllDevDependencies: stripAllDevDependencies,
  );
}

/// Consumes the raw `stdout` of `dart analyze --format machine`, parsing each
/// completed line into a [CodeProblem] and keeping only the ones that are
/// analysis targets.
class _AnalyzerProblemSink implements Sink<List<int>> {
  final String _projectDir;

  final problems = <CodeProblem>[];

  /// The first [ToolException] thrown while parsing a line, if any. Once set,
  /// the remaining lines are ignored and the error is surfaced by the caller.
  ToolException? parseError;
  StackTrace? parseStackTrace;

  /// Bytes of the line currently being assembled (newlines are stripped).
  final _lineBytes = <int>[];

  _AnalyzerProblemSink({required String projectDir}) : _projectDir = projectDir;

  @override
  void add(List<int> chunk) {
    if (parseError != null) {
      return;
    }
    for (final byte in chunk) {
      if (byte == 0x0a /* \n */ || byte == 0x0d /* \r */ ) {
        _flushLine();
      } else {
        _lineBytes.add(byte);
      }
    }
  }

  @override
  void close() {
    // Handle a trailing line without a final newline.
    _flushLine();
  }

  void _flushLine() {
    if (_lineBytes.isEmpty) {
      return;
    }
    if (parseError != null) {
      return;
    }
    final line = utf8.decode(_lineBytes, allowMalformed: true);
    _lineBytes.clear();
    try {
      final problem = parseCodeProblem(line, projectDir: _projectDir);
      if (problem == null || !isAnalysisTarget(problem.file)) {
        return;
      }
      // We are using the original pubspec.yaml to keep the source spans
      // correct, but we want to ignore warnings about local dependencies in
      // `dev_dependencies`.
      if (problem.file == 'pubspec.yaml' &&
          problem.errorCode == 'PATH_DOES_NOT_EXIST') {
        return;
      }
      problems.add(problem);
    } on ToolException catch (e, st) {
      parseError = e;
      parseStackTrace = st;
    }
  }
}
