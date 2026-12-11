// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Runs the codemirror-lang-dart test suite.
//
// Usage: node tool/run_tests.js

import { mkdirSync, readdirSync } from 'node:fs';
import { execFileSync, execSync } from 'node:child_process';
import { join } from 'node:path';

const opts = { stdio: 'inherit' };

// Ensure the test output directory exists.
mkdirSync('test/dist', { recursive: true });

// Compile the Dart test environment to JavaScript.
execSync(
  'dart compile js -Dnode=true -O2 test/dart_test_env.dart -o test/dist/dart_impl.cjs',
  opts,
);

// Run the Node.js test suite.
const testFiles = readdirSync('test')
  .filter(
    (file) =>
      file.startsWith('test-') &&
      file.endsWith('.ts') &&
      file !== 'test-helper.ts',
  )
  .sort()
  .map((file) => join('test', file));

if (testFiles.length === 0) {
  throw new Error('No test files found matching test/test-*.ts');
}

execFileSync(
  process.execPath,
  ['--import', 'tsx', '--test', ...testFiles],
  opts,
);
