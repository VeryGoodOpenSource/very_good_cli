import 'dart:io' show StdinException;

import 'package:very_good_cli/src/commands/create/commands/create_subcommand.dart';
import 'package:very_good_cli/src/commands/create/templates/templates.dart';
import 'package:very_good_cli/src/very_good_config/very_good_config.dart';

const _stateManagementOptions = ['bloc', 'riverpod'];

/// {@template very_good_create_flutter_app_command}
/// A [CreateSubCommand] for creating Flutter apps.
/// {@endtemplate}
class CreateFlutterApp({
  required super.logger,
  required super.generatorFromBundle,
}) extends CreateSubCommand
    with OrgName, MultiTemplates, Publishable, Workspace {
  /// {@macro very_good_create_flutter_app_command}
  this {
    argParser
      ..addOption(
        'application-id',
        help:
            'The bundle identifier on iOS or application id on Android. '
            '(defaults to <org-name>.<project-name>)',
      )
      ..addOption(
        'state-management',
        help: 'The state management approach used by the generated app.',
        allowed: _stateManagementOptions,
        allowedHelp: {
          'bloc': 'Use Bloc and Cubit.',
          'riverpod': 'Use Riverpod.',
        },
      )
      ..addMultiOption(
        'platforms',
        help:
            'The platforms supported by the app. By default, all platforms '
            'are enabled. Example: --platforms=android,ios',
        defaultsTo: ['android', 'ios', 'macos', 'web', 'windows'],
        allowed: ['android', 'ios', 'macos', 'web', 'windows'],
        allowedHelp: {
          'android': 'The app supports the Android platform.',
          'ios': 'The app supports the iOS platform.',
          'macos': 'The app supports the macOS platform.',
          'web': 'The app supports the Web platform.',
          'windows': 'The app supports the Windows platform.',
        },
      );
  }

  @override
  String get name => 'flutter_app';

  @override
  String get description => 'Generate a Very Good Flutter application.';

  @override
  Map<String, dynamic> getTemplateVars() {
    final vars = super.getTemplateVars();

    final applicationId = argResults['application-id'] as String?;
    if (applicationId != null) {
      vars['application_id'] = applicationId;
    }

    vars['state_management'] = _stateManagement;

    final platforms = argResults['platforms'] as List<String>;
    vars['platforms'] = platforms;

    return vars;
  }

  String get _stateManagement {
    final stateManagement =
        argResults['state-management'] as String? ??
        createConfig.stateManagement;
    if (stateManagement != null) {
      if (!_stateManagementOptions.contains(stateManagement)) {
        final source = argResults.wasParsed('state-management')
            ? 'option "--state-management"'
            : 'the `create.state_management` key in `$veryGoodConfigFileName`';
        usageException(
          '"$stateManagement" is not an allowed value for $source.',
        );
      }
      return stateManagement;
    }

    try {
      return logger.chooseOne<String>(
        'Which state management approach would you like to use?',
        choices: _stateManagementOptions,
        defaultValue: 'bloc',
      );
    } on StdinException {
      logger.warn(
        'No terminal available to choose state management; defaulting to Bloc.',
      );
      return 'bloc';
    }
  }

  @override
  final List<Template> templates = [VeryGoodCoreTemplate()];
}
