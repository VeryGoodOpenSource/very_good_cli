import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:mason/mason.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as path;

const _spdxLicenseListUrl =
    'https://github.com/spdx/license-list-data/archive/refs/heads/master.zip';

const _spdxTargetPath = 'license-list-data-main/json/details';

class GenerateSpdxLicenseException implements Exception {
  const new(String message) : message = '[spdx_license] $message';

  final String message;
}

Future<void> run(HookContext context) => preGen(context);

@visibleForTesting
Future<void> preGen(
  HookContext context, {
  @visibleForTesting http.Client? client,
  @visibleForTesting ZipDecoder? zipDecoder,
}) async {
  try {
    final licensesVar = context.vars['licenses'];
    final shouldFetchLicenses =
        (licensesVar == null || (licensesVar is List && licensesVar.isEmpty)) &&
        licensesVar is! List<String>;

    final licenses = shouldFetchLicenses
        ? await _downloadLicenses(
            logger: context.logger,
            client: client,
            zipDecoder: zipDecoder,
          )
        : licensesVar as List;

    final newLicensesVar = <Map<String, dynamic>>[
      for (final license in licenses)
        {
          'license': license,
          'identifier': license.toString().toDartIdentifier(),
        },
    ];

    context.vars = {'licenses': newLicensesVar, 'total': newLicensesVar.length};
  } on GenerateSpdxLicenseException catch (e) {
    context.logger.err(e.message);
  } on Exception catch (e) {
    context.logger.err(
      '''[spdx_license] An unknown error occurred, received error: $e''',
    );
  }
}

Future<List<String>> _downloadLicenses({
  required Logger logger,
  @visibleForTesting http.Client? client,
  @visibleForTesting ZipDecoder? zipDecoder,
}) async {
  final progress = logger.progress(
    'Starting to download the SPDX license list, this might take some time',
  );

  final httpClient = client ?? http.Client();
  final response = await httpClient.get(Uri.parse(_spdxLicenseListUrl));

  if (response.statusCode != 200) {
    progress.cancel();
    throw GenerateSpdxLicenseException(
      '''Failed to download the SPDX license list, received response with status code: ${response.statusCode}''',
    );
  }

  late final Archive archive;
  try {
    final decoder = zipDecoder ?? ZipDecoder();
    archive = decoder.decodeBytes(response.bodyBytes);
  } catch (e) {
    progress.cancel();
    throw GenerateSpdxLicenseException(
      'Failed to decode the SPDX license list, received error: $e',
    );
  }

  final licenses = <String>{};
  for (final file in archive.files) {
    final filename = file.name;
    if (!filename.startsWith(_spdxTargetPath)) continue;

    final license = path.basename(path.withoutExtension(filename));
    licenses.add(license);
  }

  progress.complete('Found ${licenses.length} SPDX licenses');
  return licenses.toList()..sort();
}

extension on String {
  String toDartIdentifier() {
    return '\$$this'
        .replaceAll('-', '_')
        .replaceAll('.', '_')
        .replaceAll(' ', '')
        .replaceAll('+', 'plus')
        .trim();
  }
}
