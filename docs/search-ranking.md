# Archive search ranking

The popup uses the configured search mode. This policy describes **Fuzzy** mode. Exact mode uses SQLite FTS5 relevance; Regex remains a bounded recent-candidate filter. Mixed mode tries exact, regex, then fuzzy search.

## Relevance before recency

Fuzzy results use ordered criteria, not one blended relevance/date score:

1. Match tier, strongest first:
   - exact word or contiguous exact phrase;
   - all exact query words, but separated or out of order;
   - word prefixes;
   - substrings within words;
   - accepted spelling errors, including adjacent transpositions;
   - initials/acronyms;
   - other ordered-character subsequences.
2. Within a tier, fewer normalized spelling errors.
3. Query words closer together in query order. Reversed words rank below ordered matches.
4. Title/indexed-title matches before equally good body matches. Matches spanning fields have lowest field priority and never create a false exact phrase across a field boundary.
5. Most recently **copied** item first.
6. Higher item ID for a stable final tie-break.

An initials match cannot override an exact word or prefix. Older strong matches can outrank newer weak matches. Original creation date and copy count do not boost results.

## Short queries and typo tolerance

Case, diacritics, and character width are normalized for fuzzy scoring. Every query word must match.

- 1–3 characters: no spelling errors.
- 4–7 characters: at most one spelling error.
- 8+ characters: at most two spelling errors.

Prefixes/substrings are still supported. Initials need at least two query characters; other subsequences need at least three.

## Candidate retrieval and limits

Indexed exact/prefix candidates are collected across the archive first, followed by trigram candidates, with at most 500 candidates per ranking pass by default. Title hits receive more weight during indexed candidate retrieval. This lets one-/two-character prefixes find older items outside the recent window.

Exact/prefix candidates use SQLite's query-centred body excerpts, so an exact word deep in a long clipboard entry need not be in its first 5,000 characters. Trigram-only candidates deliberately avoid SQLite `snippet()` because large OR queries can make it slow and delay cancellation. Their body scoring remains bounded to the first 5,000 characters. Each scored field is bounded to 5,000 characters. If indexed candidates produce no usable match, a bounded recent-candidate fallback remains.

These are performance/recall trade-offs, not an exhaustive fuzzy scan of the entire archive. A match can still be excluded by the candidate cap, a bounded excerpt, or the fuzzy-only text limit. Original clipboard payloads are unchanged and loaded separately for preview/copy/paste.

## Verification

`ArchiveSearchRankingTests` exercises real temporary SQLite archives: exact/initials precedence, phrase/proximity, title/body priority, recency ties, short-query typos, old short-prefix hits, deep exact-body hits, and quoted FTS operators. A six-query synthetic known-item evaluation checks top hits and mean reciprocal rank (MRR@10). This is regression evidence, not a claim of universal relevance quality on private clipboard history.
