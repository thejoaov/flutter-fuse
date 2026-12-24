import type { Metadata } from 'next';
import { Mark } from '@/components/logo';
import { fonts } from '@/lib/fonts';
import { basePath } from '@/lib/shared';
import './global.css';

export const metadata: Metadata = { title: 'Page not found | Fuse' };

const messages = {
  en: {
    lang: 'en',
    title: 'This page does not exist.',
    text: 'The address may be wrong, or the page may have moved.',
    link: 'Open the documentation',
  },
  pt: {
    lang: 'pt-BR',
    title: 'Esta página não existe.',
    text: 'O endereço pode estar errado, ou a página mudou de lugar.',
    link: 'Abrir a documentação',
  },
};

// GitHub Pages serves one file for every address it does not know, so the
// browser picks the language and the theme.
const pick = `(function () {
  var root = document.documentElement;
  var pt = location.pathname.indexOf('${basePath}/pt/') === 0 ||
    (location.pathname.indexOf('${basePath}/en/') !== 0 && /^pt\\b/i.test(navigator.language));
  root.lang = pt ? 'pt-BR' : 'en';
  root.dataset.lang = pt ? 'pt' : 'en';
  var theme = localStorage.getItem('theme');
  if (theme === 'dark' || (theme !== 'light' && matchMedia('(prefers-color-scheme: dark)').matches))
    root.classList.add('dark');
})()`;

export default function NotFound() {
  return (
    <html lang="en" data-lang="en" className={fonts} suppressHydrationWarning>
      <body className="grid min-h-screen place-items-center px-6">
        <script dangerouslySetInnerHTML={{ __html: pick }} />
        {Object.entries(messages).map(([key, copy]) => (
          <main key={key} lang={copy.lang} data-for={key} className="not-found max-w-xl py-16">
            <Mark className="h-20 w-auto" />
            <h1 className="mt-8 text-4xl font-semibold tracking-tight text-balance sm:text-5xl">{copy.title}</h1>
            <p className="mt-4 text-lg text-fd-muted-foreground">{copy.text}</p>
            <a
              href={`${basePath}/${key}/docs/`}
              className="mt-8 inline-flex min-h-12 items-center rounded-lg bg-iris px-6 font-semibold text-white"
            >
              {copy.link}
            </a>
          </main>
        ))}
      </body>
    </html>
  );
}
