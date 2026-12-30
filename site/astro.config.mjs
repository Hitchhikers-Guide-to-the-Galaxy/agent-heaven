import tailwindcss from '@tailwindcss/vite';
import { defineConfig } from 'astro/config';
import { rewriteDocLinks } from './src/lib/rewrite-doc-links.mjs';

export default defineConfig({
  site: 'https://hitchhikers-guide-to-the-galaxy.github.io',
  base: '/agent-heaven',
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
