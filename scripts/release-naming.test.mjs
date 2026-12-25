import { strict as assert } from 'node:assert';
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  formatArtifactName,
  normalizeVersion,
  readPubspecVersion,
  releaseArtifactsForVersion,
  resolveVersion,
  validateArtifactName,
} from './release-naming.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SCRIPT = path.join(ROOT, 'scripts/release-naming.mjs');

test('resolveVersion handles tag push, workflow_dispatch default, override, and rejects invalid versions', () => {
  assert.equal(resolveVersion({ githubRef: 'refs/tags/v1.2.3' }), 'v1.2.3');
  assert.equal(resolveVersion({ githubRef: 'refs/tags/v1.2.3-rc.1' }), 'v1.2.3-rc.1');
  assert.equal(
    resolveVersion({ inputVersion: '0.4.0', githubRef: 'refs/heads/main' }),
    'v0.4.0',
  );
  assert.equal(
    resolveVersion({ inputVersion: 'v0.4.0-beta.2', githubRef: 'refs/tags/v0.3.0' }),
    'v0.4.0-beta.2',
  );

  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'cadence-release-naming-'));
  try {
    const pubspec = path.join(tmpDir, 'pubspec.yaml');
    writeFileSync(pubspec, 'name: cadence_client\nversion: 1.4.2+9\n', 'utf8');
    assert.equal(readPubspecVersion(pubspec), 'v1.4.2');
    assert.equal(
      resolveVersion({ inputVersion: '', githubRef: 'refs/heads/main', pubspecPath: pubspec }),
      'v1.4.2',
    );
  } finally {
    rmSync(tmpDir, { recursive: true, force: true });
  }

  for (const bad of ['', '   ', 'v', 'v1.0', 'v01.2.3', 'v1.0.0--rc.1', 'v1.0.0-', 'v1.0.0+1', 'main', '../v1.0.0']) {
    assert.throws(() => normalizeVersion(bad), `expected invalid version to throw: ${bad}`);
  }
  assert.throws(() => resolveVersion({ githubRef: 'refs/tags/not-a-version' }));
});

test('releaseArtifactsForVersion produces exact 5-segment names for all release packages', () => {
  const result = releaseArtifactsForVersion('v0.3.0');
  assert.equal(result.version, 'v0.3.0');
  assert.deepEqual(result.byOutputKey, {
    server_linux_amd64: 'cadence-server-v0.3.0-linux-amd64.tar.gz',
    server_linux_arm64: 'cadence-server-v0.3.0-linux-arm64.tar.gz',
    server_windows_amd64: 'cadence-server-v0.3.0-windows-amd64.zip',
    client_windows_x64: 'cadence-v0.3.0-windows-x64.zip',
    client_android_universal: 'cadence-v0.3.0-android-universal.apk',
  });
  assert.deepEqual(result.filenames, [
    'cadence-server-v0.3.0-linux-amd64.tar.gz',
    'cadence-server-v0.3.0-linux-arm64.tar.gz',
    'cadence-server-v0.3.0-windows-amd64.zip',
    'cadence-v0.3.0-windows-x64.zip',
    'cadence-v0.3.0-android-universal.apk',
  ]);
  for (const filename of result.filenames) {
    assert.equal(filename.includes('--'), false, filename);
    const parsed = validateArtifactName(filename);
    assert.equal(parsed.version, 'v0.3.0');
  }
});

test('formatArtifactName and validateArtifactName support extended platforms and reject malformed names', () => {
  const macDmg = formatArtifactName({
    name: 'cadence',
    version: '1.0.0-rc.1',
    platform: 'macos',
    arch: 'arm64',
    ext: 'dmg',
  });
  assert.equal(macDmg, 'cadence-v1.0.0-rc.1-macos-arm64.dmg');
  assert.deepEqual(validateArtifactName(macDmg), {
    name: 'cadence',
    version: 'v1.0.0-rc.1',
    platform: 'macos',
    arch: 'arm64',
    ext: 'dmg',
  });

  const androidAbi = formatArtifactName({
    name: 'cadence',
    version: 'v1.0.0',
    platform: 'android',
    arch: 'arm64-v8a',
    ext: 'apk',
  });
  assert.equal(androidAbi, 'cadence-v1.0.0-android-arm64-v8a.apk');
  assert.deepEqual(validateArtifactName(androidAbi), {
    name: 'cadence',
    version: 'v1.0.0',
    platform: 'android',
    arch: 'arm64-v8a',
    ext: 'apk',
  });

  for (const bad of [
    'cadence-windows-x64.zip',
    'cadence-android-universal.apk',
    'cadence-server-linux-amd64.tar.gz',
    'cadence--windows-x64.zip',
    'cadence-v0.3.0--x64.zip',
    'cadence-v0.3.0-windows-.zip',
    '../cadence-v0.3.0-windows-x64.zip',
  ]) {
    assert.throws(() => validateArtifactName(bad), `expected invalid artifact name to throw: ${bad}`);
  }
});

