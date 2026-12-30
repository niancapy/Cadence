import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('directory routes include Cadence architecture rules exactly once', () => {
  const output = execFileSync(process.execPath, [
    'scripts/rule-index.mjs', 'for', 'client/lib/core/plugin', 'server\\internal\\hub',
  ], { encoding: 'utf8' });
  const files = [...output.split('Topic rules:')[0].matchAll(/^- (\S+)/gm)].map(m => m[1]);
  assert.deepEqual(files.sort(), [
    'docs/architecture/invariants.md',
    'docs/architecture/subsystems/README.md',
    'docs/architecture/subsystems/comic-reader-sync.md',
    'docs/architecture/subsystems/extension-spec-v2.md',
    'docs/architecture/subsystems/plugin-sdk.md',
    'docs/architecture/subsystems/sync-server.md',
  ]);
  assert.match(output, /Topic rules:\s+- docs\/architecture\/oss-references\.md/);
});

test('filename globs work across directories and CRLF does not mask stale metadata', t => {
  const dir = mkdtempSync(join(tmpdir(), 'cadence-rules-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const run = (...args) => execFileSync(process.execPath,
    ['scripts/rule-index.mjs', '--rules-dir', dir, ...args], { encoding: 'utf8', stdio: 'pipe' });
  const rule = join(dir, 'rule.md');
  const index = join(dir, 'INDEX.json');
  writeFileSync(rule, '---\r\ntitle: Spec\r\npaths: ["*.test.*"]\r\n---\r\n');
  run('write');
  writeFileSync(index, readFileSync(index, 'utf8').replaceAll('\n', '\r\n'));
  run('check');
  assert.match(run('for', 'nested/file.test.js'), /rule\.md \(Spec\)/);
  assert.match(run('for', 'nested.test.js/file.js'), /No matching rules/);
  writeFileSync(rule, '---\ntitle: Spec\npaths:\n  - "*.spec.*"\n---\n');
  assert.throws(() => run('check'), /Index out of date/);
});
