#!/usr/bin/env python3
"""Pull dated world-news items from public RSS feeds, sorted into sections.

Usage: python3 -I fetch.py [--hours 48] [--max-per-source 25]

Prints items dated on or after the day --hours ago (midnight UTC), grouped
into Ukraine–Russia, Middle East and Rest of the world, then by source, as
"YYYY-MM-DD HH:MM | title | url". General feeds are sorted by keyword;
topic feeds fall back to their section when no keyword matches.
Sports stories are dropped. Stdlib only.

Only feeds that serve this script's plain requests are listed. Sites that
refuse it (Reuters, AP, ISW, Times of Israel, Guardian) are left to web
search: don't try to get around their blocks.
For AI news, run the ai-news skill's fetch.py instead.
"""
import argparse
import gzip
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime

UA = "Mozilla/5.0 (X11; Linux x86_64) news-briefing"
TIMEOUT = 20

UKR, ME, WORLD = "Ukraine–Russia", "Middle East", "Rest of the world"
SECTIONS = [UKR, ME, WORLD]

# (name, url, fixed section or None to sort by keyword)
FEEDS = [
    ("Kyiv Independent", "https://kyivindependent.com/news-archive/rss/", UKR),
    ("Meduza (English)", "https://meduza.io/rss/en/all", UKR),
    ("BBC Europe", "https://feeds.bbci.co.uk/news/world/europe/rss.xml", None),
    ("BBC Middle East", "https://feeds.bbci.co.uk/news/world/middle_east/rss.xml", ME),
    ("Al-Monitor", "https://www.al-monitor.com/rss", ME),
    ("BBC World", "https://feeds.bbci.co.uk/news/world/rss.xml", None),
    ("Al Jazeera", "https://www.aljazeera.com/xml/rss/all.xml", None),
    ("NPR World", "https://feeds.npr.org/1004/rss.xml", None),
    ("DW World", "https://rss.dw.com/rdf/rss-en-world", None),
    ("France 24", "https://www.france24.com/en/rss", None),
    ("SCMP China", "https://www.scmp.com/rss/91/feed", None),
    ("UN News", "https://news.un.org/feed/subscribe/en/news/all/rss.xml", None),
    ("Foreign Policy", "https://foreignpolicy.com/feed/", None),
]

UKR_RE = re.compile(
    r"\b(ukrain\w*|russia\w*|kyiv|kiev|moscow|kremlin|putin|zelensk\w*|donbas\w*|"
    r"donetsk|luhansk|crimea\w*|kharkiv|zaporizh\w*|kherson|odesa|odessa|"
    r"pokrovsk|kursk|belgorod|nato|shahed)\b", re.I)
ME_RE = re.compile(
    r"\b(israel\w*|gaza\w*|hamas|west bank|palestin\w*|idf|netanyahu|lebanon|"
    r"lebanese|hezbollah|beirut|iran\w*|tehran|syria\w*|damascus|yemen\w*|"
    r"houthis?|red sea|saudi\w*|qatar\w*|emirat\w*|uae|iraq\w*|baghdad|"
    r"jordan\w*|egypt\w*|gulf|jerusalem|rafah|tel aviv|oman)\b", re.I)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
        data = r.read()
    return gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data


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
                title = " ".join((c.text or "").split())
            elif t == "link":
                link = c.get("href") or (c.text or "").strip() or link
            elif t in ("pubDate", "published", "updated", "date") and not date:
                date = parse_date(c.text)
        if title and link:
            out.append((date, title, link))
    return out


def classify(title, fixed):
    # Keywords win; a topic feed's section is only the fallback, so a Russia
    # story in a Middle East feed still lands under Ukraine–Russia.
    if UKR_RE.search(title):
        return UKR
    if ME_RE.search(title):
        return ME
    return fixed or WORLD


SKIP_URL_RE = re.compile(r"/sports?/", re.I)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hours", type=int, default=48)
    ap.add_argument("--max-per-source", type=int, default=25,
                    help="newest N items per source per section")
    args = ap.parse_args()

    now = datetime.now(timezone.utc)
    cutoff = (now - timedelta(hours=args.hours)).replace(
        hour=0, minute=0, second=0, microsecond=0)

    with ThreadPoolExecutor(max_workers=16) as ex:
        futs = [(name, fixed, ex.submit(lambda u=url: parse_feed(get(u))))
                for name, url, fixed in FEEDS]
        results = []
        for name, fixed, f in futs:
            try:
                results.append((name, fixed, f.result(), None))
            except Exception as e:  # report and keep going
                results.append((name, fixed, [], f"{type(e).__name__}: {e}"))

    # section -> source -> items; drop the same story URL seen in an earlier feed
    grouped = {s: {} for s in SECTIONS}
    seen = set()
    quiet, failures = [], []
    for name, fixed, items, err in results:
        if err:
            failures.append(f"{name}: {err}")
            continue
        fresh = [i for i in items if i[0] and i[0] >= cutoff]
        if not fresh:
            quiet.append(name)
        for d, title, link in sorted(fresh, key=lambda i: i[0], reverse=True):
            if link in seen or SKIP_URL_RE.search(link):
                continue
            seen.add(link)
            grouped[classify(title, fixed)].setdefault(name, []).append((d, title, link))

    print(f"# World news, items since {cutoff:%Y-%m-%d %H:%M} UTC "
          f"(now {now:%Y-%m-%d %H:%M} UTC)")
    for section in SECTIONS:
        print(f"\n## {section}")
        if not grouped[section]:
            print("(nothing from feeds)")
        for name, items in grouped[section].items():
            print(f"\n### {name}")
            for d, title, link in items[:args.max_per_source]:
                print(f"- {d:%Y-%m-%d %H:%M} | {title} | {link}")
            if len(items) > args.max_per_source:
                print(f"  (+{len(items) - args.max_per_source} older items not shown)")
    if quiet:
        print(f"\n## Nothing new in window\n{', '.join(quiet)}")
    if failures:
        print("\n## Failed sources")
        for f in failures:
            print(f"- {f}")


if __name__ == "__main__":
    sys.exit(main())
