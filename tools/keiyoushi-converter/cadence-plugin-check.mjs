#!/usr/bin/env node
import { readFileSync } from 'node:fs';
import { verifyPlugin } from './lib/verifier.mjs';

const files = process.argv.slice(2);
if (!files.length) throw Error('Usage: cadence-plugin-check <file.js> ...');
for (const file of files) {
  const { id, sha256 } = verifyPlugin(readFileSync(file));
  console.log(id, sha256);
}
