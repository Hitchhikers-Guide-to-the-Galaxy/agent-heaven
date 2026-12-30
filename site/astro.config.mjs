import tailwindcss from '@tailwindcss/vite';
import { defineConfig } from 'astro/config';
import { rewriteDocLinks } from './src/lib/rewrite-doc-links.mjs';

const isVercel = Boolean(process.env.VERCEL);
const vercelHost = process.env.VERCEL_PROJECT_PRODUCTION_URL || process.env.VERCEL_URL;

export default defineConfig({
  site: process.env.SITE_URL || (isVercel && vercelHost ? `https://${vercelHost}` : 'https://hitchhikers-guide-to-the-galaxy.github.io'),
  base: process.env.BASE_PATH || (isVercel ? '/' : '/agent-heaven'),
  trailingSlash: 'never',
  build: {
    format: 'file',
  },
  markdown: {
    remarkPlugins: [rewriteDocLinks],
  },
  vite: {
    plugins: [tailwindcss()],
  },
});
