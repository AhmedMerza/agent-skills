---
name: ai-seo
description: "Check whether search engines and AI assistants (Google, ChatGPT, Claude, Perplexity) can read, trust and recommend a public website, then fix the causes. Use on your own initiative before a public site or a new type of public page goes live; after changing server rendering, crawler detection, robots.txt, sitemaps, structured data (JSON-LD) or llms.txt; and whenever the user mentions SEO, AI SEO, GEO, AEO, AI search, or not showing up in Google or ChatGPT, or runs /ai-seo. Measures what crawlers really receive with a bundled script, checks company facts and unbranded searches, and separates on-site fixes from outside mentions. Not for admin panels, apps behind a login, or ordinary copy edits. Restraint-gated: 'the site is fine, the gap is outside mentions' is a normal result."
---

# /ai-seo: Can search and AI find, read and recommend this site?

AI search is mostly ordinary SEO. An assistant splits a question into several searches, reads a few pages and names whoever those pages support. So there are three questions, in this order: **can it read the site, does the site answer the question, does anyone else vouch for it?** Most effort goes into the first two because they are code. The third is often the real gap.

**Restraint gate.** Measure first. If the site passes, say so with the numbers and stop. Never add schema types, pages or files only to fill a checklist.

## 1. Measure what crawlers receive

```bash
python3 scripts/ai_seo_check.py https://www.example.com    # next to this file, read-only
```

It samples pages from every sitemap and compares a crawler with a browser. Several sites: run them side by side. Read the output with these traps in mind:

- **An empty page to `curl` is not proof of a problem.** Many apps send crawlers the full page and browsers a shell. Judge by the crawler column. The defect is a bot marked `LESS THAN GOOGLEBOT`: usually its name is missing from the app's crawler list.
- **A site not yet deployed:** run it against the local or staging address. A `noindex` on staging is normally deliberate.
- **Bot names are imitated.** A firewall that verifies bot IPs can still block the real ones; check its settings or the access logs if you can.
- **THIN, NO H1, NO CANONICAL** on one page type means a template defect. Fix the template, not the page.

## 2. Check the facts, not only the presence

- `llms.txt`, schema and visible text agree on name, country, services and prices.
- **A generated file can be hidden by an old static one.** If the live `robots.txt`, `sitemap.xml` or `llms.txt` differs from what the code builds, look for a file of that name in the public folder; the web server serves it first.
- `Organization` or `LocalBusiness` has `sameAs` with the real profiles (maps, social, directories). Read them from the settings the footer already uses; never keep a second list.
- Schema describes only what the page shows. No invented ratings or reviews.
- Each important customer question has a page that answers it in its first lines, with concrete facts (price, area, time), and related pages link to each other.
- Every language has its own URL and `hreflang`.

## 3. Check outside mentions

Search 3-5 questions a customer would ask **without the brand name** ("best <service> in <city>", "cheapest <thing> from A to B"), plus the brand name alone. Run the searches together. Record who appears and which sites are cited: directories, reviews, "best of" articles, forums, news. Those sites are the target list.

One search tool from one country is a signal, not proof. Say which tool you used, and never report it as "ChatGPT does not know you".

## 4. Fix and report

| Finding | Who |
|---|---|
| Crawler list, rendering, schema, `sameAs`, sitemap, stale files, templates | Fix now, smallest change, with a test that fails without it |
| Missing answer pages | Propose the few with real demand; no mass-generated pages |
| Directories, reviews, articles, press | List for the user, best first: accounts and public claims are theirs |

After deploy, run the script again on the live site and compare. A fix that is merged but not live is not done.

Report: one line of verdict, what was fixed, then the outside list. Name what was not checked.

## Do not sell these

- **`llms.txt`, special AI markup, chopping text into chunks:** Google's guide to AI features says they are not needed. Keep an existing `llms.txt` correct; do not promise results from it.
- **Mass press releases, paid or fake mentions, fake reviews:** they are spam, and they put the brand at risk.
- **A guaranteed ranking or citation:** nobody controls that.

Google's rules change: check the current [AI features guide](https://developers.google.com/search/docs/appearance/ai-features) before quoting it.

## Vocabulary, when a client or a video uses it

Query fan-out: one question becomes many searches. Entity stacking: the same company facts on every profile. Non-branded mentions: being named when nobody typed your name. Citation seed sites: the sites assistants quote. Semantic content network: a main page with linked detail pages. Passage optimization: a short answer that can be quoted. Semantic triple: a plain "X offers Y" fact. Third-party listicle: someone else's "best of" list. OBL: outbound link.