test('CLI github-outputs emits exact names for tag push and workflow_dispatch triggers', () => {
  const tagOut = execFileSync(process.execPath, [SCRIPT, 'github-outputs'], {
    encoding: 'utf8',
    env: { ...process.env, INPUT_VERSION: '', GITHUB_REF: 'refs/tags/v1.0.0' },
  });
  assert.equal(
    tagOut.trim(),
    [
      'version=v1.0.0',
      'server_linux_amd64=cadence-server-v1.0.0-linux-amd64.tar.gz',
      'server_linux_arm64=cadence-server-v1.0.0-linux-arm64.tar.gz',
      'server_windows_amd64=cadence-server-v1.0.0-windows-amd64.zip',
      'client_windows_x64=cadence-v1.0.0-windows-x64.zip',
      'client_android_universal=cadence-v1.0.0-android-universal.apk',
    ].join('\n'),
  );

  const pubspecVersion = readPubspecVersion();
  const dispatchOut = execFileSync(process.execPath, [SCRIPT, 'github-outputs'], {
    encoding: 'utf8',
    env: { ...process.env, INPUT_VERSION: '', GITHUB_REF: 'refs/heads/main' },
  });
  assert.equal(
    dispatchOut.trim(),
    [
      `version=${pubspecVersion}`,
      `server_linux_amd64=cadence-server-${pubspecVersion}-linux-amd64.tar.gz`,
      `server_linux_arm64=cadence-server-${pubspecVersion}-linux-arm64.tar.gz`,
      `server_windows_amd64=cadence-server-${pubspecVersion}-windows-amd64.zip`,
      `client_windows_x64=cadence-${pubspecVersion}-windows-x64.zip`,
      `client_android_universal=cadence-${pubspecVersion}-android-universal.apk`,
    ].join('\n'),
  );

  const overrideOut = execFileSync(process.execPath, [SCRIPT, 'github-outputs'], {
    encoding: 'utf8',
    env: { ...process.env, INPUT_VERSION: '0.5.0-rc.1', GITHUB_REF: 'refs/heads/main' },
  });
  assert.ok(overrideOut.includes('version=v0.5.0-rc.1\n'));
  assert.ok(overrideOut.includes('client_android_universal=cadence-v0.5.0-rc.1-android-universal.apk\n'));
});

test('release workflow, Makefile, and README have no legacy unversioned package filenames', () => {
  const legacyNames = [
    'cadence-server-linux-amd64.tar.gz',
    'cadence-server-linux-arm64.tar.gz',
    'cadence-server-linux-{amd64,arm64}.tar.gz',
    'cadence-server-windows-amd64.zip',
    'cadence-windows-x64.zip',
    'cadence-android-universal.apk',
  ];

  const releaseYml = readFileSync(path.join(ROOT, '.github/workflows/release.yml'), 'utf8');
  const makefile = readFileSync(path.join(ROOT, 'Makefile'), 'utf8');
  const readme = readFileSync(path.join(ROOT, 'README.md'), 'utf8');

  for (const [label, content] of [
    ['.github/workflows/release.yml', releaseYml],
    ['Makefile', makefile],
    ['README.md', readme],
  ]) {
    for (const legacy of legacyNames) {
      assert.equal(content.includes(legacy), false, `${label} still contains legacy name: ${legacy}`);
    }
  }

  assert.equal(makefile.includes('../dist/cadence-server-linux-amd64'), false);
  assert.ok(makefile.includes('scripts/release-naming.mjs'));
  assert.ok(releaseYml.includes('resolve-version:'));
  assert.ok(releaseYml.includes('node scripts/release-naming.mjs github-outputs >> "$GITHUB_OUTPUT"'));
  assert.ok(releaseYml.includes('needs: [resolve-version, build-server, build-windows, build-android]'));
  assert.ok(readme.includes('<安装包名称>-<版本号>-<系统平台>-<架构>.<尾缀>'));
});

