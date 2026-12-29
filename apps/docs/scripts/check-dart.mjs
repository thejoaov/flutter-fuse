// Analyzes the Dart examples of the docs against the packages of this
// repository. A block with a file name is a whole file and is checked.
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { pages, read } from './pages.mjs';

const packages = new URL('../../../packages', import.meta.url).pathname;
const app = mkdtempSync(join(tmpdir(), 'fuse-docs-'));
const write = (file, text) => {
  mkdirSync(dirname(join(app, file)), { recursive: true });
  writeFileSync(join(app, file), text);
};
const run = (command, ...args) => execFileSync(command, args, { cwd: app, stdio: 'inherit' });

const names = ['fuse_cli', 'fuse_live_activities', 'fuse_native', 'fuse_plugin_sdk', 'fuse_router', 'fuse_router_generator', 'fuse_widgets'];
const paths = names.map((name) => `  ${name}:\n    path: ${join(packages, name)}\n`).join('');
write(
  'pubspec.yaml',
  `name: fuse_docs_examples
publish_to: none
environment:
  sdk: ^3.13.0
dependencies:
  flutter:
    sdk: flutter
${paths}  material_ui: ^1.0.0
  web: any
dev_dependencies:
  flutter_test:
    sdk: flutter
dependency_overrides:
${paths}`,
);
write('analysis_options.yaml', 'analyzer:\n  language:\n    strict-casts: true\n');

let count = 0;
for (const page of pages) {
  const seen = new Map();
  for (const { lang, title, source } of read(`${page}.mdx`).code) {
    // Files of a local module belong to another package.
    if (!title || title.startsWith('modules/') || !['dart', 'swift', 'kotlin'].includes(lang)) continue;
    // A page can show a file twice. Pages of one section share a folder.
    const copy = seen.get(title) ?? 0;
    seen.set(title, copy + 1);
    const section = page.includes('/') ? page.split('/')[0] : 'start';
    const folder = copy ? `${section}-${copy}` : section;
    // The route generator discovers files under lib/app and writes lib/routes.g.dart.
    const file = section === 'router' ? title : `lib/${folder.replace(/-/g, '_')}/${title.replace(/^lib\//, '')}`;
    write(file, source);
    if (lang === 'dart') count++;
    // Fuse asks for native code, which a page about contracts does not show.
    const [, spec] = source.match(/abstract class (\w+)Spec/) ?? [];
    if (spec && !read(`${page}.mdx`).code.some((block) => block.lang === 'kotlin'))
      write(`${dirname(file)}/${spec}.kt`, `package docs\n\nclass ${spec} : ${spec}Spec\n`);
  }
}

run('flutter', 'pub', 'get');
run('dart', 'run', 'fuse_cli', 'generate');
// material.dart is deprecated since Flutter 3.47, but most apps still import it.
run('flutter', 'analyze', '--no-pub', '--no-fatal-infos');
console.log(`${count} Dart examples have no problems.`);
