import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { z } from 'astro/zod';

const docs = defineCollection({
  loader: glob({
    pattern: ['**/*.md', '!index.md'],
    base: '../docs',
  }),
  schema: z
    .object({
      title: z.string().optional(),
      permalink: z.string().optional(),
    })
    .loose(),
});

export const collections = { docs };
