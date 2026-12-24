import type { Metadata } from 'next';
import { i18nProvider } from 'fumadocs-ui/i18n';
import { Provider } from '@/components/provider';
import { fonts } from '@/lib/fonts';
import { htmlLang, i18n, type Lang } from '@/lib/i18n';
import { translations } from '@/lib/layout.shared';
import { appName, origin } from '@/lib/shared';
import '../global.css';

export const metadata: Metadata = {
  metadataBase: new URL(origin),
  title: { default: appName, template: `%s | ${appName}` },
};

export const dynamicParams = false;

export function generateStaticParams() {
  return i18n.languages.map((lang) => ({ lang }));
}

export default async function Layout({ params, children }: LayoutProps<'/[lang]'>) {
  const { lang } = await params;
  return (
    <html lang={htmlLang[lang as Lang]} className={fonts} suppressHydrationWarning>
      <body className="flex min-h-screen flex-col">
        <Provider i18n={i18nProvider(translations, lang)}>{children}</Provider>
      </body>
    </html>
  );
}
