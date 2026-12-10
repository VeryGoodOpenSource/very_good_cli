import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

class TestMetadata {
  const new({
    this.arguments = const {},
    this.tagNames = const {},
    this.droppedAnnotations = const [],
  });

  final Map<String, String> arguments;

  final Set<String> tagNames;

  final List<String> droppedAnnotations;
}

const _resolvableNames = {
  'Duration',
  'Timeout',
  'Skip',
  'factor',
  'none',
  'zero',
};

const _groupParameters = {
  'TestOn': 'testOn',
  'Timeout': 'timeout',
  'Skip': 'skip',
  'Tags': 'tags',
  'OnPlatform': 'onPlatform',
  'Retry': 'retry',
};

TestMetadata parseTestMetadata(String content, {String? path}) {
  final unit = parseString(
    content: content,
    path: path,
    throwIfDiagnostics: false,
  ).unit;

  final directives = unit.directives;
  if (directives.isEmpty) return const TestMetadata();

  final prefixes = directives
      .whereType<ImportDirective>()
      .map((directive) => directive.prefix?.name)
      .nonNulls
      .toSet();

  var tagNames = const <String>{};
  final droppedAnnotations = <String>[];
  final sources = <String, String>{};

  for (final annotation in directives.first.metadata) {
    final (className, constructorName) = _resolveConstructor(
      annotation.name,
      annotation.constructorName,
      prefixes,
    );
    if (!_groupParameters.containsKey(className)) continue;

    final arguments = annotation.arguments;

    if (className == 'Tags') {
      final argument = arguments?.arguments.firstOrNull;
      if (argument is ListLiteral) {
        tagNames = argument.elements
            .whereType<StringLiteral>()
            .map((element) => element.stringValue)
            .nonNulls
            .toSet();
      }
    }

    if (!_isResolvable(arguments, constructorName)) {
      droppedAnnotations.add(annotation.toSource());
      continue;
    }

    final source = _argumentSource(className, constructorName, arguments);
    if (source != null) sources[className] = source;
  }

  return TestMetadata(
    arguments: {
      for (final MapEntry(key: annotation, value: parameter)
          in _groupParameters.entries)
        parameter: ?sources[annotation],
    },
    tagNames: tagNames,
    droppedAnnotations: droppedAnnotations,
  );
}

String? _argumentSource(
  String className,
  String? constructorName,
  ArgumentList? arguments,
) {
  final argument = arguments?.arguments.firstOrNull;
  return switch (className) {
    'Timeout' when arguments == null && constructorName == null => null,
    'Timeout' =>
      'Timeout${constructorName == null ? '' : '.$constructorName'}'
          '${arguments?.toSource() ?? ''}',
    'Skip' when arguments == null => null,
    'Skip' => argument?.toSource() ?? 'true',
    _ => argument?.toSource(),
  };
}

bool _isResolvable(ArgumentList? arguments, String? constructorName) {
  final referenced = _ReferencedNames();
  arguments?.accept(referenced);
  return [
    ?constructorName,
    ...referenced.names,
  ].every(_resolvableNames.contains);
}

class _ReferencedNames extends RecursiveAstVisitor<void> {
  final names = <String>[];

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);

  @override
  void visitNamedType(NamedType node) {
    names.add(node.name.lexeme);
    super.visitNamedType(node);
  }
}

(String, String?) _resolveConstructor(
  Identifier name,
  SimpleIdentifier? constructorName,
  Set<String> prefixes,
) {
  if (name is PrefixedIdentifier &&
      !prefixes.contains(name.prefix.name) &&
      constructorName == null) {
    return (name.prefix.name, name.identifier.name);
  }

  final className = name is PrefixedIdentifier
      ? name.identifier.name
      : name.name;
  return (className, constructorName?.name);
}
