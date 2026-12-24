import { defineConfig } from 'fumadocs-mdx/config';
import { fuseDark, fuseLight } from './src/lib/code-themes';

export default defineConfig({
  mdxOptions: {
    rehypeCodeOptions: { themes: { light: fuseLight, dark: fuseDark } },
  },
});
