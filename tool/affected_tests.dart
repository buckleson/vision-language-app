// Prints the test files affected by a change, one per line, or the single
// token `ALL` when the full suite must run. Prints nothing if no test is
// affected.
//
// Usage:
//   dart run tool/affected_tests.dart --base <git-ref>
//   dart run tool/affected_tests.dart --files a.dart,b.dart
//
// Run from the repository root.
import 'dart:io';

import 'affected_tests_lib.dart';

Future<void> main(List<String> args) async {
  final changed = await _changedFiles(args);

  final sources = <String, String>{};
  for (final root in ['lib', 'test']) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        sources[entity.path.replaceAll(r'\', '/')] = entity.readAsStringSync();
      }
    }
  }

  affectedTests(sources, changed).forEach(stdout.writeln);
}

Future<List<String>> _changedFiles(List<String> args) async {
  final i = args.indexWhere((a) => a == '--base' || a == '--files');
  if (i < 0 || i + 1 >= args.length) {
    stderr.writeln('usage: affected_tests.dart --base <ref> | --files a,b,c');
    exit(64);
  }
  final value = args[i + 1];
  if (args[i] == '--files') {
    return value.split(',').where((f) => f.isNotEmpty).toList();
  }
  // Three-dot diff: changes on HEAD since it forked from the base.
  final result = await Process.run('git', [
    'diff',
    '--name-only',
    '$value...HEAD',
  ]);
  if (result.exitCode != 0) {
    stderr.write(result.stderr);
    exit(result.exitCode);
  }
  return (result.stdout as String)
      .split('\n')
      .where((f) => f.isNotEmpty)
      .toList();
}
