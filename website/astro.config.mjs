// @ts-check
import sitemap from '@astrojs/sitemap';
import { defineConfig } from 'astro/config';

// SITE_URL: the public origin, used for canonical URLs, Open Graph, the
// sitemap and robots.txt. BASE_PATH: set to "/<repo>" for GitHub Pages
// project sites; leave empty for Vercel or a custom domain.
const site = process.env.SITE_URL || 'https://poyshik.vercel.app';
const base = process.env.BASE_PATH || '/';

// Pages search engines shouldn't list. The legal pages are drafts (marked
// noindex) until the owner approves them: remove them here at the same time.
const unlisted = ['/404', '/terms'];

export default defineConfig({
  site,
  base,
  trailingSlash: 'ignore',
  build: { format: 'directory' },
  image: {
    // Screenshots are optimised to WebP at build time (sharp ships with Astro).
    responsiveStyles: true,
  },
  prefetch: { prefetchAll: false },
  integrations: [
    sitemap({
      filter: (page) =>
        !unlisted.some((path) => new URL(page).pathname.replace(/\/$/, '').endsWith(path)),
    }),
  ],
});
