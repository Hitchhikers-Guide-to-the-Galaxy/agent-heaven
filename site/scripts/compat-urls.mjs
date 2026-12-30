import { copyFileSync, existsSync, mkdirSync, readdirSync, statSync } from 'node:fs';
import path from 'node:path';

const dist = path.resolve('dist');

function walk(dir) {
  for (const name of readdirSync(dir)) {
    const full = path.join(dir, name);
    if (statSync(full).isDirectory()) {
      walk(full);
      continue;
    }
    if (!name.endsWith('.html') || name === '404.html') {
      continue;
    }
    if (name === 'index.html') {
      continue;
    }
    const stem = full.slice(0, -'.html'.length);
    mkdirSync(stem, { recursive: true });
    const nested = path.join(stem, 'index.html');
    if (!existsSync(nested)) {
      copyFileSync(full, nested);
    }
  }
}

walk(dist);
