// Every page exists in both languages, with the same code and the same anchors.
import { existsSync, globSync } from 'node:fs';
import { join } from 'node:path';
import { content, pages, read } from './pages.mjs';

const problems = [];
const anchor = (heading) =>
  heading.match(/\[#(.+)\]$/)?.[1] ??
  heading
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s_-]/gu, '')
    .trim()
    .replace(/\s/g, '-');
const anchors = (prose) => [...prose.matchAll(/^#{2,4} (.+)$/gm)].map(([, heading]) => anchor(heading));

for (const page of pages) {
  if (!existsSync(join(content, `${page}.pt.mdx`))) {
    problems.push(`${page}.pt.mdx is missing.`);
    continue;
  }
  const en = read(`${page}.mdx`);
  const pt = read(`${page}.pt.mdx`);
  if (JSON.stringify(en.code) !== JSON.stringify(pt.code)) {
    const index = en.code.findIndex((block, i) => JSON.stringify(block) !== JSON.stringify(pt.code[i]));
    problems.push(`${page}: code block ${(index < 0 ? en.code.length : index) + 1} differs between the languages.`);
  }
  const [a, b] = [anchors(en.prose), anchors(pt.prose)];
  if (a.join() !== b.join()) {
    const index = Math.max(0, a.findIndex((id, i) => id !== b[i]));
    problems.push(`${page}: heading ${index + 1} needs the same anchor in both languages: ${a[index]} and ${b[index]}.`);
  }
}
for (const file of globSync('**/*.pt.{mdx,json}', { cwd: content })) {
  if (!existsSync(join(content, file.replace('.pt.', '.')))) problems.push(`${file} has no English version.`);
}

if (problems.length) {
  console.error(problems.join('\n'));
  process.exit(1);
}
console.log(`${pages.length} pages match in both languages.`);
