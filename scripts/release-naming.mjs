#!/usr/bin/env node
// Single source of truth for Cadence release package naming:
// <package-name>-<version>-<platform>-<arch>.<ext>
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const THIS_FILE = fileURLToPath(import.meta.url);
const DEFAULT_PUBSPEC_PATH = path.resolve(path.dirname(THIS_FILE), '../client/pubspec.yaml');

export const NAME_RE = /^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/;
export const VERSION_RE =
  /^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:-(?:0|[1-9]\d*|[0-9A-Za-z-]*[A-Za-z][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|[0-9A-Za-z-]*[A-Za-z][0-9A-Za-z-]*))*)?$/;
export const PLATFORM_RE = /^(?:linux|windows|android|macos|ios)$/;
export const ARCH_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
export const EXT_RE = /^(?:tar\.gz|zip|apk|dmg|ipa|exe|deb|rpm)$/;

export const ARTIFACT_FILENAME_RE =
  /^(?<name>[a-z][a-z0-9]*(?:-[a-z0-9]+)*)-(?<version>v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:-[0-9A-Za-z.]+(?:-[0-9A-Za-z.]+)*)?)-(?<platform>linux|windows|android|macos|ios)-(?<arch>[a-z0-9]+(?:-[a-z0-9]+)*)\.(?<ext>tar\.gz|zip|apk|dmg|ipa|exe|deb|rpm)$/;

export const RELEASE_TARGETS = Object.freeze([
  Object.freeze({
    id: 'server-linux-amd64',
    outputKey: 'server_linux_amd64',
    name: 'cadence-server',
    platform: 'linux',
    arch: 'amd64',
    ext: 'tar.gz',
  }),
  Object.freeze({
    id: 'server-linux-arm64',
    outputKey: 'server_linux_arm64',
    name: 'cadence-server',
    platform: 'linux',
    arch: 'arm64',
    ext: 'tar.gz',
  }),
  Object.freeze({
    id: 'server-windows-amd64',
    outputKey: 'server_windows_amd64',
    name: 'cadence-server',
    platform: 'windows',
    arch: 'amd64',
    ext: 'zip',
  }),
  Object.freeze({
    id: 'client-windows-x64',
    outputKey: 'client_windows_x64',
    name: 'cadence',
    platform: 'windows',
    arch: 'x64',
    ext: 'zip',
  }),
  Object.freeze({
    id: 'client-android-universal',
    outputKey: 'client_android_universal',
    name: 'cadence',
    platform: 'android',
    arch: 'universal',
    ext: 'apk',
  }),
]);

export function normalizeVersion(raw) {
  if (typeof raw !== 'string') {
    throw new Error('Release version must be a non-empty string.');
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    throw new Error('Release version must not be empty.');
  }
  const candidate = /^\d/.test(trimmed) ? `v${trimmed}` : trimmed;
  if (candidate.includes('--') || candidate.endsWith('-') || !VERSION_RE.test(candidate)) {
    throw new Error(`Invalid release version "${raw}". Expected semver like v0.3.0 or v0.3.0-rc.1.`);
  }
  const dashIndex = candidate.indexOf('-');
  if (dashIndex !== -1) {
    const prerelease = candidate.slice(dashIndex + 1);
    for (const part of prerelease.split('.')) {
      if (!part || part.startsWith('-') || part.endsWith('-')) {
        throw new Error(`Invalid prerelease segment in version "${raw}".`);
      }
    }
  }
  return candidate;
}

