import { copyFile, mkdir, readdir, rm, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const output = resolve(root, 'dist');
if (dirname(output) !== root || output === root) {
  throw new Error('Unsafe Cloudflare output directory');
}

const runtimeFiles = [
  'index.html',
  'config.js',
  'nyilora-reporting.js',
  'collection-tracking.js',
  'nyilora-client-documents.js',
  'nyilora-financial-statements.js',
  'manifest.webmanifest',
  'sw.js',
  'icons/nyilora-192.png',
  'icons/nyilora-512.png',
];

await rm(output, { recursive: true, force: true });
await mkdir(output, { recursive: true });
for (const name of runtimeFiles) {
  await mkdir(dirname(join(output, name)), { recursive: true });
  await copyFile(join(root, name), join(output, name));
}
await writeFile(join(output, '_headers'), `/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: strict-origin-when-cross-origin\n  X-Frame-Options: SAMEORIGIN\n/\n  Cache-Control: no-cache, max-age=0, must-revalidate\n/index.html\n  Cache-Control: no-cache, max-age=0, must-revalidate\n/sw.js\n  Cache-Control: no-cache, max-age=0, must-revalidate\n`);
await writeFile(join(output, '404.html'), '<!doctype html><html lang="en"><meta charset="utf-8"><title>Not found</title><h1>Not found</h1><a href="/">Return to Nyilora</a></html>\n');

const actual = (await readdir(output)).sort();
const expected = [...new Set(runtimeFiles.map(name=>name.split('/')[0])), '_headers', '404.html'].sort();
if (JSON.stringify(actual) !== JSON.stringify(expected)) {
  throw new Error(`Unexpected Cloudflare output: ${actual.join(', ')}`);
}
const actualIcons=(await readdir(join(output,'icons'))).sort();
if(JSON.stringify(actualIcons)!==JSON.stringify(['nyilora-192.png','nyilora-512.png'])){
  throw new Error(`Unexpected Cloudflare icons: ${actualIcons.join(', ')}`);
}
console.log(`Cloudflare output: ${actual.join(', ')}`);
