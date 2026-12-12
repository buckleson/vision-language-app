// Self-check for tool/affected_tests_lib.dart. package:test is not available
// (only test_api, transitively), so this uses plain checks and exits nonzero
// on failure. Run: dart run tool/test/affected_tests_lib_check.dart
import 'dart:io';

import '../affected_tests_lib.dart';

int _failures = 0;

void _expect(String name, List<String> actual, List<String> expected) {
  if (actual.join('|') == expected.join('|')) {
    stdout.writeln('ok   $name');
  } else {
    _failures++;
    stdout.writeln('FAIL $name: expected $expected, got $actual');
  }
}

void main() {
  final sources = <String, String>{
    'lib/a.dart': '',
    'lib/b.dart': "import 'package:vision_live/a.dart';",
    'lib/sub/c.dart':
        "import '../b.dart';\nimport 'dart:io';\n"
        "import 'package:flutter/material.dart';",
    'lib/unrelated.dart': '',
    'lib/cycle1.dart': "import 'cycle2.dart';",
    'lib/cycle2.dart': "export 'cycle1.dart';",
    'test/helpers.dart': "import 'package:vision_live/a.dart';",
    'test/a_test.dart': "import 'package:vision_live/a.dart';",
    'test/c_test.dart': 'import "package:vision_live/sub/c.dart";',
    'test/h_test.dart': "import 'helpers.dart';",
    'test/cyc_test.dart': "import 'package:vision_live/cycle1.dart';",
    'test/unrelated_test.dart': "import 'package:vision_live/unrelated.dart';",
    'test/part_test.dart': "part 'part_body.dart';",
    'test/part_body.dart': 'part of "part_test.dart";',
  };

  _expect('direct change', affectedTests(sources, ['lib/a.dart']), [
    'test/a_test.dart',
    'test/c_test.dart',
    'test/h_test.dart',
  ]);
  _expect('transitive change', affectedTests(sources, ['lib/b.dart']), [
    'test/c_test.dart',
  ]);
  _expect('relative import', affectedTests(sources, ['lib/sub/c.dart']), [
    'test/c_test.dart',
  ]);
  _expect('test file changed', affectedTests(sources, ['test/a_test.dart']), [
    'test/a_test.dart',
  ]);
  _expect('helper change', affectedTests(sources, ['test/helpers.dart']), [
    'test/h_test.dart',
  ]);
  _expect('pubspec.yaml', affectedTests(sources, ['pubspec.yaml']), ['ALL']);
  _expect('pubspec.lock', affectedTests(sources, ['pubspec.lock']), ['ALL']);
  _expect(
    'analysis_options',
    affectedTests(sources, ['lib/a.dart', 'analysis_options.yaml']),
    ['ALL'],
  );
  _expect('unrelated lib file', affectedTests(sources, ['lib/sub/x.dart']), []);
  _expect('cycle terminates', affectedTests(sources, ['lib/cycle2.dart']), [
    'test/cyc_test.dart',
  ]);
  _expect(
    'deleted lib file flags importers',
    affectedTests(sources, ['lib/gone.dart']),
    [],
  );
  _expect(
    'deleted test ignored',
    affectedTests(sources, ['test/removed_test.dart']),
    [],
  );
  _expect('part file', affectedTests(sources, ['test/part_body.dart']), [
    'test/part_test.dart',
  ]);
  _expect('no changes', affectedTests(sources, []), []);

  // ---- Extra edge cases -------------------------------------------------
  final more = <String, String>{
    // Diamond: top -> left, right -> base.
    'lib/base.dart': '',
    'lib/left.dart': "import 'base.dart';",
    'lib/right.dart': "import 'package:vision_live/base.dart';",
    'lib/top.dart': "import 'left.dart';\nimport 'right.dart';",
    'test/top_test.dart': "import 'package:vision_live/top.dart';",
    'test/left_test.dart': "import 'package:vision_live/left.dart';",
    'test/right_test.dart': "import 'package:vision_live/right.dart';",
    // Export chain: barrel -> mid -> leaf.
    'lib/leaf.dart': '',
    'lib/mid.dart': "export 'leaf.dart';",
    'lib/barrel.dart': 'export "package:vision_live/mid.dart" show Leaf;',
    'test/barrel_test.dart': "import 'package:vision_live/barrel.dart';",
    // part / part of in lib, part of written with a library name.
    'lib/lib_with_part.dart': "library lwp;\npart 'src/the_part.dart';",
    'lib/src/the_part.dart': 'part of lwp;',
    'lib/named_part.dart': "part 'named_part_body.dart';",
    'lib/named_part_body.dart': "part of 'named_part.dart';",
    'test/lwp_test.dart': "import 'package:vision_live/lib_with_part.dart';",
    'test/np_test.dart': 'import "package:vision_live/named_part.dart";',
    // Quote styles.
    'lib/dq.dart': '',
    'lib/sq.dart': '',
    'test/dq_test.dart': 'import "package:vision_live/dq.dart";',
    'test/sq_test.dart': "import 'package:vision_live/sq.dart';",
    // Multiline import with show/as, and indentation.
    'lib/multi.dart': '',
    'test/multi_test.dart':
        "import 'package:flutter_test/flutter_test.dart';\n"
        'import\n'
        "    'package:vision_live/multi.dart'\n"
        '    as m\n'
        '    show A, B;\n',
    'lib/indented.dart': '',
    'test/indented_test.dart':
        "void main() {}\n   import 'package:vision_live/indented.dart';",
    // Conditional import: both the default and the conditional URI count.
    'lib/stub.dart': '',
    'lib/io_impl.dart': '',
    'lib/platform.dart':
        "import 'stub.dart'\n"
        "    if (dart.library.io) 'io_impl.dart';",
    'test/platform_test.dart': "import 'package:vision_live/platform.dart';",
    // Test helper outside *_test.dart, used from a nested test directory.
    'test/support/fakes.dart': "import 'package:vision_live/base.dart';",
    'test/feature/deep/fake_user_test.dart':
        "import '../../support/fakes.dart';",
    // Deep relative import from test/ into lib/.
    'test/a/b/rel_test.dart': "import '../../../lib/leaf.dart';",
    // Other packages that share a file name must be ignored.
    'lib/http.dart': '',
    'test/other_pkg_test.dart':
        "import 'package:http/http.dart';\n"
        "import 'package:vision_live_extra/http.dart';\n"
        "import 'dart:io';",
    // Commented-out import: a `//` line does not start with `import`.
    'lib/commented.dart': '',
    'test/commented_test.dart':
        "// import 'package:vision_live/commented.dart';\nvoid main() {}",
  };

  _expect(
    'diamond: base reaches every test once',
    affectedTests(more, ['lib/base.dart']),
    [
      'test/feature/deep/fake_user_test.dart',
      'test/left_test.dart',
      'test/right_test.dart',
      'test/top_test.dart',
    ],
  );
  _expect('diamond: one side only', affectedTests(more, ['lib/left.dart']), [
    'test/left_test.dart',
    'test/top_test.dart',
  ]);
  _expect('diamond: top only', affectedTests(more, ['lib/top.dart']), [
    'test/top_test.dart',
  ]);
  _expect(
    'diamond: duplicate changed entries',
    affectedTests(more, ['lib/left.dart', 'lib/right.dart', 'lib/left.dart']),
    ['test/left_test.dart', 'test/right_test.dart', 'test/top_test.dart'],
  );
  _expect('export chain from leaf', affectedTests(more, ['lib/leaf.dart']), [
    'test/a/b/rel_test.dart',
    'test/barrel_test.dart',
  ]);
  _expect('export chain from mid', affectedTests(more, ['lib/mid.dart']), [
    'test/barrel_test.dart',
  ]);
  _expect('part in lib', affectedTests(more, ['lib/src/the_part.dart']), [
    'test/lwp_test.dart',
  ]);
  _expect(
    'part of with quoted uri is not an edge back',
    affectedTests(more, ['lib/named_part.dart']),
    ['test/np_test.dart'],
  );
  _expect(
    'part body via part',
    affectedTests(more, ['lib/named_part_body.dart']),
    ['test/np_test.dart'],
  );
  _expect('double quoted import', affectedTests(more, ['lib/dq.dart']), [
    'test/dq_test.dart',
  ]);
  _expect('single quoted import', affectedTests(more, ['lib/sq.dart']), [
    'test/sq_test.dart',
  ]);
  _expect(
    'multiline import with as/show',
    affectedTests(more, ['lib/multi.dart']),
    ['test/multi_test.dart'],
  );
  _expect('indented import', affectedTests(more, ['lib/indented.dart']), [
    'test/indented_test.dart',
  ]);
  _expect(
    'conditional import: default uri',
    affectedTests(more, ['lib/stub.dart']),
    ['test/platform_test.dart'],
  );
  _expect(
    'conditional import: conditional uri',
    affectedTests(more, ['lib/io_impl.dart']),
    ['test/platform_test.dart'],
  );
  _expect('README.md gives nothing', affectedTests(more, ['README.md']), []);
  _expect(
    'android and docs files give nothing',
    affectedTests(more, [
      'android/app/build.gradle.kts',
      'android/app/src/main/AndroidManifest.xml',
      'docs/ARCHITECTURE.md',
      '.github/workflows/ci.yml',
    ]),
    [],
  );
  _expect(
    'nested pubspec.yaml is not global',
    affectedTests(more, ['example/pubspec.yaml']),
    [],
  );
  _expect(
    'helper outside _test.dart: helper itself is not selected',
    affectedTests(more, ['test/support/fakes.dart']),
    ['test/feature/deep/fake_user_test.dart'],
  );
  _expect(
    'deep ../../../ import from test',
    affectedTests(more, [
      'lib/leaf.dart',
    ]).where((t) => t.startsWith('test/a/')).toList(),
    ['test/a/b/rel_test.dart'],
  );
  _expect(
    'other packages are ignored',
    affectedTests(more, ['lib/http.dart']),
    [],
  );
  _expect(
    'commented-out import is ignored',
    affectedTests(more, ['lib/commented.dart']),
    [],
  );
  _expect(
    'changed test helper that is not a test',
    affectedTests(more, ['test/support/fakes.dart', 'README.md']),
    ['test/feature/deep/fake_user_test.dart'],
  );

  // Changed paths are normalised: backslashes and a leading `./`.
  _expect(
    'windows-style changed path is normalised',
    affectedTests(more, [r'lib\base.dart']),
    affectedTests(more, ['lib/base.dart']),
  );
  _expect(
    './-prefixed changed path is normalised',
    affectedTests(more, ['./lib/base.dart']),
    affectedTests(more, ['lib/base.dart']),
  );

  // resolveUri directly.
  _expect(
    'resolveUri',
    [
      resolveUri('test/a/b/x_test.dart', '../../../lib/y.dart') ?? 'null',
      resolveUri('lib/a/b.dart', './c.dart') ?? 'null',
      resolveUri('lib/a/b.dart', 'package:vision_live/z.dart') ?? 'null',
      resolveUri('lib/a/b.dart', 'package:vision_live_extra/z.dart') ?? 'null',
      resolveUri('lib/a/b.dart', 'dart:async') ?? 'null',
    ],
    ['lib/y.dart', 'lib/a/c.dart', 'lib/z.dart', 'null', 'null'],
  );

  // Empty sources map.
  _expect('empty sources, lib change', affectedTests({}, ['lib/a.dart']), []);
  _expect(
    'empty sources, test change',
    affectedTests({}, ['test/a_test.dart']),
    [],
  );
  _expect('empty sources, pubspec', affectedTests({}, ['pubspec.yaml']), [
    'ALL',
  ]);
  _expect('empty sources, nothing changed', affectedTests({}, []), []);

  if (_failures > 0) {
    stderr.writeln('$_failures check(s) failed');
    exit(1);
  }
}
