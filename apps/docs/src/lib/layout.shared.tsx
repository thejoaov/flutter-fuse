import { pt } from '@fumadocs/language/pt';
import { uiTranslations } from 'fumadocs-ui/i18n';
import type { BaseLayoutProps } from 'fumadocs-ui/layouts/shared';
import { Logo } from '@/components/logo';
import { i18n, type Lang } from './i18n';
import { repository } from './shared';

export const translations = i18n
  .translations()
  .extend(uiTranslations())
  .preset('pt', pt())
  .add({
    en: { displayName: 'English' },
    pt: { displayName: 'Português' },
  });

const labels: Record<Lang, { docs: string }> = {
  en: { docs: 'Documentation' },
  pt: { docs: 'Documentação' },
};

export function baseOptions(lang: string): BaseLayoutProps {
  return {
    nav: { title: <Logo />, url: `/${lang}` },
    githubUrl: repository,
  };
}

export function homeOptions(lang: string): BaseLayoutProps {
  return {
    ...baseOptions(lang),
    links: [
      { text: labels[lang as Lang].docs, url: `/${lang}/docs`, active: 'nested-url' },
      { text: 'pub.dev', url: 'https://pub.dev/packages/fuse_cli', external: true },
    ],
  };
}
