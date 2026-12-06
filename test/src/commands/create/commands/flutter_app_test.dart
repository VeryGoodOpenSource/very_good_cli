import 'dart:io';

import 'package:args/command_runner.dart' show CommandRunner, UsageException;
import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';
import 'package:very_good_cli/src/commands/commands.dart';
import 'package:very_good_cli/src/commands/create/commands/flutter_app.dart';
import 'package:very_good_cli/src/very_good_config/very_good_config.dart';

import '../../../../helpers/helpers.dart';

class _MockLogger extends Mock implements Logger;

class _MockProgress extends Mock implements Progress;

class _MockMasonGenerator extends Mock implements MasonGenerator;

class _MockGeneratorHooks extends Mock implements GeneratorHooks;

class _FakeLogger extends Fake implements Logger;

class _FakeDirectoryGeneratorTarget extends Fake
    implements DirectoryGeneratorTarget;

final expectedUsage = [
  '''
Generate a Very Good Flutter application.

Usage: very_good create flutter_app <project-name> [arguments]
-h, --help                       Print this usage information.
-o, --output-directory           The desired output directory when creating a new project.
    --description                The description for this new project.
                                 (defaults to "A Very Good Project created by Very Good CLI.")
-t, --template                   The template used to generate this new project.

          [core] (default)       Generate a Very Good Flutter application.

    --org-name                   The organization for this new project.
                                 (defaults to "com.example.verygoodcore")
    --publishable                Whether the generated project is intended to be published.
    --[no-]workspace             Whether the generated project should be added to the closest parent Pub workspace and resolve its dependencies from it.
    --application-id             The bundle identifier on iOS or application id on Android. (defaults to <org-name>.<project-name>)
    --state-management           The state management approach used by the generated app.

          [bloc]                 Use Bloc and Cubit.
          [riverpod]             Use Riverpod.

    --platforms                  The platforms supported by the app. By default, all platforms are enabled. Example: --platforms=android,ios

          [android] (default)    The app supports the Android platform.
          [ios] (default)        The app supports the iOS platform.
          [macos] (default)      The app supports the macOS platform.
          [web] (default)        The app supports the Web platform.
          [windows] (default)    The app supports the Windows platform.

Run "very_good help" to see global options.''',
];

const pubspec = '''
name: example
environment:
  sdk: ^3.14.0
''';

