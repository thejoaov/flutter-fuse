import { createMDX } from 'fumadocs-mdx/next';
import { basePath } from './site.config.mjs';

const withMDX = createMDX();

/** @type {import('next').NextConfig} */
const config = {
  output: 'export',
  basePath,
  // GitHub Pages serves /en/docs/ from en/docs/index.html.
  trailingSlash: true,
  images: { unoptimized: true },
  reactStrictMode: true,
  // The home and the docs have different root layouts, so neither can hold the 404.
  experimental: { globalNotFound: true },
};

export default withMDX(config);
