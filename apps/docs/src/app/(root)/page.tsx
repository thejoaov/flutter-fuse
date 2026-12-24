import type { Metadata } from 'next';
import { alternates, basePath, siteUrl } from '@/lib/shared';

export const metadata: Metadata = {
  title: 'Fuse',
  alternates: { ...alternates('en', '/'), canonical: `${siteUrl}/en/` },
};

// GitHub Pages cannot read the language of a request, so the browser does it.
const redirect = `location.replace('${basePath}/' + (/^pt\\b/i.test(navigator.languages?.[0] ?? navigator.language) ? 'pt' : 'en') + '/' + location.hash)`;

export default function RootPage() {
  return (
    <>
      <script dangerouslySetInnerHTML={{ __html: redirect }} />
      <p>
        <a href={`${basePath}/en/`}>English</a> <a href={`${basePath}/pt/`}>Português</a>
      </p>
    </>
  );
}
