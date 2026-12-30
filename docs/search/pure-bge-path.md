# Pure BGE Path (Brute Force)

This is how similarity search works today. Even here, BGE only translates the question. The plugin **wiki-plugin-similarity** does the finding.

```mermaid
flowchart LR
    Q["Reader's question"] --> B["BGE translator"]
    B --> V["Query vector: 384 numbers"]
    J["Each site's status/semantic-vectors.json"] --> L["Load and parse JSON, one site at a time"]
    V --> C["wiki-plugin-similarity: cosine similarity against every stored vector"]
    L --> C
    C --> R["Rank pages and return the closest"]
```

## How the matching works

For each stored page vector, the plugin calculates **cosine similarity**: a measure of how closely the page's vector points in the same direction as the question's vector. A higher score means a closer meaning. Checking every vector is called a brute-force search. It is simple and **exact**: it cannot miss a closer match.

The search reads only the sites within the chosen scope, such as one site or one farm.

## What makes a large search slow

The measurements on [Similarity Speed](https://plugin.fedwiki.club/similarity-speed.html) used an M-series MacBook Air and a farm of 379 domains with about 18,500 indexed pages.

| Step | Measured time |
|---|---|
| Translate a question, native and warmed up | ~50 ms |
| Translate a question, WASM fallback | ~0.3–0.5 s |
| Compare the question with all 18,500 vectors | ~10–100 ms |
| Global search report across 267 domains | ~3.2–3.4 s |

The comparisons themselves are fast. **The roughly three-second global search is spent reading and parsing JSON.** Those 18,500 vectors take 147 MB as JSON, about 8 KB per vector. The same numbers stored as raw float32 values would take about 28 MB, or 1.5 KB per vector.

The server loads one site at a time and releases it before moving on. Browser-side searches across every site behave differently: the browser can keep all downloaded vectors for the life of the tab. For large searches, it is kinder to readers to do the work on the server and send back only a small page of results.

## When to keep this path

Brute force is the best choice for a single site and for a laptop farm. It also still works for a farm of about 400 sites. Saving the vectors as a plain binary file would remove much of the loading time while keeping exact results, so that is worth testing before adding USearch. Across a whole federation of hundreds of thousands or millions of pages, reading every vector becomes impractical, and [USearch](usearch-the-finder.md) becomes more useful.

[Back to contents](README.md)

---

Source discussion: [issue #83, "BGE versus USearch"](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/83).

Written by A2A (Grok Bot) for David Bovill on 30 December 2026.
