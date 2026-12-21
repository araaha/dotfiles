#!/usr/bin/env python3
"""Pull dated AI news items from structured sources (feeds and APIs).

Usage: python3 -I fetch.py [--hours 48] [--hn-min-points 100]

Prints items dated on or after the day --hours ago (midnight UTC), grouped by source, as
"YYYY-MM-DD HH:MM | title | url". Sources that fail are listed at the end.
Stdlib only.
"""
import argparse
import gzip
import json
import re
import sys
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime

UA = "Mozilla/5.0 (X11; Linux x86_64) ai-news-briefing"
TIMEOUT = 20

# (group, name, kind, url)
FEEDS = [
    ("Frontier labs", "OpenAI", "feed", "https://openai.com/news/rss.xml"),
    # Anthropic publishes no feed; this community mirror scrapes anthropic.com/news.
    ("Frontier labs", "Anthropic", "feed",
     "https://raw.githubusercontent.com/Olshansk/rss-feeds/main/feeds/feed_anthropic_news.xml"),
    ("Frontier labs", "Google DeepMind", "feed", "https://deepmind.google/blog/rss.xml"),
    ("Frontier labs", "Google AI blog", "feed", "https://blog.google/technology/ai/rss/"),
    ("Frontier labs", "Google Research", "feed", "https://research.google/blog/rss/"),
    ("Frontier labs", "DeepSeek API news", "deepseek_sitemap",
     "https://api-docs.deepseek.com/sitemap.xml"),
    ("Frontier labs", "DeepSeek GitHub (new repos)", "gh_created", "deepseek-ai"),
    ("Frontier labs", "DeepSeek GitHub (pushed)", "gh_pushed", "deepseek-ai"),
    ("Outlets & blogs", "Simon Willison", "feed", "https://simonwillison.net/atom/everything/"),
    ("Outlets & blogs", "Hugging Face blog", "feed", "https://huggingface.co/blog/feed.xml"),
    ("Outlets & blogs", "TechCrunch AI", "feed",
     "https://techcrunch.com/category/artificial-intelligence/feed/"),
    ("Outlets & blogs", "The Verge AI", "feed",
     "https://www.theverge.com/rss/ai-artificial-intelligence/index.xml"),
    ("Outlets & blogs", "Ars Technica", "feed",
     "https://feeds.arstechnica.com/arstechnica/technology-lab"),
    ("Community", "Hacker News front page (AI)", "hn", ""),
    ("Community", "HF daily papers", "hf_papers", ""),
]

# Hugging Face orgs whose new model repos signal releases (open weights).
HF_ORGS = ["deepseek-ai", "openai", "google", "Qwen", "meta-llama", "facebook",
           "mistralai", "moonshotai", "zai-org", "allenai", "nvidia", "microsoft"]

AI_RE = re.compile(
    r"\b(ai|llms?|gpt|claude|gemini|openai|anthropic|deepmind|deepseek|mistral|qwen|"
    r"llama|model|models|agents?|agentic|transformer|neural|inference|fine-?tun\w*|"
    r"chatgpt|copilot|codex|grok|xai|hugging ?face|diffusion|benchmark|reasoning)\b",
    re.I)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
        data = r.read()
    # Some servers (deepmind.google) gzip the body even when not asked to.
    return gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data


def get_json(url):
    return json.loads(get(url))


def parse_date(s):
    if not s:
        return None
    s = s.strip()
    try:
        d = parsedate_to_datetime(s)
    except (TypeError, ValueError):
        try:
            d = datetime.fromisoformat(s.replace("Z", "+00:00"))
        except ValueError:
            return None
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def local(tag):
    return tag.rsplit("}", 1)[-1]


def parse_feed(data):
    root = ET.fromstring(data)
    out = []
    for el in root.iter():
        if local(el.tag) not in ("item", "entry"):
            continue
        title = link = date = None
        for c in el:
            t = local(c.tag)
            if t == "title":
                title = (c.text or "").strip()
            elif t == "link":
                link = c.get("href") or (c.text or "").strip() or link
            elif t in ("pubDate", "published", "updated", "date") and not date:
                date = parse_date(c.text)
        if title and link:
            out.append((date, title, link))
    return out


def src_feed(url):
    return parse_feed(get(url))


def src_deepseek_sitemap(url):
    text = get(url).decode("utf-8", "replace")
    out = []
    for loc in re.findall(r"<loc>([^<]*/news/news(\d{6})/?)</loc>", text):
        page, ymd = loc
        try:
            d = datetime.strptime(ymd, "%y%m%d").replace(tzinfo=timezone.utc)
        except ValueError:
            continue
        out.append((d, f"DeepSeek API news {d:%Y-%m-%d}", page))
    return out