export function readPubspecVersion(pubspecPath = DEFAULT_PUBSPEC_PATH) {
  const content = readFileSync(pubspecPath, 'utf8').replace(/^\uFEFF/, '');
  for (const line of content.split(/\r?\n/)) {
    const match = /^version:[ \t]*(.*)$/.exec(line);
    if (!match) {
      continue;
    }
    let raw = match[1].trim();
    if (raw.startsWith('"') || raw.startsWith("'")) {
      const quote = raw[0];
      const closingIndex = raw.indexOf(quote, 1);
      if (closingIndex === -1) {
        throw new Error(`Invalid quoted version field in ${pubspecPath}.`);
      }
      const afterQuote = raw.slice(closingIndex + 1);
      if (afterQuote.trim() !== '' && !/^[ \t]+#/.test(afterQuote)) {
        throw new Error(`Invalid trailing content in version field of ${pubspecPath}.`);
      }
      raw = raw.slice(1, closingIndex);
    } else {
      raw = raw.replace(/(?:^|[ \t]+)#.*$/, '').trim();
    }
    if (!raw || /\s/.test(raw)) {
      throw new Error(`Invalid version field in ${pubspecPath}.`);
    }
    const plusIndex = raw.indexOf('+');
    let semver = raw;
    if (plusIndex !== -1) {
      semver = raw.slice(0, plusIndex);
      const build = raw.slice(plusIndex + 1);
      if (!/^[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*$/.test(build)) {
        throw new Error(`Invalid build metadata in version "${raw}" of ${pubspecPath}.`);
      }
    }
    return normalizeVersion(semver);
  }
  throw new Error(`Unable to find version field in ${pubspecPath}.`);
}

export function resolveVersion({
  inputVersion = '',
  githubRef = '',
  pubspecPath = DEFAULT_PUBSPEC_PATH,
} = {}) {
  if (typeof inputVersion === 'string' && inputVersion.trim() !== '') {
    return normalizeVersion(inputVersion);
  }
  if (typeof githubRef === 'string' && githubRef.startsWith('refs/tags/')) {
    return normalizeVersion(githubRef.slice('refs/tags/'.length));
  }
  return readPubspecVersion(pubspecPath);
}

export function formatArtifactName({ name, version, platform, arch, ext }) {
  if (typeof name !== 'string' || !NAME_RE.test(name)) {
    throw new Error(`Invalid package name "${name}".`);
  }
  const normalizedVersion = normalizeVersion(version);
  if (typeof platform !== 'string' || !PLATFORM_RE.test(platform)) {
    throw new Error(`Invalid platform "${platform}".`);
  }
  if (typeof arch !== 'string' || !ARCH_RE.test(arch)) {
    throw new Error(`Invalid architecture "${arch}".`);
  }
  if (typeof ext !== 'string' || !EXT_RE.test(ext)) {
    throw new Error(`Invalid extension "${ext}".`);
  }
  const filename = `${name}-${normalizedVersion}-${platform}-${arch}.${ext}`;
  validateArtifactName(filename);
  return filename;
}

export function validateArtifactName(filename) {
  if (
    typeof filename !== 'string' ||
    !filename ||
    filename.includes('--') ||
    filename.includes('/') ||
    filename.includes('\\') ||
    filename.includes('..') ||
    /\s/.test(filename)
  ) {
    throw new Error(`Invalid artifact filename "${filename}".`);
  }
  const match = ARTIFACT_FILENAME_RE.exec(filename);
  if (!match || !match.groups) {
    throw new Error(`Artifact filename "${filename}" does not match <name>-<version>-<platform>-<arch>.<ext>.`);
  }
  normalizeVersion(match.groups.version);
  return { ...match.groups };
}

export function releaseArtifactsForVersion(rawVersion) {
  const version = normalizeVersion(rawVersion);
  const byOutputKey = {};
  const byId = {};
  const filenames = [];
  for (const target of RELEASE_TARGETS) {
    const filename = formatArtifactName({ ...target, version });
    byOutputKey[target.outputKey] = filename;
    byId[target.id] = filename;
    filenames.push(filename);
  }
  return { version, byOutputKey, byId, filenames };
}

function runCli(argv, env) {
  const [cmd, arg1, arg2] = argv;
  const pubspecPath = env.PUBSPEC_PATH || DEFAULT_PUBSPEC_PATH;

  if (cmd === 'version') {
    const version = resolveVersion({
      inputVersion: arg1 ?? env.INPUT_VERSION ?? '',
      githubRef: env.GITHUB_REF ?? '',
      pubspecPath,
    });
    process.stdout.write(`${version}\n`);
    return;
  }

  if (cmd === 'filename') {
    if (!arg1) {
      throw new Error('Usage: node scripts/release-naming.mjs filename <target-id> [version]');
    }
    const version = resolveVersion({
      inputVersion: arg2 ?? env.INPUT_VERSION ?? '',
      githubRef: env.GITHUB_REF ?? '',
      pubspecPath,
    });
    const { byId } = releaseArtifactsForVersion(version);
    if (!Object.prototype.hasOwnProperty.call(byId, arg1)) {
      throw new Error(`Unknown release target "${arg1}".`);
    }
    process.stdout.write(`${byId[arg1]}\n`);
    return;
  }

  if (cmd === 'list') {
    const version = resolveVersion({
      inputVersion: arg1 ?? env.INPUT_VERSION ?? '',
      githubRef: env.GITHUB_REF ?? '',
      pubspecPath,
    });
    const { filenames } = releaseArtifactsForVersion(version);
    process.stdout.write(`${filenames.join('\n')}\n`);
    return;
  }

  if (cmd === 'github-outputs') {
    const version = resolveVersion({
      inputVersion: env.INPUT_VERSION ?? '',
      githubRef: env.GITHUB_REF ?? '',
      pubspecPath,
    });
    const { byOutputKey } = releaseArtifactsForVersion(version);
    const lines = [`version=${version}`];
    for (const [key, value] of Object.entries(byOutputKey)) {
      lines.push(`${key}=${value}`);
    }
    process.stdout.write(`${lines.join('\n')}\n`);
    return;
  }

  throw new Error(
    'Usage: node scripts/release-naming.mjs <version [override]|filename <target-id> [version]|list [version]|github-outputs>',
  );
}

if (process.argv[1] && path.resolve(process.argv[1]) === THIS_FILE) {
  try {
    runCli(process.argv.slice(2), process.env);
  } catch (err) {
    process.stderr.write(`${err instanceof Error ? err.message : String(err)}\n`);
    process.exit(1);
  }
}
