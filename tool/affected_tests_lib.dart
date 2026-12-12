/// Pure logic for change-aware test selection (no I/O, so it is unit-testable).
///
/// Paths are repo-relative with forward slashes, e.g. `lib/domain/models.dart`.
library;

/// Sentinel returned when every test must run.
const String allTests = 'ALL';

/// Changes to these files can affect every test, so they select the full suite.
const Set<String> _globalFiles = {
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
};

const String _packagePrefix = 'package:vision_live/';

// Matches a whole `import`/`export`/`part` directive up to its `;`, so that
// conditional URIs (`if (...) 'x'`) are included. `part of ...` has no quoted
// URI directly after `part`, so it is skipped.
final RegExp _directive = RegExp(
  r'''^\s*(?:import|export|part)\s+['"][^;]*;''',
  multiLine: true,
);

// Every quoted URI inside a directive: the default one and each `if` target.
final RegExp _quoted = RegExp(r'''['"]([^'"]+)['"]''');

/// Resolves [uri] found in file [from] to a repo-relative path, or null if it
/// points outside this project (dart:, other packages, absolute URLs).
String? resolveUri(String from, String uri) {
  if (uri.startsWith(_packagePrefix)) {
    return 'lib/${uri.substring(_packagePrefix.length)}';
  }
  if (uri.contains(':')) return null; // dart:, package:other/, http:, ...
  // Resolve against the importing file's location; Uri also folds `../`.
  final resolved = Uri.parse('/$from').resolve(uri).path;
  return resolved.substring(1);
}

/// Maps each path in [sources] to the set of project paths it directly
/// depends on. Targets are kept even if absent from [sources] (e.g. a deleted
/// file) so that its importers are still flagged as affected.
Map<String, Set<String>> buildImportGraph(Map<String, String> sources) {
  return {
    for (final entry in sources.entries)
      entry.key: {
        for (final d in _directive.allMatches(entry.value))
          for (final u in _quoted.allMatches(d.group(0)!))
            ?resolveUri(entry.key, u.group(1)!),
      },
  };
}

/// Returns the sorted test files to run, or `['ALL']` when the whole suite
/// must run. [sources] maps every .dart path under lib/ and test/ to its
/// contents; [changed] is the list of changed paths (deleted ones included).
List<String> affectedTests(Map<String, String> sources, List<String> changed) {
  // Normalise Windows separators and a leading `./`.
  changed = [
    for (final c in changed)
      c.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\./'), ''),
  ];
  if (changed.any(_globalFiles.contains)) return [allTests];

  // Reverse graph: file -> files that import/export/part it.
  final dependents = <String, Set<String>>{};
  buildImportGraph(sources).forEach((file, deps) {
    for (final dep in deps) {
      dependents.putIfAbsent(dep, () => {}).add(file);
    }
  });

  // Walk dependents transitively; the visited set also makes cycles safe.
  final affected = <String>{};
  final pending = [...changed];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    if (!affected.add(path)) continue;
    pending.addAll(dependents[path] ?? const {});
  }

  // Deleted tests are not in [sources], so they are dropped here.
  return [
    for (final path in affected)
      if (path.startsWith('test/') &&
          path.endsWith('_test.dart') &&
          sources.containsKey(path))
        path,
  ]..sort();
}
