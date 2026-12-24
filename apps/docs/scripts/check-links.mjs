// Every internal link of the built site opens a page, and every anchor exists.
import { existsSync, globSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { basePath, origin } from '../site.config.mjs';

const out = new URL('../out', import.meta.url).pathname;
const html = new Map();
const load = (file) => {
  if (!html.has(file)) html.set(file, readFileSync(file, 'utf8'));
  return html.get(file);
};
const problems = new Set();
let checked = 0;

for (const page of globSync('**/index.html', { cwd: out })) {
  const base = `${origin}${basePath}/${page.replace(/index\.html$/, '')}`;
  for (const [, raw] of load(join(out, page)).matchAll(/<(?:a|link|img|script)\b[^>]*?\s(?:href|src)="([^"]+)"/g)) {
    const url = new URL(raw.replaceAll('&amp;', '&'), base);
    if (url.origin !== origin) continue;
    checked++;
    if (!url.pathname.startsWith(`${basePath}/`)) {
      problems.add(`${page}: ${raw} is outside ${basePath}.`);
      continue;
    }
    let file = join(out, decodeURIComponent(url.pathname.slice(basePath.length)));
    if (existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html');
    if (!existsSync(file)) problems.add(`${page}: ${raw} does not exist.`);
    else if (url.hash && file.endsWith('.html') && !load(file).includes(`id="${decodeURIComponent(url.hash.slice(1))}"`))
      problems.add(`${page}: ${raw} has no such heading.`);
  }
}

if (problems.size) {
  console.error([...problems].join('\n'));
  process.exit(1);
}
console.log(`${checked} internal links work.`);
