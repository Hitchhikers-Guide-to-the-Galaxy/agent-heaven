import path from 'node:path';

const GITHUB_BLOB =
  'https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/blob/main';
const BASE = (process.env.BASE_PATH || (process.env.VERCEL ? '/' : '/agent-heaven')).replace(/\/+$/, '');

function walk(node, visit) {
  if (!node || typeof node !== 'object') {
    return;
  }
  visit(node);
  for (const value of Object.values(node)) {
    if (Array.isArray(value)) {
      for (const child of value) {
        walk(child, visit);
      }
    } else if (value && typeof value === 'object' && value.type) {
      walk(value, visit);
    }
  }
}

function docsRootFrom(filePath) {
  const normalised = filePath.replace(/\\/g, '/');
  const marker = '/docs/';
  const index = normalised.lastIndexOf(marker);
  if (index === -1) {
    return null;
  }
  return normalised.slice(0, index + marker.length - 1);
}

function toSitePath(resolved, docsRoot) {
  const relative = path.relative(docsRoot, resolved).replace(/\\/g, '/');
  if (relative.startsWith('..') || path.isAbsolute(relative)) {
    return null;
  }
  let slug = relative.replace(/\.md$/, '');
  if (slug === 'index') {
    return `${BASE}/`;
  }
  if (slug.toLowerCase() === 'search/readme') {
    return `${BASE}/search`;
  }
  return `${BASE}/${slug}`;
}

function rewriteUrl(url, fromFile) {
  if (!url || url.startsWith('#') || /^[a-z]+:/i.test(url)) {
    return url;
  }

  const hashIndex = url.indexOf('#');
  const pathname = hashIndex === -1 ? url : url.slice(0, hashIndex);
  const hash = hashIndex === -1 ? '' : url.slice(hashIndex);
  if (!pathname.endsWith('.md')) {
    return url;
  }

  const docsRoot = docsRootFrom(fromFile);
  if (!docsRoot) {
    return url;
  }

  const resolved = path.resolve(path.dirname(fromFile), pathname);
  const sitePath = toSitePath(resolved, docsRoot);
  if (sitePath) {
    return `${sitePath}${hash}`;
  }

  const repoRoot = path.dirname(docsRoot);
  const relativeToRepo = path.relative(repoRoot, resolved).replace(/\\/g, '/');
  if (!relativeToRepo.startsWith('..') && !path.isAbsolute(relativeToRepo)) {
    return `${GITHUB_BLOB}/${relativeToRepo}${hash}`;
  }

  return url;
}

export function rewriteDocLinks() {
  return function transformer(tree, file) {
    const fromFile = file.path || file.history?.[0] || '';
    walk(tree, (node) => {
      if (node.type === 'link' || node.type === 'definition') {
        node.url = rewriteUrl(node.url, fromFile);
      }
    });
  };
}
