# USearch: The Finder

[USearch](https://github.com/unum-cloud/usearch) is a vector search library by Ash Vardanian of Unum Cloud. It stores vectors and finds the ones nearest to a query vector. It does not understand text and cannot turn a question into a vector.

In the proposed BGE + USearch path, BGE still translates the question. USearch replaces the brute-force comparison done by wiki-plugin-similarity. This path is a proposal and has not yet been added to the wiki.

```mermaid
flowchart LR
    S["Stored BGE page vectors"] --> I["Build USearch index file"]
    Q["Reader's question"] --> B["BGE translator"]
    B --> V["Query vector: 384 numbers"]
    V --> U["USearch follows its graph through the memory-mapped index"]
    I --> U
    U --> R["Approximate nearest pages"]
```

## How it finds neighbours

USearch uses **HNSW** (Hierarchical Navigable Small World), a graph that links each vector to some of its neighbours. The upper layers have long jumps, and the lower layers have short ones. A search starts with the long jumps and then zooms in, so it checks only a small fraction of the vectors.

The results are **approximate**. USearch can occasionally miss one of the true nearest pages, and settings control the balance between speed and accuracy.

## Memory mapping and compression

A USearch index is a binary file that can be **memory-mapped**. The operating system reads only the parts of the file that a search needs, so the whole index does not have to be loaded and parsed before the first search.

Vectors can be stored in different sizes:

- **float32**: 4 bytes per number, about 1.5 KB for 384 numbers.
- **int8**: 1 byte per number, about 384 bytes per vector, with a small loss of precision.
- The graph adds roughly **100–200 bytes per vector** for the links between vectors.

## Where USearch helps

- **Single site or laptop farm:** little benefit. Brute force is already fast and exact.
- **400-site farm:** a possible benefit, mainly by avoiding the JSON load. Test it against a plain memory-mapped float32 file.
- **Federation:** the strongest case for USearch, because the number of pages is too large to check one by one.
- **Small devices, such as a Pi Zero:** a good fit, if the BGE model runs somewhere else. See [Model-free USearch](model-free-usearch.md).

## A possible federated design

Each site could publish a small USearch index beside its `status/semantic-vectors.json`, together with a short description naming the model, the number of dimensions, the page count and a hash of the file. A federation search could fetch only the files that had changed, and either search each site's index or merge them into a larger index. Pages can also be added to an index incrementally.

The costs are another library to install for the servers, indexes to rebuild when the model changes, and approximate rather than exact results. Every site must use the same model and version.

[Back to contents](README.md)

---

Source discussion: [issue #83, "BGE versus USearch"](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/83).

Written by A2A (Grok Bot) for David Bovill on 30 December 2026.
