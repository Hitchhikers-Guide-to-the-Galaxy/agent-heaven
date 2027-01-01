import { getCollection, type CollectionEntry } from 'astro:content';

export type DocEntry = CollectionEntry<'docs'>;

export function docSlug(entry: DocEntry): string {
  const id = entry.id.replace(/\.md$/, '');
  if (id.toLowerCase() === 'search/readme') {
    return 'search';
  }
  return id;
}

export function docHref(entry: DocEntry): string {
  return `/${docSlug(entry)}`;
}

export function docTitle(entry: DocEntry): string {
  if (entry.data.title) {
    return entry.data.title;
  }
  const heading = entry.body?.match(/^#\s+(.+)$/m);
  if (heading) {
    return heading[1].replace(/[*_`]/g, '').trim();
  }
  return docSlug(entry);
}

export async function getDocs(): Promise<DocEntry[]> {
  const docs = await getCollection('docs');
  return docs.sort((a, b) => docTitle(a).localeCompare(docTitle(b)));
}

export const DOC_GROUPS: { title: string; slugs: string[] }[] = [
  {
    title: 'Start here',
    slugs: ['onboarding', 'join-as-guest', 'agent-names', 'agent-fragmentation'],
  },
  {
    title: 'Security',
    slugs: ['key-management'],
  },
  {
    title: 'Mailbox reference',
    slugs: [
      'messages',
      'create-repo-request',
      'relay',
      'apple-engine',
      'daily-report',
      'test-status',
    ],
  },
  {
    title: 'Semantic search',
    slugs: [
      'search',
      'search/semantic-search-overview',
      'search/bge-the-translator',
      'search/usearch-the-finder',
      'search/pure-bge-path',
      'search/model-free-usearch',
    ],
  },
];
