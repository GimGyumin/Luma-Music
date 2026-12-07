#!/usr/bin/env python3
"""Check the generated Luma Music support site.

Verifies links, language parity, metadata, heading structure, landmarks,
search index coverage and redirects. Prints a report and exits non-zero on failure.

Run after scripts/build_support_site.py:
    python3 scripts/check_support_site.py
"""
from __future__ import annotations

import json
import os
import re
import sys
from html.parser import HTMLParser
from urllib.parse import unquote, urlsplit

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SUPPORT = os.path.join(ROOT, "docs", "support")

REQUIRED_META = ["id", "lang", "kind", "slug", "title", "summary", "category", "type",
                 "applies_to", "os", "reviewed", "status"]

errors: list[str] = []
warnings: list[str] = []
stats: dict[str, int] = {}


def err(msg):
    errors.append(msg)


def warn(msg):
    warnings.append(msg)


class Page(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.lang = None
        self.title = ""
        self.h1 = 0
        self.headings: list[tuple[int, str]] = []
        self.landmarks = set()
        self.links: list[str] = []
        self.imgs: list[tuple[str, str]] = []
        self.has_skip = False
        self.meta_description = False
        self.canonical = None
        self.toc_targets: list[str] = []
        self.in_title = False
        self.current_heading = None
        self._capture_heading = None
        self.ids = set()
        self.in_toc = False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "html":
            self.lang = a.get("lang")
        if tag == "title":
            self.in_title = True
        if tag in ("header", "nav", "main", "footer", "aside"):
            self.landmarks.add(tag)
        if tag == "main" and a.get("id") == "main":
            pass
        if tag == "a":
            href = a.get("href")
            if href:
                if href == "#main" and "skip" in (a.get("class") or ""):
                    self.has_skip = True
                self.links.append(href)
                if self.in_toc and href.startswith("#"):
                    self.toc_targets.append(href[1:])
        if tag == "img":
            self.imgs.append((a.get("src", ""), a.get("alt", "")))
        if tag == "meta" and a.get("name") == "description":
            self.meta_description = True
        if tag == "link" and a.get("rel") == "canonical":
            self.canonical = a.get("href")
        if re.fullmatch(r"h[1-6]", tag):
            level = int(tag[1])
            if level == 1:
                self.h1 += 1
            self.headings.append((level, a.get("id", "")))
        if a.get("id"):
            self.ids.add(a["id"])
        if tag == "nav" and a.get("class") == "toc":
            self.in_toc = True

    def handle_endtag(self, tag):
        if tag == "title":
            self.in_title = False
        if tag == "nav":
            self.in_toc = False

    def handle_data(self, data):
        if self.in_title:
            self.title += data


def resolve(base_file, href):
    """Return the filesystem path a relative href points at, or None for external."""
    parts = urlsplit(href)
    if parts.scheme or href.startswith("//") or href.startswith("mailto:"):
        return None
    path = unquote(parts.path)
    if not path:
        return base_file  # pure fragment
    if path.startswith("/"):
        target = os.path.join(SUPPORT, path.lstrip("/").replace("support/", "", 1))
    else:
        target = os.path.normpath(os.path.join(os.path.dirname(base_file), path))
    if path.endswith("/"):
        target = os.path.join(target, "index.html")
    return target


def check_manifest():
    path = os.path.join(SUPPORT, "manifest.json")
    if not os.path.exists(path):
        err("manifest.json missing — run the build first")
        return []
    manifest = json.load(open(path, encoding="utf-8"))
    stats["documents"] = len(manifest)
    ids = {}
    by_key = {}
    for doc in manifest:
        for field in REQUIRED_META:
            if not doc.get(field):
                err(f"{doc.get('source')}: missing metadata '{field}'")
        if not doc.get("reviewed") or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(doc.get("reviewed"))):
            err(f"{doc.get('source')}: reviewed date must be YYYY-MM-DD")
        key = (doc["lang"], doc["kind"], doc["slug"])
        if key in by_key:
            err(f"duplicate document {key}")
        by_key[key] = doc
        if doc.get("id"):
            ids.setdefault(doc["id"], []).append(doc)
    # id uniqueness per language, parity across languages
    for doc_id, docs in ids.items():
        langs = {d["lang"] for d in docs}
        if len(langs) != len(docs):
            err(f"document id {doc_id} used twice in the same language")
        if len(docs) == 1:
            warn(f"document id {doc_id} has no counterpart in the other language")
    for (lang, kind, slug), doc in by_key.items():
        other = "en" if lang == "ko" else "ko"
        if (other, kind, slug) not in by_key:
            err(f"{doc['source']}: no {other} counterpart for slug '{slug}'")
        for rel in doc.get("related") or []:
            if (lang, "article", rel) not in by_key and (lang, "guide", rel) not in by_key:
                warn(f"{doc['source']}: related slug '{rel}' does not exist")
    # search index coverage
    for lang in ("ko", "en"):
        ipath = os.path.join(SUPPORT, f"search-{lang}.json")
        if not os.path.exists(ipath):
            err(f"search-{lang}.json missing")
            continue
        index = json.load(open(ipath, encoding="utf-8"))
        expected = [d for d in manifest if d["lang"] == lang]
        if len(index) != len(expected):
            err(f"search-{lang}.json has {len(index)} entries, expected {len(expected)}")
        for entry in index:
            if not entry.get("t") or not entry.get("u"):
                err(f"search-{lang}.json: entry without title or url")
            target = entry["u"]
            fpath = os.path.join(SUPPORT, lang, target)
            if not os.path.exists(fpath):
                err(f"search-{lang}.json points at missing page {entry['u']}")
    stats["ids"] = len(ids)
    return manifest