test('readPubspecVersion parses only top-level version values and handles quotes, comments, and malformed YAML', () => {
  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'cadence-pubspec-version-'));
  try {
    const writePubspec = (name, content) => {
      const filePath = path.join(tmpDir, name);
      writeFileSync(filePath, content, 'utf8');
      return filePath;
    };

    assert.equal(readPubspecVersion(writePubspec('plain.yaml', 'name: foo\nversion: 1.2.3+4\n')), 'v1.2.3');
    assert.equal(readPubspecVersion(writePubspec('crlf.yaml', 'name: foo\r\nversion: 1.2.3+4\r\n')), 'v1.2.3');
    assert.equal(readPubspecVersion(writePubspec('bom.yaml', '\uFEFFversion: 1.2.3+4\n')), 'v1.2.3');
    assert.equal(readPubspecVersion(writePubspec('dquote.yaml', 'name: foo\nversion: "1.2.3+4"\n')), 'v1.2.3');
    assert.equal(readPubspecVersion(writePubspec('squote.yaml', "name: foo\nversion: '1.2.3+4'\n")), 'v1.2.3');
    assert.equal(
      readPubspecVersion(writePubspec('comment.yaml', 'name: foo\nversion: 1.2.3-rc.1+4 # release\n')),
      'v1.2.3-rc.1',
    );
    assert.equal(
      readPubspecVersion(writePubspec('dquote-comment.yaml', 'name: foo\nversion: "1.2.3-rc.1+4" # release\n')),
      'v1.2.3-rc.1',
    );
    assert.equal(
      readPubspecVersion(writePubspec('squote-comment.yaml', "name: foo\nversion: '1.2.3-rc.1+4' # release\n")),
      'v1.2.3-rc.1',
    );
    assert.equal(
      readPubspecVersion(
        writePubspec('indented-before-top.yaml', 'dependencies:\n  bar:\n    version: 9.9.9\nversion: 0.3.0+1\n'),
      ),
      'v0.3.0',
    );

    const invalidCases = [
      ['indented-only.yaml', 'dependencies:\n  bar:\n    version: 9.9.9\n'],
      ['multiline.yaml', 'name: foo\nversion:\n1.2.3\n'],
      ['empty-comment.yaml', 'name: foo\nversion:   # comment\n1.2.3\n'],
      ['empty-quotes.yaml', 'name: foo\nversion: ""\n'],
      ['mismatched-quotes.yaml', 'name: foo\nversion: "1.2.3\'\n'],
      ['trailing-after-quote.yaml', 'name: foo\nversion: "1.2.3" extra\n'],
      ['trailing-plain.yaml', 'name: foo\nversion: 1.2.3 extra\n'],
      ['empty-build.yaml', 'name: foo\nversion: 1.2.3+\n'],
      ['double-build.yaml', 'name: foo\nversion: 1.2.3+1+2\n'],
      ['hash-without-space.yaml', 'name: foo\nversion: 1.2.3#notacomment\n'],
    ];

    for (const [name, content] of invalidCases) {
      assert.throws(
        () => readPubspecVersion(writePubspec(name, content)),
        `expected invalid pubspec ${name} to throw`,
      );
    }
  } finally {
    rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('Makefile server-build-linux fails fast on invalid VERSION and filename resolution errors', () => {
  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'cadence-make-invalid-ver-'));
  try {
    mkdirSync(path.join(tmpDir, 'scripts'), { recursive: true });
    mkdirSync(path.join(tmpDir, 'client'), { recursive: true });
    copyFileSync(path.join(ROOT, 'Makefile'), path.join(tmpDir, 'Makefile'));
    copyFileSync(SCRIPT, path.join(tmpDir, 'scripts/release-naming.mjs'));
    copyFileSync(path.join(ROOT, 'client/pubspec.yaml'), path.join(tmpDir, 'client/pubspec.yaml'));

    const res = spawnSync('make', ['server-build-linux', 'VERSION=invalid-version'], {
      cwd: tmpDir,
      encoding: 'utf8',
    });
    assert.equal(res.error, undefined, `make failed to spawn: ${res.error}`);
    assert.notEqual(res.status, 0, 'expected non-zero exit code for invalid VERSION');
    assert.match(res.stderr, /Invalid release version "invalid-version"/);
    assert.equal(res.stdout.includes('Built dist/'), false);
    assert.equal(existsSync(path.join(tmpDir, 'dist')), false, 'dist/ must not be created when version validation fails');
  } finally {
    rmSync(tmpDir, { recursive: true, force: true });
  }

  const tmpDir2 = mkdtempSync(path.join(os.tmpdir(), 'cadence-make-filename-err-'));
  try {
    mkdirSync(path.join(tmpDir2, 'scripts'), { recursive: true });
    copyFileSync(path.join(ROOT, 'Makefile'), path.join(tmpDir2, 'Makefile'));
    writeFileSync(
      path.join(tmpDir2, 'scripts/release-naming.mjs'),
      [
        'const cmd = process.argv[2];',
        'if (cmd === "version") { process.stdout.write("v0.3.0\\n"); process.exit(0); }',
        'process.stderr.write("stub filename failure\\n");',
        'process.exit(1);',
      ].join('\n'),
      'utf8',
    );

    const res = spawnSync('make', ['server-build-linux'], {
      cwd: tmpDir2,
      encoding: 'utf8',
    });
    assert.equal(res.error, undefined, `make failed to spawn: ${res.error}`);
    assert.notEqual(res.status, 0, 'expected non-zero exit code when filename step fails');
    assert.match(res.stderr, /stub filename failure/);
    assert.equal(existsSync(path.join(tmpDir2, 'dist')), false, 'dist/ must not be created when filename resolution fails');
  } finally {
    rmSync(tmpDir2, { recursive: true, force: true });
  }
});
