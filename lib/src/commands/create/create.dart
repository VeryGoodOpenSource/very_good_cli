import 'package:args/command_runner.dart';
import 'package:mason/mason.dart';
import 'package:meta/meta.dart';
import 'package:very_good_cli/src/commands/create/commands/commands.dart';

/// {@template create_command}
/// `very_good create` command creates code from various built-in templates.
/// {@endtemplate}
///
/// See also:
/// - [CreateSubCommand] for the base class for all create subcommands.
class CreateCommand({
  required Logger logger,
  @visibleForTesting MasonGeneratorFromBundle? generatorFromBundle,
}) extends Command<int> {
  /// {@macro create_command}
  this {
    addSubcommand(
      CreateAppUiPackage(
        logger: logger,
        generatorFromBundle: generatorFromBundle,
      ),
    );

    addSubcommand(
      CreateFlutterApp(
        logger: logger,
        generatorFromBundle: generatorFromBundle,
      ),
    );

    addSubcommand(
      CreateDartPackage(
        logger: logger,
        generatorFromBundle: generatorFromBundle,
      ),
    );

    addSubcommand(
      CreateDartCLI(logger: logger, generatorFromBundle: generatorFromBundle),
    );

    addSubcommand(
      CreateDocsSite(logger: logger, generatorFromBundle: generatorFromBundle),
    );

    addSubcommand(
      CreateFlutterPackage(
        logger: logger,
        generatorFromBundle: generatorFromBundle,
      ),
    );

    addSubcommand(
      CreateFlutterPlugin(
        logger: logger,
        generatorFromBundle: generatorFromBundle,
      ),
    );

    addSubcommand(
      CreateFlameGame(logger: logger, generatorFromBundle: generatorFromBundle),
    );
  }

  @override
  String get summary => '$invocation\n$description';

  @override
  String get description =>
      'Creates a new very good project in the specified directory.';

  @override
  String get name => 'create';

  @override
  String get invocation =>
      'very_good create <subcommand> <project-name> [arguments]';
}
