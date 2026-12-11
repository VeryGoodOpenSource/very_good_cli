import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/command_runner.dart';

Future<void> main(List<String> args) async {
  await _flushThenExit(await VeryGoodCommandRunner().run(args));
}

Future<void> _flushThenExit(int status) {
  return Future.wait<void>([stdout.close(), stderr.close()])
      .then<void>((_) => exit(status));
}
