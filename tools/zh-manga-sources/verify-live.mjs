import { execFileSync } from 'node:child_process';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { verifyPlugin } from '../keiyoushi-converter/lib/verifier.mjs';
import { publish, verify } from './build.mjs';

export function recordResults(dir, rows, region) {
  const path = join(dir, 'index.v2.json');
  const index = JSON.parse(readFileSync(path));
  const comics = index.plugins.filter(p => p.mediaType === 'comic');
  const results = new Map(rows.map(row => [row.id, row]));
  if (!comics.length || results.size !== rows.length || comics.length !== rows.length ||
      comics.some(p => !results.has(p.id))) throw Error('Incomplete verification report');
  const at = new Date().toISOString();
  const lines = ['# 中文漫画源验收', '', at, '', '| ID | 通过阶段 | 失败步骤 | 错误 |', '| --- | --- | --- | --- |'];
  for (const entry of comics) {
    const { stage, failedAt, error } = results.get(entry.id);
    lines.push('| ' + [entry.id, stage, failedAt, error].join(' | ') + ' |');
    const file = join(dir, entry.scriptUrl);
    const code = readFileSync(file, 'utf8').replace(/\n;globalThis\.manifest\.verified = [^\n]+;\n$/, '');
    const value = stage ? JSON.stringify({ at, stage, region }) : 'undefined';
    const updated = code + '\n;globalThis.manifest.verified = ' + value + ';\n';
    const manifest = verifyPlugin(updated);
    if (!stage) delete entry.verified;
    Object.assign(entry, manifest);
    writeFileSync(file, updated);
  }
  index.repo.updatedAt = at;
  writeFileSync(path, JSON.stringify(index) + '\n');
  writeFileSync(join(dir, 'verification-report.md'), lines.join('\n') + '\n');
}

if (import.meta.main) {
  const { values } = parseArgs({ options: { out: { type: 'string' }, region: { type: 'string' } } });
  const out = resolve(values.out);
  verify(out);
  const stage = mkdtempSync(out + '.audit-');
  try {
    for (const file of ['index.v2.json', 'video-index.v2.json', 'manifest-summary.json', 'plugins']) {
      cpSync(join(out, file), join(stage, file), { recursive: true });
    }
    const windows = process.platform === 'win32';
    execFileSync(windows ? 'cmd.exe' : 'flutter',
      [...(windows ? ['/d', '/c', 'flutter.bat'] : []), 'test', '--no-pub', 'test/tools/live_zh_manga_audit_test.dart'], {
        cwd: join(import.meta.dirname, '../../client'), stdio: 'inherit',
        env: { ...process.env, CADENCE_LIVE_ZH_AUDIT: '1', CADENCE_ZH_BUNDLE: stage },
      });
    recordResults(stage, JSON.parse(readFileSync(join(stage, 'verification-report.json'))), values.region);
    verify(stage);
    publish(stage, out);
  } finally {
    rmSync(stage, { recursive: true, force: true });
  }
}
