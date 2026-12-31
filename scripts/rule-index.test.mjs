import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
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

test('subsystems and nested rules merge aliases and sort by UTF-8 path bytes', t => {
  const cwd = mkdtempSync(join(tmpdir(), 'cadence-index-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const rules = 'docs/rules/nested';
  const subsystems = 'docs/architecture/subsystems';
  for (const dir of [rules, subsystems]) mkdirSync(join(cwd, dir), { recursive: true });
  writeFileSync(join(cwd, rules, 'api.md'), '---\r\ntitle: API\r\napplies_to: ["api/**"]\r\n---\r\n');
  writeFileSync(join(cwd, subsystems, 'Core.md'),
    '---\r\npaths: ["core/**"]\r\napplies_to:\r\n  - core/**\r\n  - common/**\r\n---\r\n');
  writeFileSync(join(cwd, subsystems, 'api.md'), '---\napplies_to: ["api/**"]\n---\n');
  writeFileSync(join(cwd, subsystems, 'notes.md'), '# Notes');
  execFileSync(process.execPath, [resolve('scripts/rule-index.mjs'), 'write'], { cwd });
  assert.deepEqual(JSON.parse(readFileSync(join(cwd, 'docs/rules/INDEX.json'), 'utf8')), [
    { file: `${subsystems}/Core.md`, title: 'Core', paths: ['core/**', 'common/**'] },
    { file: `${subsystems}/api.md`, title: 'api', paths: ['api/**'] },
    { file: `${rules}/api.md`, title: 'API', paths: ['api/**'] },
  ]);
});

test('for --diff separates local changes from base...HEAD and excludes deletions', t => {
  const cwd = mkdtempSync(join(tmpdir(), 'cadence-diff-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  const diff = (...refs) => execFileSync(process.execPath,
    [resolve('scripts/rule-index.mjs'), 'for', '--diff', ...refs], { cwd, encoding: 'utf8' });
  git('init', '-q');
  git('config', 'core.autocrlf', 'false');
  mkdirSync(join(cwd, 'docs/rules'), { recursive: true });
  for (const name of ['staged', 'local', '新 文件', 'removed', 'deleted', 'committed', 'ignored']) {
    writeFileSync(join(cwd, 'docs/rules', name + '.md'), `---\ntitle: ${name}\npaths: ["${name}"]\n---\n`);
  }
  writeFileSync(join(cwd, '.gitignore'), 'ignored\n');
  for (const name of ['local', 'removed', 'deleted']) writeFileSync(join(cwd, name), 'old');
  const commit = () => git('-c', 'user.name=Test', '-c', 'user.email=test@example.org',
    'commit', '--no-gpg-sign', '-qm', 'fixture');
  git('add', '.');
  commit();
  const base = git('rev-parse', 'HEAD');
  assert.equal(diff(), '');
  git('rm', 'deleted');
  writeFileSync(join(cwd, 'committed'), 'new');
  git('add', 'committed');
  commit();
  for (const name of ['local', 'staged', '新 文件', 'ignored']) writeFileSync(join(cwd, name), 'new');
  git('add', 'staged');
  writeFileSync(join(cwd, 'removed'), 'staged before deletion');
  git('add', 'removed');
  rmSync(join(cwd, 'removed'));
  assert.equal(diff(), '- docs/rules/local.md (local)\n- docs/rules/staged.md (staged)\n- docs/rules/新 文件.md (新 文件)\n');
  assert.equal(diff(base), '- docs/rules/committed.md (committed)\n');
  assert.equal(diff('HEAD'), '');
});
