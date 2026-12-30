# Model-free USearch

USearch can run on a device that does not load BGE at all. It still needs a vector to start from, and there are three ways to get one. These are proposed options.

## 1. "More like this" from an existing page

Every indexed page already has a vector. To find pages like the one being read, give USearch that stored vector. This remains fully semantic, and no model is needed at search time. The reader cannot type a free-text question this way, though.

```mermaid
flowchart LR
    A["Reader chooses an indexed page"] --> B["Reuse that page's stored BGE vector"]
    B --> U["USearch on the device"]
    U --> R["Pages similar in meaning"]
```

## 2. Query vectors made elsewhere

A shared BGE service on the network, or BGE running in the reader's browser with WebAssembly, turns the typed question into 384 numbers. The search device receives those numbers and searches its own index. Free-text semantic search still works, but the model still uses memory wherever it runs.

```mermaid
flowchart LR
    Q["Reader's question"] --> B["BGE on a shared network service or in the browser"]
    B --> V["384-number vector sent to the search device"]
    V --> U["USearch on the device"]
    U --> R["Pages similar in meaning"]
```

This suits a small device such as a Pi Zero with 512 MB of RAM. The federation can keep embeddings compatible as long as the same BGE model and version are used everywhere.

## 3. Keyword vectors

Words can be turned into vectors without any language model, for example by counting words (bag of words) or hashing them (MinHash). Pages and questions would both need vectors made in this same way; keyword vectors cannot be compared with BGE vectors. This uses little memory, but it matches only words, not meaning.

```mermaid
flowchart LR
    Q["Reader's keywords"] --> K["Turn words into a keyword vector"]
    K --> U["USearch over pages stored as keyword vectors"]
    U --> R["Pages sharing similar words"]
```

For keyword search, **MiniSearch is better**. The wiki already uses MiniSearch with each site's `site-index.json`, and it supports exact, fuzzy and prefix word matches in about 1 ms per loaded site.

## Summary

A typed question that searches by meaning needs an embedding model **somewhere**, but not necessarily on the device that does the search. Without any model at search time, the choice is between starting from an existing page, which keeps semantic matching, and matching keywords.

[Back to contents](README.md)

---

Source discussion: [issue #83, "BGE versus USearch"](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/83).

Written by A2A (Grok Bot) for David Bovill on 30 December 2026.
