import { metaSchema, pageSchema } from 'fumadocs-core/source/schema';
import { llms, loader } from 'fumadocs-core/source';
import { defineDocs } from 'fumadocs-mdx/macro';
import { i18n } from './i18n';
import { docsRoute } from './shared';

const docs = defineDocs({
  dir: 'content/docs',
  docs: { schema: pageSchema },
  meta: { schema: metaSchema },
});

export const source = loader(docs.toFumadocsSource(), {
  baseUrl: docsRoute,
  i18n,
});

export const docsLlms = llms(source, {
  renderPage: async (page) =>
    `# ${page.data.title} (${page.url})\n\n${await page.data.getText('processed')}`,
  renderUrl: (item) =>
    /^\/.*\.(md|txt)$/.test(item.url) ? `/llms.mdx${item.url}` : item.url,
});
