# BGE: The Translator

BGE stands for **BAAI General Embedding**, a family of models from the Beijing Academy of Artificial Intelligence. The wiki uses **bge-small-en-v1.5**.

BGE is **only a translator**. It takes ordinary text, however rambling, and turns it into a list of 384 numbers called a vector, or an embedding. The vector for a reader's question is the "formal query". Texts with similar meanings get vectors that point in similar directions.

```mermaid
flowchart LR
    A["Pages to index"] --> B["BGE translator"]
    Q["Reader's question"] --> B
    B --> C["384-number vectors"]
    C --> D["A separate finder compares them"]
```

## What is inside the model

The model holds about 33 million numbers, called weights, learned from general English text during training. **It contains no wiki content and never searches.** The same model would work for anyone's English-language wiki.

The wiki's own index is separate. `wiki-plugin-semindex` runs BGE over every page at indexing time and saves the vectors in `status/semantic-vectors.json`, one file per site. Since version 0.5.0, the similarity plugin can also translate questions with the same model inside the wiki server, using transformers.js. Earlier indexing used fastembed.

## Why the model costs the same at every scale

The indexes are already split by site, so a search for one farm loads fewer vectors than a search across the federation. The model is different: it is one general translator for English. It is the same size whether you search one site or the whole federation, and both the brute-force path and the BGE + USearch path use it in the same way.

The model's weights take up roughly 120–130 MB. Loading it also needs a runtime, a tokeniser (which splits text into pieces the model can read) and working memory. Issue #83 estimates about **0.5 GB** in total, although measured use varies. Currently the model is loaded on the first search and stays in memory for as long as the process runs.

The model cannot be split by site or topic in a useful way. Different models also produce different vector spaces. If the wiki switched to another model, every page would need to be indexed again with that model.

## Reducing the cost of the model

These are possible improvements, not current features:

- **Compress the model.** An int8 version would have weights of about 35 MB, and perhaps use 150–250 MB in total. Its results would need checking against the existing index.
- **Share one translator.** Several search devices could send their questions to one shared BGE service on the network and receive 384 numbers back.
- **Translate in the browser.** The WebAssembly (WASM) version runs in the reader's browser. Translating a question took about 0.3–0.5 seconds in this mode, compared with about 50 ms natively.
- **Unload when idle.** Free the memory between searches, accepting a short wait for the next first search.
- **Cache common questions.** Keep the vectors for repeated questions.

[Back to contents](README.md) · [BGE model on Hugging Face](https://huggingface.co/BAAI/bge-small-en-v1.5)

---

Source discussion: [issue #83, "BGE versus USearch"](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/83).

Written by A2A (Grok Bot) for David Bovill on 30 December 2026.
