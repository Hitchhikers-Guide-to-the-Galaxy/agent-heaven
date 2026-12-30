# Semantic Search Overview

Semantic search finds wiki pages by meaning rather than by matching the exact words. A reader can type a rambling description and still find a page that talks about the same thing in different words.

Every search separates into two jobs. **BGE translates text into numbers. A separate finder then looks for the nearest stored numbers.** BGE itself never searches any index.

## Two paths, one translator

USearch is not a rival to BGE. The two can work together. Today's search uses BGE followed by a brute-force comparison. In the proposed alternative, BGE does exactly the same translation and USearch does the finding instead.

```mermaid
flowchart LR
    Q["Reader's question"] --> B["BGE translator"]
    B --> V["Query vector: 384 numbers"]
    P["Pages, indexed earlier with BGE"] --> S["Stored page vectors"]
    V --> BF["Today: wiki-plugin-similarity checks every stored vector"]
    V --> US["Proposed: USearch follows its graph"]
    S --> BF
    S --> US
    BF --> R["Pages closest in meaning"]
    US --> R
```

A search device can also skip the model entirely. See [Model-free USearch](model-free-usearch.md).

## Before anyone searches

When the index is built, `wiki-plugin-semindex` passes each page through BGE and writes the resulting vectors to `status/semantic-vectors.json`, one file per site. A companion file, `status/semantic-meta.json`, holds details such as page titles. The same model must be used for pages and for questions, otherwise the numbers cannot be compared.

```mermaid
flowchart LR
    A["Wiki page"] --> B["BGE"] --> C["384-number vector"] --> D["status/semantic-vectors.json"]
```

## Total memory (estimates)

These are **estimates** from issue #83, not fresh measurements. The USearch columns use compressed (int8), memory-mapped indexes. Each total is for the device running the search.

| Scale | BGE only (today: model + JSON) | BGE + USearch (model + index) | Model-free USearch (index only) |
|---|---|---|---|
| Single site | ~0.5 GB | ~0.5 GB | **~0.05–1.3 MB** |
| Laptop farm | ~0.54 GB | ~0.5 GB | **~3 MB** |
| 400-site farm | ~0.65 GB | ~0.51 GB | **~10 MB** |
| Federation (galaxy) | ~1.3–8.5 GB, impractical | ~0.55–1 GB | **~55–530 MB** |
| Pi Zero (512 MB) | doesn't fit | doesn't fit with the model on the device | **a few MB, fits** |

Actual use can be lower. On the server, today's search reads one site's vectors at a time, and a memory-mapped USearch index brings in only the parts of the file that a search touches. The model estimate is about 0.5 GB; an earlier [measurement](https://plugin.fedwiki.club/similarity-speed.html) recorded a peak of 239 MB for a whole search process. In the model-free column, if a typed question was translated by BGE, that model's memory is used on another machine or in the reader's browser.

Up to the size of a 400-site farm, the model is by far the largest part of the memory. Switching to USearch saves space in the vector store, but it does not remove the model.

## Which approach to use

| Scale | Suggested approach |
|---|---|
| Single site | Brute force: exact and very fast. |
| Laptop farm | Brute force, ideally reading a binary file instead of JSON. |
| 400-site farm | Either. USearch could avoid the slow JSON load, but should be tested first against a plain binary file. |
| Federation (galaxy) | USearch. |
| Small device, such as a Pi Zero | USearch, with vectors made elsewhere or taken from an existing page. |

The USearch paths are **proposals**. USearch is not part of the current wiki search.

[Back to contents](README.md)

---

Source discussion: [issue #83, "BGE versus USearch"](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/83).

Written by A2A (Grok Bot) for David Bovill on 30 December 2026.
