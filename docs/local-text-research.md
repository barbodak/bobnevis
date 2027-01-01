# Small local text models for Bobnevis

29 December 2026 · Research for the Rust desktop · Persian, English and mixed speech

**Start with [Bina](https://huggingface.co/SamModelLab/bina-embed-fa-12m) at 13.57 MB and the words Bobnevis already has.** The most useful shared capability is recognizing that two passages concern the same subject. Use that to find the right minute of a recording, reuse a tag, group related sheets and choose a distinctive phrase for a title. Keep exact matches for names, numbers and code. A second model should solve a specific failure.

The 50 MB target is for **new text assets combined**, with up to 100 MB for an exceptional result. Counts below use decimal MB. They include the selected weights and tokenizer where separate. Small config files, native executable growth, runtime memory and each user's index are separate. See the [file inventory](#file-inventory) for reproducible totals. No inference was run. All scores are publisher reports. None establishes title quality on noisy Bobnevis recordings.

## What to build with the budget

| If the goal is… | Candidate | Asset total | Reason to choose it |
|---|---|---:|---|
| A better default for both languages | Phrase scoring, exact search, Bina | **13.57 MB** | One small CPU model supports several features. No language switch inside a sentence. |
| Finding passages by words and concepts | Bina + [Shimmer](https://huggingface.co/minishlab/shimmer-multilingual) | **47.15 MB** | Shimmer has direct Persian and English retrieval results. Add only if it finds relevant passages missed by exact + dense search. |
| Cleaner Persian names and noun phrases | [Rishe merged-compact](https://huggingface.co/MahdiAlikhah/rishe-models) + rules for English | **47.26 MB** | Prioritize phrase boundaries and named mentions over semantic matching. Little room for runtime growth. |
| Both bilingual matching and Persian phrase structure | Bina + Rishe merged-compact | **60.83 MB** | My first exception to investigate if awkward Persian titles are the main failure. Keep only if the suggestions visibly improve. |
| Finding English passages from Persian and vice versa | [Blink multilingual INT8](https://huggingface.co/minishlab/blink-multilingual-64M-int8) **in place of** Bina | **75.65 MB** | Strongest specific reason to replace Bina is cross-language alignment. The evidence below comes from paired sentences. |
| Fluent English title experiments | Bina + [Titler v2](https://huggingface.co/Cyronius/titler) | **17.67 MB** | An English-only generator that fits. Mixed and Persian sheets still need extraction. |

**I would stay at 13.57 MB today.** The 47.15 MB pair leaves only 2.85 MB if 50 MB is an installed-size limit. The models have different tokenizers. Their scores and indexes also differ. There is no published result for the combination that would justify shipping both immediately.

## What a user would notice

Imagine a Persian lecture with an English slide about database isolation. The professor gives an example of two transactions overwriting each other, mentions *lost update* only once and returns to the example 40 minutes later.

- **Title.** Offer the complete term from the lecture in its original script, even if it occurs only once. An explicit date or manual title stays until the user accepts a suggestion.
- **Tags.** A student who already files lectures under `cs/databases` should see that tag first when the passage resembles earlier accepted examples. Someone with an empty library should get a few concrete terms found in the sheet.
- **Search.** A query like “overwritten changes” can lead to the relevant passage. Keep literal *lost update* hits easy to find. Show the excerpt and jump to the corresponding audio when a timing anchor survives editing.
- **Long recordings.** Offer a short list of chapter labels with timestamps and a “related passage” link to the later example. Reuse the same passage vectors for both.
- **Selected text.** “Find other explanations of this” is a better fit for these small models than free-form Q&A. A short recap can present two or three distinct source sentences, each playable.

These examples illustrate the proposed design. In particular, a Persian query finding an English-only passage is harder than recognizing an English technical term repeated in a Persian sentence.

## Approaches, before filtering for Persian

| Approach | What it buys | What transfers to Persian |
|---|---|---|
| Statistical and graph-based phrase extraction | [YAKE](https://github.com/INESCTEC/yake) uses local evidence. Graph methods reward terms connected to other important terms. Useful on a first sheet with no history. | [Perke](https://github.com/alirezatheh/perke) is a Persian precedent. Use Persian stop words, phrase boundaries, section coverage and timing. Capitalization helps only the English portion. |
| Library-based ranking | Score rare phrases against other sheets. Predict tags by similarity to previously tagged passages. No global tag ontology or training service. | Honor slash paths, normalize spelling only for comparison, preserve approved labels and avoid returning both a parent and its child without reason. |
| Dense embeddings | Map passages and short candidate phrases to vectors, then compare their directions. [KeyBERT](https://github.com/MaartenGr/KeyBERT) illustrates phrase ranking and [diversity selection](https://github.com/MaartenGr/KeyBERT/blob/master/keybert/_mmr.py). | Bina gives both scripts a shared space. [Noql](https://huggingface.co/shekar-ai/Noql) is the alternative when word context in Persian matters. A vector cannot write a new title. |
| Sparse retrieval | [SQLite FTS5](https://www.sqlite.org/fts5.html) supports BM25 ranking and substring indexing with trigrams. Shimmer learns additional token weights for a searchable index. | Preserve literal and short queries. Test Arabic/Persian letter variants, digits, glued suffixes and half-spaces. Learned token expansion alone does not establish translation ability. |
| Linguistic tagging and rules | Identify people, places, organizations and boundaries of multiword terms. A simple date or amount parser can expose useful details without generation. | Rishe detects **ezafe**, the often unwritten link joining a Persian noun to its modifier or possessor. [Parsitext](https://docs.rs/parsitext/latest/parsitext/) provides Rust helpers for amounts, scripts and phonetic matching. A mentioned person is not necessarily a speaker. |
| Topic segmentation and extractive summaries | Compare neighboring passages, propose boundaries at sustained changes and choose representative, nonredundant sentences. [ASR topic segmentation research](https://aclanthology.org/2023.emnlp-main.492/) treats speech as a separate problem. | Combine semantic shifts with pauses and existing sections. Treat missing punctuation as normal. A speaker switch alone is weak evidence of a new subject. |
| Task-specific generation or distillation | A small model trained only to produce a short title can be much smaller than an assistant. | Titler demonstrates this in English. A Persian counterpart needs Persian examples, a suitable tokenizer and evaluation on speech. A cheaper training target is selecting the best candidate span from a shortlist. |

## The evidence that changes the choice

### Bina for general use

The [Bina repository](https://huggingface.co/SamModelLab/bina-embed-fa-12m) was created December 12 and updated December 24. It uses a 48,000-token bilingual vocabulary and 256-dimensional INT8 token vectors. A vector lookup with per-row scaling, averaging and normalization are enough for CPU inference. The model was distilled using much larger teachers. The app needs neither teacher.

The most informative comparison is the same evaluation run in the Bina card. Higher is better within each column.

| Model in that evaluation | Persian tasks (16) | English NanoBEIR (13) | Persian–English Tatoeba |
|---|---:|---:|---:|
| Bina INT8 | **59.49** | 47.24 | 61.96 |
| Blink multilingual FP32 | 58.70 | **48.02** | **84.81** |

The difference is small on the first two aggregates. The **22.85-point gap** on matching translated sentence pairs is the reason to consider Blink. The [Blink INT8 card](https://huggingface.co/minishlab/blink-multilingual-64M-int8) reports results for the full-precision model. Treat the INT8 comparison on Bobnevis as open. Tatoeba does not measure code-switching, transliterated Persian or ASR errors.

Bina loses word order. It may confuse who paid whom, or a proposed change with a rejected change. Use it to find evidence. Do not infer decisions, assignees or commitments from similarity. For names, negation, versions and amounts, show the matching sentence.

### Shimmer for search

[Shimmer multilingual](https://huggingface.co/minishlab/shimmer-multilingual) appeared December 8 and was updated December 16. Documents get a sparse set of weighted tokens. A query needs only its own token lookups. The [official Rust implementation](https://github.com/MinishLab/model2vec-rs) includes sparse encoding and a local-only feature. Bobnevis would still need to store and update the index.

| Full MIRACL development set, nDCG@10 × 100 | BM25 | Blink FP32 | Shimmer |
|---|---:|---:|---:|
| Persian | 26.46 | 23.29 | **33.87** |
| English | 24.83 | 19.14 | **35.19** |

This metric rewards placing relevant passages near the top. On this test the simple lexical baseline beats dense Blink. That is a good reason to **keep exact and lexical search**. Bina's published 58.49 Persian MIRACL result uses a reduced pool of 56,405 documents. Comparing that number directly with 33.87 would be misleading. Neither test represents someone's lecture library.

### Rishe for Persian structure

[Rishe](https://github.com/MahdiAlikhah/rishe) has a Rust core with normalization, morphology and Jalali date parsing. Its optional [merged model](https://huggingface.co/MahdiAlikhah/rishe-models/tree/main/merged/merged-compact) shares one ALBERT encoder for part of speech, named entities and ezafe. The [published merged results](https://huggingface.co/MahdiAlikhah/rishe-models) include 92.68 entity F1 on mixed PEYMA/Arman and 93.34 ezafe F1 on held-out HomoRich. These measure linguistic tasks on their respective datasets. They do not measure how often a student would accept a title.

For a Persian title, keep the head noun and its linked modifiers together. Boost names that distinguish this lecture from other sheets. A person mentioned in passing should not dominate the title. Rust can run the ONNX pack through tract. Check the actual binary increase and graph reuse. The [project's runtime comparison](https://github.com/MahdiAlikhah/rishe/blob/main/docs/MODEL_BENCHMARKS.md) documents problems with some INT8 paths, so a hypothetical quarter-size export is excluded from the budget.

### Context and generation

- **[Noql](https://huggingface.co/shekar-ai/Noql), 53.39 MB.** A contextual Persian encoder trained with colloquial and formal paraphrases and similar-looking negatives that change the meaning. Its 52-task Persian mean is 59.03. Do not compare it with Bina's 16-task mean. Reducing the output to 128 dimensions cuts vector storage by six versus 768 and gives 58.34 on the same suite. It leaves the model file unchanged. Test this when context is the problem, especially for Persian-only reranking.
- **[Titler v2](https://huggingface.co/Cyronius/titler), 4.10 MB.** A 5.84M-parameter English title generator with a native Rust path. It reads the first 256 tokens and was designed for prompts. Feed selected passages from across a lecture. Otherwise, a long introduction can determine the title. Check generated names and numbers against the source. Its older T5 and ONNX files are separate alternatives.
- **[Simorgh 100M](https://huggingface.co/simorgh-lm/simorgh-100m), 107.66 MB Q8.** A December 22 Persian release worth watching. Its 512-token context, acknowledged factual weaknesses and lack of demonstrated transcript titling make it a weak reason to relax the ceiling. The training description includes going from a title to an opening paragraph, the reverse of the desired task.
- **Persian generation remains open.** I found no publicly downloadable sub-100 MB generator with convincing Persian transcript-title evidence. A worthwhile custom direction is a small bilingual span ranker trained on alternative titles judged against speech excerpts, followed by a dedicated generator only if extraction repeatedly fails. Use consented or appropriately licensed training pairs. Public [Persian keyword tasks](https://huggingface.co/datasets/MCINext/persian-nlu) and [PersianPunc](https://arxiv.org/abs/2603.05314) cover adjacent problems.

## Fit with the existing Rust app

The [Swift titler](../App/Core/AutoTitler.swift) relied on Apple's on-device generator and 50-word updates. The [Rust ranker](../rust/src/title.rs) keeps the first surface spelling but requires a two-to-six-word phrase to occur in two different punctuation- or newline-delimited spans. A useful one-off term or an unpunctuated monologue can fall back to the existing title. [Suggest title](../rust/desktop/src/main.rs) currently goes straight to rename. The [project decisions](Bobnevis-decisions.md) favor explicit suggestions, protected manual titles and a small footprint.

1. **Use edited sections as evidence.** Keep raw text, normalized search keys and source offsets separate. Preserve section IDs and surviving time anchors. Start with windows of roughly 80–150 words, split at pauses where possible, with a little overlap and a hard tokenizer limit. Recompute only changed windows after saving. Keep work off the capture and dictation paths.
2. **Rank phrases without a repetition requirement.** Generate candidate spans from across all sections. Reward support in distinct windows, rarity across the library, proximity to a topic's most representative passage and a complete phrase. Penalize greetings, filler, fragments and near-duplicates. Cap the influence of repeated ASR glitches and overlapping windows. Show two or three different suggestions with an unchanged-title option. Fall back on weak evidence.
3. **Reuse tags before inventing new ones.** Compare a passage with the closest examples under each accepted tag. Avoid letting the most common tag win by volume. Offer a few unselected labels and allow rejection. For a cold start, derive labels from source phrases. Respect the [tag parser](../rust/src/people.rs), which splits on whitespace and treats slashes as hierarchy. Preview a hyphenated label rather than silently making several tags from one phrase.
4. **Preserve exact search.** The current [library search](../rust/src/library.rs) scans folded titles and edited sections and keeps one hit per sheet. Retrieve candidate passages with literal matching and vectors independently so paraphrases have a chance. Combine ranks, boost exact identifiers and group by sheet **after** choosing the best passage. Start with a simple vector scan. Ten thousand 256-dimensional float32 vectors take 10.24 MB before metadata, separate from the model budget. Retain the current substring route for short queries if adding FTS5.
5. **Keep the model portable.** For Bina, port the [reference normalizer](https://huggingface.co/SamModelLab/bina-embed-fa-12m/blob/main/normalizer.py) to Rust and use its WordPiece tokenizer, per-row scales and zero handling. The normalizer folds Arabic letter variants and digits, removes diacritics and treats half-spaces as spaces. Glued forms still need tests. Skip zero vectors. Keep display text unchanged. The custom tensor names and scales warrant a small loader or a compatibility check with Model2Vec. Pin tokenizer and weights together. Rebuild stale vectors after model upgrades and remove entries when a sheet is deleted. Keep dictation history outside this index.

**What would justify spending more?** Compare accepted titles and tags, useful hits in the first five results and whether they open at the right moment. Separate Persian, English, mixed speech and queries in the other language. Include short notes, greetings, no punctuation, noisy names, long multi-topic lectures, numbers and negation. Compare each addition against the smaller choice on the same passages. Measure packaged size, peak memory and visible latency on an older Windows CPU as well as a Mac. This is a decision criterion for a future trial.

## File inventory

The links below pin the Hugging Face trees inspected on December 29. Dates refer to repository creation. Totals count only the listed files. Cards can round sizes, omit tokenizers or mix MB and MiB. A single oversized file suffices to rule out that particular distribution.

### Candidates under 100 MB

| Repository and revision | Created | Files counted | MB | Use or limitation |
|---|---|---|---:|---|
| [SamModelLab/bina-embed-fa-12m](https://huggingface.co/SamModelLab/bina-embed-fa-12m/tree/2373c431e9842e2ad9bb1dea2337c283f84fa5f2) | 2026-12-12 | `model_int8.safetensors` + `tokenizer.json` | 13.57 | Apache-2.0. Read the training data notes before redistribution. |
| [minishlab/shimmer-multilingual](https://huggingface.co/minishlab/shimmer-multilingual/tree/b55d696f4d6b8c6b4da8387d9c736b6426aa1aaa) | 2026-12-08 | `model.safetensors` + `tokenizer.json` | 33.58 | MIT. Sparse search. |
| [MahdiAlikhah/rishe-models](https://huggingface.co/MahdiAlikhah/rishe-models/tree/3f7afbaf1dbbbaedb1af4e76348d70301a7c026c) | 2026-10-24 | `merged/merged-compact/model.onnx` + `merged/merged-compact/tokenizer.json` | 47.26 | Apache-2.0 for this pack. |
| [Cyronius/titler](https://huggingface.co/Cyronius/titler/tree/510a70d506c0ddd12397c996e6007f45459eb746) | 2026-08-31 | `titler-v2-q4_k_m.gguf` | 4.10 | Apache-2.0. English. |
| [shekar-ai/Noql](https://huggingface.co/shekar-ai/Noql/tree/59f459b443132eb51d967e5436068a510c60281c) | 2026-09-22 | `model.safetensors` + `tokenizer.json` | 53.39 | Apache-2.0 per card. Persian context. |
| [minishlab/blink-multilingual-64M-int8](https://huggingface.co/minishlab/blink-multilingual-64M-int8/tree/6221f95907a4522e78e9e7663ec65bf86edcffa7) | 2026-11-24 | `model.safetensors` + `tokenizer.json` | 75.65 | MIT. Cross-language candidate. |
| [minishlab/blink-8M-int8](https://huggingface.co/minishlab/blink-8M-int8/tree/77b76fc18377f652b55eced0e361fe17f72ea71d) | 2026-11-24 | `model.safetensors` + `tokenizer.json` | 8.40 | MIT. English-only comparison. |
| [shekar-ai/albert-base-v2-persian-pos-tagger](https://huggingface.co/shekar-ai/albert-base-v2-persian-pos-tagger/tree/be0f7db0c318b3457c8859afa248d2aeb25a8dcd) | 2025-07-29 | `model.safetensors` + `tokenizer.json` | 47.67 | Persian part of speech only. Rishe covers more tasks at a similar size. |
| [MahdiAlikhah/rishe-models](https://huggingface.co/MahdiAlikhah/rishe-models/tree/3f7afbaf1dbbbaedb1af4e76348d70301a7c026c) | 2026-10-24 | `embeddings/rishe-embed-fa-300-v2/rishe-embed-fa-300-v2.rvec` | 41.85 | Persian Word2Vec. Word similarity, limited sentence evidence. |

### Larger releases checked

| Repository and revision | Created | Files counted | MB | Use or limitation |
|---|---|---|---:|---|
| [simorgh-lm/simorgh-100m](https://huggingface.co/simorgh-lm/simorgh-100m/tree/4927437de80dee38a8f6658a4fde7a5a63a9e2b5) | 2026-12-22 | `simorgh-100m-q8.bin` | 107.66 | Persian generator. |
| [litert-community/MediaPipe-TextSummarizer-200M](https://huggingface.co/litert-community/MediaPipe-TextSummarizer-200M/tree/e59af6de5d4753422ce706280d0371fdc223b1ba) | 2026-11-18 | `summarization_quant_200m_2modes.litertlm` | 117.59 | Short summaries and bullets. Persian quality unclear. |
| [hotchpotch/bekko-embedding-v1-a8m-GGUF](https://huggingface.co/hotchpotch/bekko-embedding-v1-a8m-GGUF/tree/4acacdea60b9393ae247a6ebf5b5707938c9755b) | 2026-08-04 | `bekko-embedding-v1-a8m-Q8_0.gguf` | 118.64 | 8M active parameters exclude the large vocabulary table. |
| [cstr/multilingual-e5-small-GGUF](https://huggingface.co/cstr/multilingual-e5-small-GGUF/tree/178420da727e544c2689e89b6648b205ad176eda) | 2026-04-15 | `multilingual-e5-small-iq4_xs.gguf` | 120.79 | Even this 4-bit variant exceeds the ceiling. |
| [Dibachain/Diba-Embed](https://huggingface.co/Dibachain/Diba-Embed/tree/9fe78de42f427081cce4a389177f9c1fea326dcf) | 2026-09-15 | `diba-embed-q4_k_m.gguf` | 396.47 | Persian-first dense embeddings. |
| [segment-any-text/sat-1l-sm](https://huggingface.co/segment-any-text/sat-1l-sm/tree/00a783439c201b20ee91ee1624dc817f1bf0e578) | 2024-06-16 | `model_optimized.onnx` | 399.19 | Sentence boundaries. Use pauses and rules first. |
| [PakdamanAli/keyword_distilbert_base_per](https://huggingface.co/PakdamanAli/keyword_distilbert_base_per/tree/8881562e9d01c6e821abeb265cc443052f57db45) | 2025-03-03 | `model.safetensors` | 538.95 | Persian keywords. |
| [MohammadJRanjbar/parsbert-persian-punctuation](https://huggingface.co/MohammadJRanjbar/parsbert-persian-punctuation/tree/59758e6d3cb196584c996765770055b999257232) | 2026-02-15 | `model.safetensors` | 649.04 | Persian punctuation. |
| [NLPclass/mt5-title-generation](https://huggingface.co/NLPclass/mt5-title-generation/tree/426b55deb7b244cf176a4cd36f1261cffe3e4e91) | 2024-07-24 | `model.safetensors` | 1,200.73 | Persian title generation. |
| [MahdiAlikhah/pira-persian-summary](https://huggingface.co/MahdiAlikhah/pira-persian-summary/tree/04f78bbe9fa3ac0c0ec4ca51be1853247b2a4f67) | 2026-10-08 | `model.safetensors` | 1,200.73 | Persian news summarization. |

Two further leads have different constraints. [Hakim-small](https://huggingface.co/MCINext/Hakim-small) has a public research description and closed weights. [nerrs](https://docs.rs/crate/nerrs/latest) offers a Rust training and inference API for Persian entity tagging. A usable pretrained model and its size would need separate verification.
