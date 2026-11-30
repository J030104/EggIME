# English dictionary data

EggIME's `Resources/English/words.tsv` is independently assembled from the macOS `/usr/share/dict/web2` word list and **wordfreq 3.1.1**, by **Robyn Speer**. It does not contain the dictionary bundled with ZingIME.

The derived frequency dictionary is distributed under **Creative Commons Attribution-ShareAlike 4.0**. Preserve this attribution, `wordfreq-NOTICE.md`, and the license when sharing or modifying the data. This data license is separate from the input method's source-code license.

- wordfreq: <https://github.com/rspeer/wordfreq>
- wordfreq data attribution and source notes: <https://github.com/rspeer/wordfreq/blob/master/NOTICE.md>
- CC BY-SA 4.0: <https://creativecommons.org/licenses/by-sa/4.0/>
- The SUBTLEX word lists are freely available data created by Marc Brysbaert and collaborators; the upstream NOTICE preserves their attribution and the other corpus sources, including Google Books Ngrams, Leeds Internet Corpus, Wikipedia, ParaCrawl and OPUS/OpenSubtitles.
- The original macOS/FreeBSD `web2` README is included verbatim as `web2-README.txt`. Its supplier states that the 1934 copyright has lapsed; EggIME preserves that source statement rather than claiming a new license over the original source list.

Transformation: take ASCII headwords from `web2`, add valid English headwords among the first 100,000 wordfreq English tokens, normalize curly apostrophes, deduplicate case-insensitively, assign integer frequency per billion using wordfreq (minimum 1), and sort by the lowercase headword. The released data has **294,130 entries**. Exact source and output SHA-256 digests appear in `Resources/English/provenance.json`.

The optional 108-entry engineering command list in `EnglishPrediction.swift` is independently curated for this application. The application implements its own lookup, ranking and learning code; the wordfreq Python runtime is only used during resource preparation and is not required to run EggIME.
