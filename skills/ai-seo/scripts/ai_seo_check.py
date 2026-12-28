#!/usr/bin/env python3
"""What do search engines and AI assistants receive from a public site? Read-only.

Usage: ai_seo_check.py https://www.example.com [--per-sitemap 3]

Fetches a small sample (4 requests at a time) and prints: robots/llms/sitemap state,
what each sampled page gives a crawler versus a browser, its schema, and which AI
bots get a thinner page than Googlebot. Takes about a minute at most.
"""
import argparse
import html
import json
import re
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

BROWSER = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36"
BOTS = ["Googlebot", "bingbot", "GPTBot", "OAI-SearchBot", "ChatGPT-User", "ClaudeBot", "Claude-User",
        "Claude-SearchBot", "PerplexityBot", "Perplexity-User", "Applebot", "meta-externalagent",
        "Amazonbot", "DuckAssistBot", "MistralAI-User"]


def bot(name):
    return f"Mozilla/5.0 (compatible; {name}/1.0)"


def get(url, agent=BROWSER):
    url = urllib.parse.quote(html.unescape(url), safe=":/?&=%#+,;@~()!*'")
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": agent}), timeout=12) as r:
            return r.status, r.read(50_000_000).decode("utf-8", "ignore"), r.geturl()
    except urllib.error.HTTPError as e:
        return e.code, "", url
    except Exception as e:  # a dead page is a finding, not a crash
        return type(e).__name__, "", url


def schema(page):
    types, same_as, bad = [], set(), 0

    def walk(node):
        if isinstance(node, dict):
            kind = node.get("@type")
            types.extend(kind if isinstance(kind, list) else [kind] if kind else [])
            links = node.get("sameAs") or []
            same_as.update([links] if isinstance(links, str) else links)
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    for block in re.findall(r"<script[^>]*ld\+json[^>]*>(.*?)</script>", page, re.S | re.I):
        try:
            walk(json.loads(block))
        except ValueError:
            bad += 1
    return sorted(set(types)), sorted(same_as), bad


def facts(page):
    text = re.sub(r"<(script|style|svg|noscript|template)\b.*?</\1>", " ", page, flags=re.S | re.I)
    title = re.search(r"<title[^>]*>(.*?)</title>", page, re.S | re.I)
    return {
        "words": len(re.sub(r"<[^>]+>", " ", text).split()),
        "h1": len(re.findall(r"<h1\b", page, re.I)),
        "title": html.unescape(title.group(1)).strip() if title else "",
        "desc": bool(re.search(r"<meta[^>]*name=[\"']description", page, re.I)),
        "canonical": bool(re.search(r"<link[^>]*rel=[\"']canonical", page, re.I)),
        "noindex": bool(re.search(r"<meta[^>]*name=[\"']robots[\"'][^>]*noindex", page, re.I)),
    }


def locs(xml):
    return [html.unescape(u.strip()) for u in re.findall(r"<loc>(.*?)</loc>", xml, re.S)]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("site")
    ap.add_argument("--per-sitemap", type=int, default=3)
    args = ap.parse_args()
    home_url = args.site if "://" in args.site else "https://" + args.site
    status, _, home_url = get(home_url)
    root = "{0.scheme}://{0.netloc}".format(urllib.parse.urlsplit(home_url))
    print(f"# {root} (home: {status})")

    _, robots, _ = get(root + "/robots.txt")
    code, llms, _ = get(root + "/llms.txt")
    print(f"robots.txt: {'yes' if robots else 'MISSING'}; llms.txt: {code} ({len(llms.split())} words, optional)")
    print("\n## robots.txt\n" + robots[:1500].strip())
    if llms:
        print("\n## llms.txt, first lines (are the facts still true?)\n" + llms[:500].strip())

    maps = re.findall(r"^\s*sitemap:\s*(\S+)", robots, re.I | re.M) or [root + "/sitemap.xml"]
    pages, seen = [home_url], set()
    print("\n## Sitemaps")
    while maps and len(seen) < 12:
        current = maps.pop(0)
        if current in seen:
            continue
        seen.add(current)
        code, xml, _ = get(current)
        found = locs(xml)
        if "<sitemapindex" in xml:
            maps += found
            continue
        print(f"{code} {len(found):>6} URLs  {current}")
        step = max(1, len(found) // args.per_sitemap)
        pages += found[::step][:args.per_sitemap]
    if maps:
        print(f"({len(maps)} more sitemaps not read)")
    pages = list({u.rstrip("/"): u for u in pages}.values())[:25]

    with ThreadPoolExecutor(4) as pool:
        as_browser = list(pool.map(get, pages))
        as_bot = list(pool.map(lambda u: get(u, bot("Googlebot")), pages))
        print("\n## Pages: words to Googlebot / to a browser without JavaScript")
        same_as, richest = set(), (0, pages[0])
        for url, person, crawler in zip(pages, as_browser, as_bot):
            f, plain = facts(crawler[1]), facts(person[1])
            types, links, bad = schema(crawler[1])
            same_as.update(links)
            gap = f["words"] - plain["words"]
            richest = max(richest, (gap, url))
            flags = [name for name, wrong in (
                ("NO H1", f["h1"] == 0), ("NO TITLE", not f["title"]), ("NO DESCRIPTION", not f["desc"]),
                ("NO CANONICAL", not f["canonical"]), ("NOINDEX", f["noindex"]), ("THIN", f["words"] < 150),
                ("BAD JSON-LD", bad), ("BOTS GET MORE THAN BROWSERS", gap > 150)) if wrong]
            print(f"{crawler[0]} {f['words']:>5}/{plain['words']:<5} {urllib.parse.unquote(url)[:110]}\n"
                  f"      {f['title'][:90]!r} schema={','.join(types) or 'NONE'} {' | '.join(flags)}")
        print("\nsameAs profiles: " + (", ".join(sorted(same_as)) or "NONE"))

        # Test every bot on the page that depends most on who is asking.
        url = richest[1]
        results = list(pool.map(lambda name: get(url, bot(name)), BOTS))
    base = facts(results[0][1])["words"]
    print(f"\n## AI bots on {urllib.parse.unquote(url)}")
    for name, (code, page, _) in zip(BOTS, results):
        words = facts(page)["words"]
        print(f"{name:<20} {code} {words:>5} words{'  <-- LESS THAN GOOGLEBOT' if words < base * 0.7 else ''}")
    print("\nBot names are imitated from this machine: a firewall that checks bot IPs may treat the real ones differently.")


if __name__ == "__main__":
    main()
