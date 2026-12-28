import { execFileSync } from 'node:child_process';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { verifyPlugin } from '../keiyoushi-converter/lib/verifier.mjs';
import { publish, verify } from './build.mjs';

function summarizeCatalog(row) {
  return ['popular', 'latest', 'search']
    .filter(mode => Object.prototype.hasOwnProperty.call(row, mode))
    .map(mode => `${mode}:${row[mode]}`)
    .join(', ');
}

function buildReportContext(dir, rows) {
  const path = join(dir, 'index.v2.json');
  const index = JSON.parse(readFileSync(path));
  const comics = index.plugins.filter(p => p.mediaType === 'comic');
  const results = new Map(rows.map(row => [row.id, row]));
  if (!comics.length || results.size !== rows.length || comics.length !== rows.length ||
      comics.some(p => !results.has(p.id))) throw Error('Incomplete verification report');
  return { path, index, comics, results };
}

function formatReportMarkdown(comics, results, at) {
  const lines = ['# 中文漫画源验收', '', at, '', '| ID | 通过阶段 | 失败步骤 | 错误 |', '| --- | --- | --- | --- |'];
  for (const entry of comics) {
    const row = results.get(entry.id);
    const { stage } = row;
    const catalogSummary = summarizeCatalog(row);
    const offlineOnly = row.offline === 'ok' && !stage && !row.failedAt && !row.error && !catalogSummary;
    const displayStage = offlineOnly ? 'offline' : (stage || '');
    const failedAt = offlineOnly ? '' : (row.failedAt || (!stage ? 'catalog' : ''));
    const error = offlineOnly ? '' : (row.error || (!stage ? (catalogSummary || 'emptyCatalog') : ''));
    lines.push('| ' + [entry.id, displayStage, failedAt, error].join(' | ') + ' |');
  }
  return lines.join('\n') + '\n';
}

export function renderMarkdownReport(dir, rows) {
  const { index, comics, results } = buildReportContext(dir, rows);
  const at = index.repo?.updatedAt || new Date().toISOString();
  writeFileSync(join(dir, 'verification-report.md'), formatReportMarkdown(comics, results, at));
}

export function recordResults(dir, rows, region) {
  const { path, index, comics, results } = buildReportContext(dir, rows);
  const at = new Date().toISOString();
  for (const entry of comics) {
    const { stage } = results.get(entry.id);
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
  writeFileSync(join(dir, 'verification-report.md'), formatReportMarkdown(comics, results, at));
}

if (import.meta.main) {
  const { values } = parseArgs({
    options: {
      out: { type: 'string' },
      region: { type: 'string' },
      'record-only': { type: 'boolean', default: false },
    },
  });
  const out = resolve(values.out);
  verify(out);
  if (values['record-only']) {
    renderMarkdownReport(out, JSON.parse(readFileSync(join(out, 'verification-report.json'))));
    verify(out);
  } else {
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
}
