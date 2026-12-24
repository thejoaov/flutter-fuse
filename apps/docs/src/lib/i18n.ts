import { defineI18n } from 'fumadocs-core/i18n';

// The site is static, so nothing can rewrite a URL without a language.
export const i18n = defineI18n({
  defaultLanguage: 'en',
  languages: ['en', 'pt'],
});

export type Lang = 'en' | 'pt';

export const htmlLang: Record<Lang, string> = { en: 'en', pt: 'pt-BR' };
