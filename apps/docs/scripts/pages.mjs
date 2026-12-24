import { globSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

export const content = new URL('../content/docs', import.meta.url).pathname;

const fence = /^```(\S*)([^\n]*)\n(.*?)^```$/gms;

/** Every English page: its path without the extension. */
export const pages = globSync('**/*.mdx', { cwd: content })
  .filter((file) => !file.endsWith('.pt.mdx'))
  .map((file) => file.slice(0, -'.mdx'.length))
  .sort();

export function read(file) {
  const text = readFileSync(join(content, file), 'utf8');
  const code = [...text.matchAll(fence)].map(([, lang, meta, source]) => ({
    lang,
    title: meta.match(/title="([^"]+)"/)?.[1],
    source,
  }));
  return { text, code, prose: text.replace(fence, '') };
}
