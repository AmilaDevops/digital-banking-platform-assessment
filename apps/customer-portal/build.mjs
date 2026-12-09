// Dependency-free build: copies src/ to dist/, content-hashes the JS/CSS so
// they can be cached forever (Cache-Control: immutable), and rewrites the
// references in index.html. index.html itself is served no-cache, so a new
// release is picked up on the next page load.
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { extname, join } from 'node:path';

const SRC = 'src';
const OUT = 'dist';
const build = process.env.CI_COMMIT_SHORT_SHA || 'local';

rmSync(OUT, { recursive: true, force: true });
mkdirSync(join(OUT, 'assets'), { recursive: true });

const hashed = new Map();
const hashName = (file, content) => {
  const h = createHash('sha256').update(content).digest('hex').slice(0, 10);
  const ext = extname(file);
  return `${file.slice(0, -ext.length)}.${h}${ext}`;
};

// format.js first so app.js can be rewritten to import the hashed name.
const order = (a, b) => (a === 'app.js') - (b === 'app.js');
for (const file of readdirSync(SRC).filter((f) => f !== 'index.html').sort(order)) {
  let content = readFileSync(join(SRC, file), 'utf8');
  for (const [from, to] of hashed) content = content.replaceAll(`./${from}`, `./${to}`);
  const name = hashName(file, content);
  hashed.set(file, name);
  writeFileSync(join(OUT, 'assets', name), content);
}

let html = readFileSync(join(SRC, 'index.html'), 'utf8');
for (const [from, to] of hashed) html = html.replaceAll(`/assets/${from}`, `/assets/${to}`);
html = html.replace('<html lang="en">', `<html lang="en" data-build="${build}">`);
writeFileSync(join(OUT, 'index.html'), html);

console.log('built', [...hashed.values()].join(', '));