void main() {
  late List<String> progressLogs;
  late Logger logger;

  final generatedFiles = List.filled(10, const GeneratedFile.created(path: ''));

  setUpAll(() {
    registerFallbackValue(_FakeDirectoryGeneratorTarget());
    registerFallbackValue(_FakeLogger());
  });

  setUp(() {
    progressLogs = <String>[];

    logger = _MockLogger();

    final progress = _MockProgress();
    when(() => progress.complete(any())).thenAnswer((invocation) {
      final message = invocation.positionalArguments.first as String?;
      if (message != null) progressLogs.add(message);
    });
    when(() => logger.progress(any())).thenReturn(progress);
  });

  group('can be instantiated', () {
    test('with default options', () {
      final logger = Logger();
      final command = CreateFlutterApp(
        logger: logger,
        generatorFromBundle: null,
      );
      expect(command.name, equals('flutter_app'));
      expect(
        command.description,
        equals('Generate a Very Good Flutter application.'),
      );
      expect(command.logger, equals(logger));
      expect(command.argParser.options, contains('application-id'));
      expect(command.argParser.options, contains('state-management'));
    });
  });

  group('create flutter_app', () {
    test(
      'help',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final result = await commandRunner.run([
          'create',
          'flutter_app',
          '--help',
        ]);
        expect(printLogs, equals(expectedUsage));
        expect(result, equals(ExitCode.success.code));

        printLogs.clear();

        final resultAbbr = await commandRunner.run([
          'create',
          'flutter_app',
          '-h',
        ]);
        expect(printLogs, equals(expectedUsage));
        expect(resultAbbr, equals(ExitCode.success.code));
      }),
    );

    group('running the command', () {
      late GeneratorHooks hooks;
      late MasonGenerator generator;

      setUp(() {
        hooks = _MockGeneratorHooks();
        generator = _MockMasonGenerator();

        when(() => generator.hooks).thenReturn(hooks);
        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
          ),
        ).thenAnswer((_) async {});

        when(() => generator.id).thenReturn('generator_id');
        when(() => generator.description).thenReturn('generator description');
        when(() => generator.hooks).thenReturn(hooks);

        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => generator.generate(
            any(),
            vars: any(named: 'vars'),
            logger: any(named: 'logger'),
          ),
        ).thenAnswer((invocation) async {
          final target =
              invocation.positionalArguments.first as DirectoryGeneratorTarget;
          File(path.join(target.dir.path, 'pubspec.yaml'))
            ..createSync(recursive: true)
            ..writeAsStringSync(pubspec);
          return generatedFiles;
        });
      });

      group('templates', () {
        group('core', () {
          test('generates successfully', () async {
            await testMultiTemplateCommand(
              multiTemplatesCommand: CreateFlutterApp(
                logger: logger,
                generatorFromBundle: (_) async => generator,
              ),
              logger: logger,
              hooks: hooks,
              generator: generator,
              templateName: 'core',
              mockArgs: {
                'application-id': 'xyz.app.my_app',
                'state-management': 'bloc',
                'platforms': const [
                  'android',
                  'ios',
                  'macos',
                  'web',
                  'windows',
                ],
              },
              expectedVars: {
                'project_name': 'my_app',
                'description': '',
                'org_name': 'com.example.verygoodcore',
                'publishable': false,
                'workspace': false,
                'application_id': 'xyz.app.my_app',
                'state_management': 'bloc',
                'platforms': const [
                  'android',
                  'ios',
                  'macos',
                  'web',
                  'windows',
                ],
              },
              expectedLogSummary: 'Created a Very Good App! 🦄',
            );
          });

          test('generates successfully with custom platforms', () async {
            await testMultiTemplateCommand(
              multiTemplatesCommand: CreateFlutterApp(
                logger: logger,
                generatorFromBundle: (_) async => generator,
              ),
              logger: logger,
              hooks: hooks,
              generator: generator,
              templateName: 'core',
              mockArgs: {
                'application-id': 'xyz.app.my_app',
                'state-management': 'bloc',
                'platforms': const ['android', 'ios'],
              },
              expectedVars: {
                'project_name': 'my_app',
                'description': '',
                'org_name': 'com.example.verygoodcore',
                'publishable': false,
                'workspace': false,
                'application_id': 'xyz.app.my_app',
                'state_management': 'bloc',
                'platforms': const ['android', 'ios'],
              },
              expectedLogSummary: 'Created a Very Good App! 🦄',
            );
          });

          test('prompts for state management when not specified', () async {
            when(
              () => logger.chooseOne<String>(
                any(),
                choices: any(named: 'choices'),
                defaultValue: any(named: 'defaultValue'),
              ),
            ).thenReturn('riverpod');

            await testMultiTemplateCommand(
              multiTemplatesCommand: CreateFlutterApp(
                logger: logger,
                generatorFromBundle: (_) async => generator,
              ),
              logger: logger,
              hooks: hooks,
              generator: generator,
              templateName: 'core',
              mockArgs: {
                'application-id': 'xyz.app.my_app',
                'platforms': const ['android', 'ios'],
              },
              expectedVars: {
                'project_name': 'my_app',
                'description': '',
                'org_name': 'com.example.verygoodcore',
                'publishable': false,
                'workspace': false,
                'application_id': 'xyz.app.my_app',
                'state_management': 'riverpod',
                'platforms': const ['android', 'ios'],
              },
              expectedLogSummary: 'Created a Very Good App! 🦄',
            );

            verify(
              () => logger.chooseOne<String>(
                'Which state management approach would you like to use?',
                choices: ['bloc', 'riverpod'],
                defaultValue: 'bloc',
              ),
            ).called(1);
          });

          test('logs getting started information', () async {
            final tempDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => tempDirectory.deleteSync(recursive: true));

            await testMultiTemplateCommand(
              outputDirectoryOverride: tempDirectory,
              multiTemplatesCommand: CreateFlutterApp(
                logger: logger,
                generatorFromBundle: (_) async => generator,
              ),
              logger: logger,
              hooks: hooks,
              generator: generator,
              templateName: 'core',
              mockArgs: {
                'application-id': 'xyz.app.my_app',
                'state-management': 'bloc',
                'platforms': const [
                  'android',
                  'ios',
                  'macos',
                  'web',
                  'windows',
                ],
              },
              expectedVars: {
                'project_name': 'my_app',
                'description': '',
                'org_name': 'com.example.verygoodcore',
                'publishable': false,
                'workspace': false,
                'application_id': 'xyz.app.my_app',
                'state_management': 'bloc',
                'platforms': const [
                  'android',
                  'ios',
                  'macos',
                  'web',
                  'windows',
                ],
              },
              expectedLogSummary: 'Created a Very Good App! 🦄',
            );

            final outputPath = path.join(tempDirectory.path, 'my_app');
            final relativePath = path.relative(
              outputPath,
              from: Directory.current.path,
            );

            final projectPath = relativePath;
            final projectPathLink = link(
              uri: Uri.parse(projectPath),
              message: projectPath,
            );

            final readmePath = path.join(relativePath, 'README.md');
            final readmePathLink = link(
              uri: Uri.parse(readmePath),
              message: readmePath,
            );

            final details =
                '''
  • To get started refer to $readmePathLink
  • Your project code is in $projectPathLink
''';
            verify(() => logger.info(details)).called(1);
          });
        });
      });
    });
  });

  group('state management', () {
    test('uses the Riverpod command-line option', () {
      final command = CreateFlutterApp(
        logger: Logger(),
        generatorFromBundle: null,
      );
      command.argResultOverrides = command.argParser.parse([
        'my_app',
        '--state-management',
        'riverpod',
      ]);

      expect(command.getTemplateVars()['state_management'], equals('riverpod'));
    });

    test('uses the configured value when the option is omitted', () {
      final command = CreateFlutterApp(
        logger: Logger(),
        generatorFromBundle: null,
      )..createConfig = const VeryGoodCreateConfig(stateManagement: 'riverpod');
      command.argResultOverrides = command.argParser.parse(['my_app']);

      expect(command.getTemplateVars()['state_management'], equals('riverpod'));
    });

    test('gives the command-line option precedence over configuration', () {
      final command = CreateFlutterApp(
        logger: Logger(),
        generatorFromBundle: null,
      )..createConfig = const VeryGoodCreateConfig(stateManagement: 'riverpod');
      command.argResultOverrides = command.argParser.parse([
        'my_app',
        '--state-management',
        'bloc',
      ]);

      expect(command.getTemplateVars()['state_management'], equals('bloc'));
    });

    test('rejects an invalid configured value', () {
      final command = CreateFlutterApp(
        logger: Logger(),
        generatorFromBundle: null,
      )..createConfig = const VeryGoodCreateConfig(stateManagement: 'provider');
      command.argResultOverrides = command.argParser.parse(['my_app']);
      CommandRunner<int>('very_good', 'Test runner').addCommand(command);

      expect(
        command.getTemplateVars,
        throwsA(
          isA<UsageException>().having(
            (exception) => exception.message,
            'message',
            contains('"provider" is not an allowed value'),
          ),
        ),
      );
    });

    test('defaults to Bloc when no terminal is available', () {
      when(
        () => logger.chooseOne<String>(
          any(),
          choices: any(named: 'choices'),
          defaultValue: any(named: 'defaultValue'),
        ),
      ).thenThrow(const StdinException('No terminal'));

      final command = CreateFlutterApp(
        logger: logger,
        generatorFromBundle: null,
      );
      command.argResultOverrides = command.argParser.parse(['my_app']);

      expect(command.getTemplateVars()['state_management'], equals('bloc'));
      verify(
        () => logger.warn(
          'No terminal available to choose state management; '
          'defaulting to Bloc.',
        ),
      ).called(1);
    });
  });
}