def check_pages(manifest):
    pages = []
    for dirpath, _dirs, files in os.walk(SUPPORT):
        for name in files:
            if name.endswith(".html"):
                pages.append(os.path.join(dirpath, name))
    stats["html_pages"] = len(pages)
    broken = 0
    a11y = 0
    for page_path in sorted(pages):
        rel = os.path.relpath(page_path, SUPPORT)
        raw = open(page_path, encoding="utf-8").read()
        if '"/support/' in raw:
            err(f"{rel}: absolute /support link survived rewriting")
        p = Page()
        p.feed(raw)
        if not p.lang:
            err(f"{rel}: <html> has no lang attribute")
        if not p.title.strip():
            err(f"{rel}: missing <title>")
        if "redirect" in rel.lower() or 'http-equiv="refresh"' in raw:
            continue  # redirect stubs are intentionally minimal
        if p.h1 != 1:
            err(f"{rel}: expected exactly one h1, found {p.h1}")
        levels = [lvl for lvl, _ in p.headings]
        for prev, cur in zip(levels, levels[1:]):
            if cur - prev > 1:
                err(f"{rel}: heading level jumps from h{prev} to h{cur}")
                break
        for tag in ("header", "nav", "main", "footer"):
            if tag not in p.landmarks:
                a11y += 1
                err(f"{rel}: missing <{tag}> landmark")
        if not p.has_skip:
            err(f"{rel}: missing skip link")
        if not p.meta_description:
            warn(f"{rel}: no meta description")
        for src, alt in p.imgs:
            if not alt.strip():
                err(f"{rel}: image without alt text ({src})")
        for fragment in p.toc_targets:
            if fragment not in p.ids:
                err(f"{rel}: table of contents points at missing id #{fragment}")
        for href in p.links:
            target = resolve(page_path, href)
            if target is None:
                continue
            if href.startswith("#"):
                if href[1:] and href[1:] not in p.ids:
                    err(f"{rel}: link to missing anchor {href}")
                continue
            if not os.path.exists(target):
                broken += 1
                err(f"{rel}: broken link {href}")
    stats["broken_links"] = broken
    stats["landmark_issues"] = a11y


def check_redirects():
    count = 0
    for lang in ("ko", "en"):
        for name in os.listdir(os.path.join(SUPPORT, lang)):
            if not name.endswith(".html"):
                continue
            path = os.path.join(SUPPORT, lang, name)
            raw = open(path, encoding="utf-8").read()
            if 'http-equiv="refresh"' not in raw:
                continue
            count += 1
            m = re.search(r'url=([^"]+)', raw)
            if not m:
                err(f"{lang}/{name}: redirect without target")
                continue
            if not os.path.exists(os.path.join(SUPPORT, lang, m.group(1))):
                err(f"{lang}/{name}: redirect target {m.group(1)} missing")
    stats["redirects"] = count


def main():
    manifest = check_manifest()
    if manifest:
        check_pages(manifest)
        check_redirects()
    print("Luma Music support site check")
    print("-" * 40)
    for key, value in stats.items():
        print(f"{key:>16}: {value}")
    print(f"{'errors':>16}: {len(errors)}")
    print(f"{'warnings':>16}: {len(warnings)}")
    if errors:
        print("\nErrors")
        for e in errors[:60]:
            print("  -", e)
        if len(errors) > 60:
            print(f"  … {len(errors) - 60} more")
    if warnings:
        print("\nWarnings")
        for w in warnings[:40]:
            print("  -", w)
        if len(warnings) > 40:
            print(f"  … {len(warnings) - 40} more")
    report = {"stats": stats, "errors": errors, "warnings": warnings}
    json.dump(report, open(os.path.join(SUPPORT, "check-report.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