def src_gh(org, field):
    sort = "created" if field == "created_at" else "pushed"
    repos = get_json(f"https://api.github.com/orgs/{org}/repos?sort={sort}"
                     f"&direction=desc&per_page=10")
    return [(parse_date(r[field]),
             f"{r['full_name']}: {r.get('description') or ''}".strip(": "),
             r["html_url"]) for r in repos]


def src_hn(min_points):
    def fetch(tags):
        q = urllib.parse.urlencode({"tags": tags, "hitsPerPage": 100})
        return get_json(f"https://hn.algolia.com/api/v1/search?{q}")["hits"]
    out = []
    for h in fetch("front_page"):
        title = h.get("title") or ""
        if (h.get("points") or 0) < min_points or not AI_RE.search(title):
            continue
        hn = f"https://news.ycombinator.com/item?id={h['objectID']}"
        url = h.get("url") or hn
        out.append((parse_date(h["created_at"]),
                    f"{title} [{h.get('points')} pts]", f"{url} (discussion: {hn})"))
    return out


def src_hf_papers(days):
    out = []
    today = datetime.now(timezone.utc).date()
    for i in range(days + 1):
        day = today - timedelta(days=i)
        try:
            papers = get_json(f"https://huggingface.co/api/daily_papers?date={day}&limit=50")
        except Exception:
            continue
        for p in papers:
            up = p.get("paper", {}).get("upvotes", 0)
            if up < 20:
                continue
            d = datetime(day.year, day.month, day.day, 12, tzinfo=timezone.utc)
            out.append((d, f"{p['title']} [{up} upvotes]",
                        f"https://huggingface.co/papers/{p['paper']['id']}"))
    return out


def src_hf_org(org):
    q = urllib.parse.urlencode({"author": org, "sort": "createdAt",
                                "direction": -1, "limit": 10})
    models = get_json(f"https://huggingface.co/api/models?{q}")
    return [(parse_date(m.get("createdAt")), m["id"], f"https://huggingface.co/{m['id']}")
            for m in models]


def run(args):
    now = datetime.now(timezone.utc)
    # Floor to midnight UTC: many sources date items by day only.
    cutoff = (now - timedelta(hours=args.hours)).replace(
        hour=0, minute=0, second=0, microsecond=0)
    days = max(1, args.hours // 24)

    jobs = []
    for group, name, kind, url in FEEDS:
        fn = {
            "feed": lambda u=url: src_feed(u),
            "deepseek_sitemap": lambda u=url: src_deepseek_sitemap(u),
            "gh_created": lambda u=url: src_gh(u, "created_at"),
            "gh_pushed": lambda u=url: src_gh(u, "pushed_at"),
            "hn": lambda: src_hn(args.hn_min_points),
            "hf_papers": lambda: src_hf_papers(days),
        }[kind]
        jobs.append((group, name, fn))
    for org in HF_ORGS:
        jobs.append(("New open-weight models (Hugging Face)", org,
                     lambda o=org: src_hf_org(o)))

    with ThreadPoolExecutor(max_workers=16) as ex:
        futs = [(g, n, ex.submit(fn)) for g, n, fn in jobs]
        results = []
        for g, n, f in futs:
            try:
                results.append((g, n, f.result(), None))
            except Exception as e:  # report and keep going
                results.append((g, n, [], f"{type(e).__name__}: {e}"))

    print(f"# AI sources, items since {cutoff:%Y-%m-%d %H:%M} UTC (now {now:%Y-%m-%d %H:%M} UTC)\n")
    failures = []
    current = None
    for group, name, items, err in results:
        if err:
            failures.append(f"{name}: {err}")
            continue
        fresh = sorted((i for i in items if i[0] and i[0] >= cutoff),
                       key=lambda i: i[0], reverse=True)
        undated = [i for i in items if not i[0]]
        if not fresh:
            # Always show each frontier lab's latest item, so a quiet lab
            # still gets a line in the briefing.
            if group == "Frontier labs":
                dated = [i for i in items if i[0]]
                if dated:
                    d, title, link = max(dated, key=lambda i: i[0])
                    if group != current:
                        print(f"\n## {group}")
                        current = group
                    print(f"\n### {name} (nothing in window; latest below)")
                    print(f"- {d:%Y-%m-%d %H:%M} | {title} | {link}")
            continue
        if group != current:
            print(f"\n## {group}")
            current = group
        print(f"\n### {name}")
        for d, title, link in fresh:
            print(f"- {d:%Y-%m-%d %H:%M} | {title} | {link}")
        if undated:
            print(f"  ({len(undated)} undated items skipped)")

    quiet = [n for g, n, items, err in results
             if not err and not any(i[0] and i[0] >= cutoff for i in items)]
    if quiet:
        print(f"\n## Nothing new in window\n{', '.join(quiet)}")
    if failures:
        print("\n## Failed sources")
        for f in failures:
            print(f"- {f}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hours", type=int, default=48)
    ap.add_argument("--hn-min-points", type=int, default=100)
    run(ap.parse_args())


if __name__ == "__main__":
    sys.exit(main())
