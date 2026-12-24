import { createGetUrl } from 'fumadocs-core/source';
import { basePath, origin } from '../../site.config.mjs';

export { basePath, origin };

export const appName = 'Fuse';
export const docsRoute = '/docs';
export const siteUrl = `${origin}${basePath}`;
export const repository = 'https://github.com/thejoaov/flutter-fuse';

const getImageUrl = createGetUrl('/og/docs');

export function getPageImageUrl(page: { slugs: string[]; locale?: string }) {
  const segments = [page.locale ?? 'en', ...page.slugs, 'image.png'];
  return { segments, url: getImageUrl(segments) };
}

/** The addresses of one page in every language, for search engines. */
export function alternates(lang: string, path: string) {
  return {
    canonical: `${siteUrl}/${lang}${path}`,
    languages: {
      en: `${siteUrl}/en${path}`,
      'pt-BR': `${siteUrl}/pt${path}`,
      'x-default': `${siteUrl}/en${path}`,
    },
  };
}
