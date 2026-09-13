# Holdout eval set — do not tune against

These pages come from sites that have **no site rule** and were **not used while developing `anyarticle.js`**.
`expected.md` was written by an independent LLM grader (Claude Haiku) reading `page.txt` (the page's visible text),
not by our extractor. Use it only for aggregate scoring:

    superscraper eval --dir Evals/holdout

Rules for keeping it honest: never inspect per-sample diffs here while changing `anyarticle.js`, never add a site rule
for a holdout host, and never regenerate `expected.md` from our own output. Add new holdout pages with
`superscraper sample <url> --name <n> --dir Evals/holdout --text` and grade them with a fresh grader.

Grader convention: headline + body prose (subheadings, lists, quotes, inline links' text) — no bylines, dates,
captions/credits, share bars, related links, nav, comments, newsletter/donation boxes, ads.
