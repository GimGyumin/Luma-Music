#!/usr/bin/env python3
"""Build the static Luma Music support site from Markdown sources.

Sources (all with YAML-style front matter):
  docs/support/{ko,en}/<slug>.md          support articles
  docs/support/{ko,en}/guide/<slug>.md    user guide chapters
  docs/support/{ko,en}/guide/README.md    user guide table of contents

Outputs:
  docs/support/index.html                 language selector + home
  docs/support/{ko,en}/index.html         support home
  docs/support/{ko,en}/<slug>.html        article pages
  docs/support/{ko,en}/guide/index.html   manual TOC
  docs/support/{ko,en}/guide/<slug>.html  manual pages
  docs/support/{ko,en}/search.html        search page
  docs/support/search-{ko,en}.json        client-side index
  docs/support/manifest.json              metadata for every document
  docs/support/{ko,en}/<legacy>.html      redirect stubs

No external dependencies. Run: python3 scripts/build_support_site.py
"""
from __future__ import annotations

import html
import json
import os
import re
import sys
from datetime import date

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SUPPORT = os.path.join(ROOT, "docs", "support")

CATEGORIES = {
    "getting-started": {"ko": "시작하기", "en": "Get started"},
    "servers": {"ko": "계정 및 서버", "en": "Accounts and servers"},
    "library": {"ko": "보관함", "en": "Library"},
    "playback": {"ko": "음악 재생", "en": "Playback"},
    "audio": {"ko": "오디오 품질", "en": "Audio quality"},
    "lyrics-artwork": {"ko": "가사 및 앨범 사진", "en": "Lyrics and artwork"},
    "downloads": {"ko": "다운로드 및 저장 공간", "en": "Downloads and storage"},
    "performance": {"ko": "배터리 및 성능", "en": "Battery and performance"},
    "privacy": {"ko": "개인정보 보호 및 외부 서비스", "en": "Privacy and services"},
    "integrations": {"ko": "Siri 및 위젯", "en": "Siri and widgets"},
    "troubleshooting": {"ko": "문제 해결", "en": "Troubleshooting"},
    "manual": {"ko": "사용자 설명서", "en": "User guide"},
}

TYPE_LABEL = {
    "ko": {"concept": "기능 설명", "task": "사용 방법", "troubleshooting": "문제 해결", "reference": "참고"},
    "en": {"concept": "About", "task": "How to", "troubleshooting": "Troubleshooting", "reference": "Reference"},
}

UI = {
    "ko": {
        "lang": "ko",
        "site": "Luma Music 지원",
        "support": "지원",
        "guide": "사용자 설명서",
        "home": "지원 홈",
        "search": "검색",
        "search_placeholder": "Luma Music 지원 검색",
        "search_hint": "검색어를 입력하면 아래에 결과가 표시됩니다.",
        "search_empty": "일치하는 문서가 없습니다. 다른 검색어를 입력해 보십시오.",
        "search_results": "검색 결과",
        "results_count": "개 문서",
        "popular": "인기 항목",
        "categories": "주제별로 찾아보기",
        "all_articles": "지원 문서",
        "updated": "업데이트",
        "applies": "적용 대상",
        "related": "관련 문서",
        "on_this_page": "이 페이지의 내용",
        "prev": "이전",
        "next": "다음",
        "report": "문제 신고",
        "report_desc": "문서가 실제 화면과 다르거나 문제가 해결되지 않으면 알려 주십시오.",
        "footer_note": "Luma Music은 Apple과 무관한 독립 오픈소스 프로젝트입니다. Apple, iPhone, iPad, AirPlay, Siri는 Apple Inc.의 상표입니다.",
        "skip": "본문으로 건너뛰기",
        "breadcrumb": "위치",
        "no_results_title": "검색",
        "type": "문서 유형",
        "read_min": "분",
        "manual_toc": "설명서 목차",
        "manual_next": "설명서의 다음 장",
        "app_version": "앱 버전",
        "os": "운영 체제",
        "doc_id": "문서 ID",
        "search_scope": "제목, 요약, 키워드, 본문에서 찾습니다.",
        "empty_state": "검색어를 입력하십시오.",
        "language": "언어",
        "other_lang": "English",
        "back_home": "지원 홈으로",
    },
    "en": {
        "lang": "en",
        "site": "Luma Music Support",
        "support": "Support",
        "guide": "User Guide",
        "home": "Support home",
        "search": "Search",
        "search_placeholder": "Search Luma Music Support",
        "search_hint": "Type a word to see results below.",
        "search_empty": "No matching documents. Try another search term.",
        "search_results": "Search results",
        "results_count": "documents",
        "popular": "Popular topics",
        "categories": "Browse by topic",
        "all_articles": "Support articles",
        "updated": "Updated",
        "applies": "Applies to",
        "related": "Related articles",
        "on_this_page": "On this page",
        "prev": "Previous",
        "next": "Next",
        "report": "Report a problem",
        "report_desc": "Tell us if a page doesn't match what you see or doesn't solve the problem.",
        "footer_note": "Luma Music is an independent open-source project, not affiliated with Apple. Apple, iPhone, iPad, AirPlay, and Siri are trademarks of Apple Inc.",
        "skip": "Skip to content",
        "breadcrumb": "Breadcrumb",
        "no_results_title": "Search",
        "type": "Document type",
        "read_min": "min read",
        "manual_toc": "Contents",
        "manual_next": "Next chapter",
        "app_version": "App version",
        "os": "Operating system",
        "doc_id": "Document ID",
        "search_scope": "Searches titles, summaries, keywords, and body text.",
        "empty_state": "Enter a search term.",
        "language": "Language",
        "other_lang": "한국어",
        "back_home": "Back to Support home",
    },
}

REPO = "https://github.com/GimGyumin/Luma-Music"

# Retired URLs -> current slug (same language).
REDIRECTS = {
    # Legacy slugs from the November 2026 support center, mapped to current articles.
    "getting-started": "set-up-luma-music",
    "install": "install-and-update",
    "servers": "supported-servers",
    "playback": "play-music",
    "library-artwork": "use-your-library",
    "siri-widgets": "siri-and-shortcuts",
    "troubleshooting": "report-a-problem",
    "accessibility": "accessibility-in-luma-music",
}


# ---------------------------------------------------------------- front matter
def parse_front_matter(text: str):
    if not text.startswith("---"):
        return {}, text
    end = text.find("\n---", 3)
    if end < 0:
        return {}, text
    raw = text[3:end].strip("\n")
    body = text[end + 4:]
    meta = {}
    for line in raw.split("\n"):
        if not line.strip() or line.strip().startswith("#"):
            continue
        if ":" not in line:
            continue
        key, value = line.split(":", 1)
        key = key.strip()
        value = value.strip()
        if value.startswith("[") and value.endswith("]"):
            inner = value[1:-1].strip()
            meta[key] = [v.strip().strip('"').strip("'") for v in inner.split(",") if v.strip()]
        else:
            meta[key] = value.strip('"').strip("'")
    return meta, body.lstrip("\n")


# ------------------------------------------------------------------- inline md
def inline(text: str, link_map=None) -> str:
    stash = []

    def keep(fragment):
        stash.append(fragment)
        return f"\x00{len(stash) - 1}\x00"

    text = re.sub(r"`([^`]+)`", lambda m: keep("<code>" + html.escape(m.group(1)) + "</code>"), text)
    text = html.escape(text)
    text = re.sub(r"!\[([^\]]*)\]\(([^)\s]+)\)", lambda m: keep(
        f'<img src="{html.escape(m.group(2))}" alt="{html.escape(m.group(1))}">'), text)
    def link_repl(m):
        href = m.group(2)
        if link_map is not None and not href.startswith(("http", "#", "mailto:")):
            href = link_map(href)
        return keep(f'<a href="{html.escape(href)}">{m.group(1)}</a>')

    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link_repl, text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*([^*\n]+)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub(r"\x00(\d+)\x00", lambda m: stash[int(m.group(1))], text)
    return text


def slugify_heading(text: str, used: set) -> str:
    base = re.sub(r"<[^>]+>", "", text)
    base = re.sub(r"[^\w\s가-힣-]", "", base).strip().lower()
    base = re.sub(r"\s+", "-", base) or "section"
    slug = base
    i = 2
    while slug in used:
        slug = f"{base}-{i}"
        i += 1
    used.add(slug)
    return slug


# --------------------------------------------------------------- block parser
def render_markdown(md: str, link_map):
    """Return (html, headings[(level, text, id)])."""
    lines = md.split("\n")
    out = []
    headings = []
    used_ids = set()
    i = 0

    def rewrite(href: str) -> str:
        if href.startswith("http") or href.startswith("#") or href.startswith("mailto:"):
            return href
        return link_map(href)

    while i < len(lines):
        line = lines[i]
        stripped = line.strip()

        if stripped.startswith("```"):
            lang = stripped[3:].strip()
            buf = []
            i += 1
            while i < len(lines) and not lines[i].strip().startswith("```"):
                buf.append(lines[i])
                i += 1
            i += 1
            cls = f' class="language-{html.escape(lang)}"' if lang else ""
            out.append(f"<pre><code{cls}>{html.escape(chr(10).join(buf))}</code></pre>")
            continue

        if not stripped:
            i += 1
            continue

        m = re.match(r"^(#{1,6})\s+(.*)$", stripped)
        if m:
            level = len(m.group(1))
            text = m.group(2).strip()
            hid = slugify_heading(text, used_ids)
            headings.append((level, text, hid))
            out.append(f'<h{level} id="{hid}">{inline(text, link_map)}</h{level}>')
            i += 1
            continue

        if re.match(r"^---+$", stripped):
            out.append("<hr>")
            i += 1
            continue

        # table
        if stripped.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|?$", lines[i + 1].strip()):
            header = [c.strip() for c in stripped.strip("|").split("|")]
            i += 2
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            thead = "".join(f"<th scope=\"col\">{inline(c, link_map)}</th>" for c in header)
            body = "".join("<tr>" + "".join(f"<td>{inline(c, link_map)}</td>" for c in r) + "</tr>" for r in rows)
            out.append(f'<div class="table-wrap"><table><thead><tr>{thead}</tr></thead><tbody>{body}</tbody></table></div>')
            continue

        # blockquote (single block; may hold lists)
        if stripped.startswith(">"):
            buf = []
            while i < len(lines) and lines[i].strip().startswith(">"):
                buf.append(re.sub(r"^\s*>\s?", "", lines[i]))
                i += 1
            inner = render_markdown("\n".join(buf), link_map)[0]
            out.append(f'<aside class="note" role="note">{inner}</aside>')
            continue

        # lists
        m = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)$", line)
        if m:
            indent = len(m.group(1))
            ordered = bool(re.match(r"\d+\.", m.group(2)))
            items = []  # (indent, text, subitems)
            while i < len(lines):
                lm = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)$", lines[i])
                if not lm:
                    if lines[i].strip() == "":
                        # allow a blank line inside a loose list only if the next line is an item
                        if i + 1 < len(lines) and re.match(r"^(\s*)([-*]|\d+\.)\s+", lines[i + 1]):
                            i += 1
                            continue
                    break
                ind = len(lm.group(1))
                items.append((ind, lm.group(3), bool(re.match(r"\d+\.", lm.group(2)))))
                i += 1
            base = min(ind for ind, _, _ in items)
            root_ordered = next(o for ind, _, o in items if ind == base)
            out.append("<ol>" if root_ordered else "<ul>")
            idx = 0
            while idx < len(items):
                ind, text, _ = items[idx]
                if ind != base:
                    idx += 1
                    continue
                subs = []
                j = idx + 1
                while j < len(items) and items[j][0] > base:
                    subs.append(items[j])
                    j += 1
                item_html = inline(text, link_map)
                if subs:
                    sub_ordered = subs[0][2]
                    sub_base = min(s[0] for s in subs)
                    item_html += "<ol>" if sub_ordered else "<ul>"
                    for sind, stext, _ in subs:
                        if sind == sub_base:
                            item_html += f"<li>{inline(stext, link_map)}</li>"
                    item_html += "</ol>" if sub_ordered else "</ul>"
                out.append(f"<li>{item_html}</li>")
                idx = j if subs else idx + 1
            out.append("</ol>" if root_ordered else "</ul>")
            continue

        # paragraph
        buf = []
        while i < len(lines) and lines[i].strip() and not re.match(
                r"^(#{1,6}\s|>|\s*([-*]|\d+\.)\s|\||```|---+$)", lines[i].strip()):
            buf.append(lines[i].strip())
            i += 1
        if buf:
            out.append(f"<p>{inline(' '.join(buf), link_map)}</p>")
        else:
            i += 1

    return "\n".join(out), headings


# ------------------------------------------------------------------- templates
def esc(t):
    return html.escape(t, quote=True)


def page_shell(lang, title, body, *, head_extra="", body_class="", nav_active=""):
    t = UI[lang]
    other = "en" if lang == "ko" else "ko"
    nav_items = [
        (f"/support/{lang}/", t["support"], "support"),
        (f"/support/{lang}/guide/", t["guide"], "guide"),
        (f"/support/{lang}/search.html", t["search"], "search"),
    ]
    nav = "".join(
        f'<a href="{href}"{" aria-current=\"page\"" if key == nav_active else ""}>{esc(label)}</a>'
        for href, label, key in nav_items
    )
    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<link rel="stylesheet" href="/support/assets/support.css">
{head_extra}
</head>
<body class="{body_class}">
<a class="skip" href="#main">{esc(t['skip'])}</a>
<header class="site-header">
  <div class="bar">
    <a class="brand" href="/support/{lang}/">
      <span class="mark" aria-hidden="true">L</span>
      <span>{esc(t['site'])}</span>
    </a>
    <nav class="site-nav" aria-label="{esc(t['site'])}">
      {nav}
      <a class="lang" href="/support/{other}/" hreflang="{other}" lang="{other}">{esc(t['other_lang'])}</a>
    </nav>
  </div>
</header>
<main id="main" tabindex="-1">
{body}
</main>
<footer class="site-footer">
  <div class="bar">
    <p>{esc(t['footer_note'])}</p>
    <p class="links">
      <a href="https://github.com/GimGyumin/Luma-Music/issues/new/choose">{esc(t['report'])}</a>
      <a href="{REPO}">GitHub</a>
    </p>
  </div>
</footer>
</body>
</html>
"""


def write_page(path, html_text):
    """Write HTML with site-root links made relative to the page's depth."""
    rel = os.path.relpath(os.path.dirname(path), SUPPORT).replace(os.sep, "/")
    depth = 0 if rel == "." else len([p for p in rel.split("/") if p and p != "."])
    prefix = "./" if depth == 0 else "../" * depth
    html_text = html_text.replace('"/support/', '"' + prefix)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w", encoding="utf-8").write(html_text)


def format_date(iso: str, lang: str) -> str:
    try:
        y, m, d = (int(x) for x in iso.split("-"))
    except Exception:
        return iso
    if lang == "ko":
        return f"{y}년 {m}월 {d}일"
    months = ["January", "February", "March", "April", "May", "June", "July",
              "August", "September", "October", "November", "December"]
    return f"{months[m - 1]} {d}, {y}"


def toc_html(headings, lang):
    items = [h for h in headings if h[0] in (2, 3)]
    if len(items) < 3:
        return ""
    links = "".join(f'<li class="lvl{lvl}"><a href="#{hid}">{inline(text)}</a></li>' for lvl, text, hid in items)
    return f'<nav class="toc" aria-label="{esc(UI[lang]["on_this_page"])}"><h2>{esc(UI[lang]["on_this_page"])}</h2><ul>{links}</ul></nav>'


def doc_url(doc):
    lang, slug, kind = doc["lang"], doc["slug"], doc["kind"]
    if kind == "guide":
        return f"/support/{lang}/guide/{slug}.html" if slug != "index" else f"/support/{lang}/guide/"
    return f"/support/{lang}/{slug}.html"


def load_docs():
    docs = []
    for lang in ("ko", "en"):
        base = os.path.join(SUPPORT, lang)
        for dirpath, _dirs, files in os.walk(base):
            for name in sorted(files):
                if not name.endswith(".md"):
                    continue
                path = os.path.join(dirpath, name)
                text = open(path, encoding="utf-8").read()
                if text.lstrip().startswith("<!-- redirect:"):
                    continue
                meta, body = parse_front_matter(text)
                rel = os.path.relpath(path, base).replace(os.sep, "/")
                if rel == "README.md":
                    kind, slug = "hub", "index"
                else:
                    kind = "guide" if rel.startswith("guide/") else "article"
                    slug = "index" if rel.endswith("README.md") else rel[:-3]
                if kind == "guide" and slug.startswith("guide/"):
                    slug = slug[len("guide/"):]
                docs.append({
                    "lang": lang, "kind": kind, "slug": slug, "rel": rel,
                    "path": path, "meta": meta, "body": body,
                })
    return docs


def meta_get(meta, key, default=""):
    value = meta.get(key, default)
    if isinstance(value, list):
        return ", ".join(value)
    return value


def render_site():
    # Remove previously generated HTML so renamed or removed pages don't linger.
    for lang in ("ko", "en"):
        for dirpath, _dirs, files in os.walk(os.path.join(SUPPORT, lang)):
            for name in files:
                if name.endswith(".html"):
                    os.remove(os.path.join(dirpath, name))
    docs = load_docs()
    by_key = {(d["lang"], d["kind"], d["slug"]): d for d in docs}

    # link map factory: translates a markdown-relative link to a site URL
    def make_link_map(doc):
        base_dir = os.path.dirname(doc["rel"])  # "" or "guide"
        lang = doc["lang"]

        def link_map(href):
            target = href.split("#")[0]
            frag = ("#" + href.split("#", 1)[1]) if "#" in href else ""
            if target.endswith(".md"):
                target = target[:-3]
            # relative to doc directory inside the language tree
            parts = []
            if target.startswith("../") or target.startswith("./") or ("/" not in target and base_dir):
                # resolve relative to language root
                joined = os.path.normpath(os.path.join(base_dir, target)).replace(os.sep, "/")
            else:
                joined = target.lstrip("/")
            if joined in ("README", "index", ""):
                return f"/support/{lang}/{frag}"
            if joined.startswith("guide/"):
                joined = joined[len("guide/"):]
                parts.append("guide")
            slug_part = joined
            if parts:
                return f"/support/{lang}/guide/{slug_part}.html{frag}" if slug_part != "index" else f"/support/{lang}/guide/{frag}"
            return f"/support/{lang}/{slug_part}.html{frag}" if slug_part not in ("index", "") else f"/support/{lang}/{frag}"
        return link_map

    # ---------------------------------------------------------------- article
    for doc in docs:
        if doc["kind"] == "hub" or (doc["kind"] == "guide" and doc["slug"] == "index"):
            continue
        meta = doc["meta"]
        lang = doc["lang"]
        t = UI[lang]
        title = meta_get(meta, "title", doc["slug"])
        body_html, headings = render_markdown(doc["body"], make_link_map(doc))
        updated = format_date(meta_get(meta, "reviewed", "2026-12-07"), lang)
        category = meta_get(meta, "category", "manual")
        cat_label = CATEGORIES.get(category, {}).get(lang, category)
        type_label = TYPE_LABEL[lang].get(meta_get(meta, "type", "task"), "")
        related = [r for r in (meta.get("related") or []) if isinstance(meta.get("related"), list)]
        rel_html = ""
        if related:
            links = []
            for r in related:
                target = by_key.get((lang, "article", r))
                if target:
                    links.append(f'<li><a href="{doc_url(target)}">{esc(meta_get(target["meta"], "title", r))}</a></li>')
            if links:
                rel_html = (f'<section class="related" aria-labelledby="related-h">'
                            f'<h2 id="related-h">{esc(t["related"])}</h2><ul>{"".join(links)}</ul></section>')
        # prev/next within same kind & category order
        cat_order = {k: i for i, k in enumerate(CATEGORIES)}
        siblings = sorted(
            [d for d in docs if d["lang"] == lang and d["kind"] == doc["kind"] and d["slug"] != "index"],
            key=lambda d: (cat_order.get(meta_get(d["meta"], "category", ""), 99),
                           int(meta_get(d["meta"], "order", "99") or 99)))
        if doc not in siblings:
            continue
        idx = siblings.index(doc)
        pager = []
        if idx > 0:
            p = siblings[idx - 1]
            pager.append(f'<a class="prev" rel="prev" href="{doc_url(p)}"><span>{esc(t["prev"])}</span>'
                         f'{esc(meta_get(p["meta"], "title", p["slug"]))}</a>')
        if idx + 1 < len(siblings):
            n = siblings[idx + 1]
            pager.append(f'<a class="next" rel="next" href="{doc_url(n)}"><span>{esc(t["next"])}</span>'
                         f'{esc(meta_get(n["meta"], "title", n["slug"]))}</a>')
        pager_html = f'<nav class="pager" aria-label="{esc(t["prev"])} / {esc(t["next"])}">{"".join(pager)}</nav>' if pager else ""

        crumb_parent = (f'<a href="/support/{lang}/guide/">{esc(t["guide"])}</a>' if doc["kind"] == "guide"
                        else f'<a href="/support/{lang}/">{esc(t["support"])}</a>')
        canonical = f"https://github.com/GimGyumin/Luma-Music/blob/main/docs/support/{lang}/{doc['rel']}"
        other_lang = "en" if lang == "ko" else "ko"
        other_doc = by_key.get((other_lang, doc["kind"], doc["slug"]))

        meta_line = " · ".join(filter(None, [
            f'{esc(t["updated"])} <time datetime="{meta_get(meta, "reviewed", "")}">{esc(updated)}</time>',
            f'{esc(t["applies"])} {esc(meta_get(meta, "applies_to", ""))}'.strip(),
            esc(type_label) if type_label else "",
        ]))

        body = f"""
<div class="layout">
  <article class="doc">
    <nav class="crumbs" aria-label="{esc(t['breadcrumb'])}">{crumb_parent} <span aria-hidden="true">›</span> <span>{esc(cat_label)}</span></nav>
    <h1>{esc(title)}</h1>
    <p class="doc-meta">{meta_line}</p>
    {body_html}
    {rel_html}
    <section class="feedback" aria-labelledby="fb-h">
      <h2 id="fb-h">{esc(t['report'])}</h2>
      <p>{esc(t['report_desc'])}</p>
      <p><a class="btn" href="{REPO}/issues/new/choose">{esc(t['report'])}</a></p>
    </section>
    {pager_html}
    <p class="doc-id">{esc(t['doc_id'])}: {esc(meta_get(meta, 'id', ''))} · <a href="{canonical}">Markdown</a></p>
  </article>
  <aside class="rail">
    {toc_html(headings, lang)}
    <nav class="rail-lang" aria-label="{esc(t['language'])}">
      {f'<a href="{doc_url(other_doc)}" hreflang="{other_lang}" lang="{other_lang}">{esc(t["other_lang"])}</a>' if other_doc else ''}
    </nav>
  </aside>
</div>"""
        head_extra = (f'<link rel="canonical" href="{canonical}">\n'
                      f'<meta name="description" content="{esc(meta_get(meta, "summary", ""))}">\n'
                      f'<link rel="alternate" hreflang="{other_lang}" href="{doc_url(other_doc) if other_doc else ""}">')
        html_out = page_shell(lang, f"{title} — {t['site']}", body, head_extra=head_extra,
                              body_class="doc-page", nav_active="guide" if doc["kind"] == "guide" else "support")
        out_path = doc["path"][:-3] + ".html"
        if doc["kind"] == "guide" and doc["slug"] == "index":
            continue
        write_page(out_path, html_out)

    # ------------------------------------------------------------- home pages
    manifest = []
    for lang in ("ko", "en"):
        t = UI[lang]
        articles = [d for d in docs if d["lang"] == lang and d["kind"] == "article"]
        articles.sort(key=lambda d: (meta_get(d["meta"], "category", ""), meta_get(d["meta"], "order", "99")))
        manual = [d for d in docs if d["lang"] == lang and d["kind"] == "guide" and d["slug"] != "index"]
        manual.sort(key=lambda d: meta_get(d["meta"], "order", "99"))

        popular = [d for d in articles if meta_get(d["meta"], "popular", "") == "true"]
        sections = []
        for key, labels in CATEGORIES.items():
            if key == "manual":
                continue
            group = [d for d in articles if meta_get(d["meta"], "category", "") == key]
            if not group:
                continue
            rows = "".join(
                f'<li><a href="{doc_url(d)}">{esc(meta_get(d["meta"], "title", d["slug"]))}</a>'
                f'<span>{esc(meta_get(d["meta"], "summary", ""))}</span></li>' for d in group)
            sections.append(f'<section class="cat" aria-labelledby="cat-{key}">'
                            f'<h2 id="cat-{key}">{esc(labels[lang])}</h2><ul class="doclist">{rows}</ul></section>')

        pop_html = ""
        if popular:
            items = "".join(f'<li><a href="{doc_url(d)}">{esc(meta_get(d["meta"], "title", d["slug"]))}</a></li>' for d in popular[:6])
            pop_html = f'<section class="popular" aria-labelledby="pop-h"><h2 id="pop-h">{esc(t["popular"])}</h2><ul>{items}</ul></section>'

        manual_items = "".join(
            f'<li><a href="{doc_url(d)}">{esc(meta_get(d["meta"], "title", d["slug"]))}</a></li>' for d in manual)
        body = f"""
<div class="hero">
  <div class="hero-inner">
    <p class="eyebrow">{esc(t['site'])}</p>
    <h1>{esc(t['all_articles'])}</h1>
    <p class="lede">{'Luma Music 사용에 필요한 답을 기능별 안내, 설정 방법, 문제 해결로 나누어 정리했습니다.' if lang == 'ko' else 'Answers for using Luma Music, organized into feature guides, settings, and troubleshooting.'}</p>
    <form class="search-inline" role="search" action="/support/{lang}/search.html" method="get">
      <label class="visually-hidden" for="q-home">{esc(t['search_placeholder'])}</label>
      <input id="q-home" name="q" type="search" placeholder="{esc(t['search_placeholder'])}" autocomplete="off">
      <button type="submit">{esc(t['search'])}</button>
    </form>
  </div>
</div>
<div class="home-grid">
  <div class="home-main">
    {pop_html}
    <h2 class="section-title">{esc(t['categories'])}</h2>
    {''.join(sections)}
  </div>
  <aside class="home-side">
    <section class="manual-card" aria-labelledby="man-h">
      <h2 id="man-h">{esc(t['guide'])}</h2>
      <p>{'처음 사용하는 사람부터 고급 사용자까지 순서대로 읽을 수 있는 설명서입니다.' if lang == 'ko' else 'A manual you can read in order, from first launch to advanced use.'}</p>
      <ul>{manual_items}</ul>
      <p><a class="btn" href="/support/{lang}/guide/">{esc(t['manual_toc'])}</a></p>
    </section>
  </aside>
</div>"""
        head_extra = (f'<meta name="description" content="{"Luma Music 지원 문서와 사용자 설명서" if lang == "ko" else "Luma Music support articles and user guide"}">\n'
                      f'<link rel="canonical" href="{REPO}/tree/main/docs/support/{lang}">')
        html_out = page_shell(lang, f"{t['site']}", body, head_extra=head_extra, body_class="home", nav_active="support")
        write_page(os.path.join(SUPPORT, lang, "index.html"), html_out)

    # ------------------------------------------------------------ manual TOC
    for lang in ("ko", "en"):
        t = UI[lang]
        chapters = sorted([d for d in docs if d["lang"] == lang and d["kind"] == "guide" and d["slug"] != "index"],
                          key=lambda d: meta_get(d["meta"], "order", "99"))
        rows = "".join(
            f'<li><span class="num">{esc(meta_get(d["meta"], "order", ""))}</span>'
            f'<a href="{doc_url(d)}">{esc(meta_get(d["meta"], "title", d["slug"]))}</a>'
            f'<span>{esc(meta_get(d["meta"], "summary", ""))}</span></li>' for d in chapters)
        body = f"""
<div class="layout">
  <article class="doc">
    <nav class="crumbs" aria-label="{esc(t['breadcrumb'])}"><a href="/support/{lang}/">{esc(t['support'])}</a> <span aria-hidden="true">›</span> <span>{esc(t['guide'])}</span></nav>
    <h1>{esc(t['guide'])}</h1>
    <p class="lede">{'Luma Music의 기능을 처음부터 끝까지 순서대로 설명합니다. 지원 문서는 특정 문제를 찾을 때, 설명서는 앱 전체를 익힐 때 사용하십시오.' if lang == 'ko' else 'The manual explains Luma Music from first launch to advanced settings. Use support articles to solve a specific problem, and the manual to learn the app as a whole.'}</p>
    <ol class="chapterlist">{rows}</ol>
  </article>
  <aside class="rail"></aside>
</div>"""
        write_page(os.path.join(SUPPORT, lang, "guide", "index.html"),
                   page_shell(lang, f"{t['guide']} — {t['site']}", body,
                              head_extra=f'<meta name="description" content="{esc(t["guide"])}">', body_class="doc-page", nav_active="guide"))

    # ----------------------------------------------------------------- search
    for lang in ("ko", "en"):
        t = UI[lang]
        entries = []
        for d in docs:
            if d["lang"] != lang or d["kind"] == "hub" or (d["kind"] == "guide" and d["slug"] == "index"):
                continue
            meta = d["meta"]
            text = re.sub(r"[#*`>|\[\]()]", " ", d["body"])
            entries.append({
                "t": meta_get(meta, "title", d["slug"]),
                "s": meta_get(meta, "summary", ""),
                "k": meta_get(meta, "keywords", ""),
                "u": (f"guide/{d['slug']}.html" if d["kind"] == "guide" else f"{d['slug']}.html"),
                "c": CATEGORIES.get(meta_get(meta, "category", ""), {}).get(lang, ""),
                "b": re.sub(r"\s+", " ", text)[:4000],
                "i": meta_get(meta, "id", ""),
            })
        json.dump(entries, open(os.path.join(SUPPORT, f"search-{lang}.json"), "w", encoding="utf-8"),
                  ensure_ascii=False)
        body = f"""
<div class="layout single">
  <div class="doc">
    <h1>{esc(t['search_results'])}</h1>
    <form class="search-page" role="search" action="/support/{lang}/search.html" method="get">
      <label for="q">{esc(t['search_placeholder'])}</label>
      <div class="row">
        <input id="q" name="q" type="search" autocomplete="off" placeholder="{esc(t['search_placeholder'])}">
        <button type="submit">{esc(t['search'])}</button>
      </div>
      <p class="hint">{esc(t['search_hint'])} {esc(t['search_scope'])}</p>
    </form>
    <p id="status" class="status" role="status" aria-live="polite">{esc(t['empty_state'])}</p>
    <ol id="results" class="results"></ol>
  </div>
</div>
<script src="/support/assets/search.js" data-lang="{lang}" data-empty="{esc(t['search_empty'])}" data-count="{esc(t['results_count'])}" data-index="/support/search-{lang}.json"></script>"""
        write_page(os.path.join(SUPPORT, lang, "search.html"),
                   page_shell(lang, f"{t['search']} — {t['site']}", body,
                              head_extra=f'<meta name="description" content="{esc(t["search_scope"])}">', body_class="doc-page", nav_active="search"))

    # ------------------------------------------------------------ root index
    body = """
<div class="hero">
  <div class="hero-inner">
    <p class="eyebrow">Luma Music</p>
    <h1>Support</h1>
    <p class="lede">Choose your language to open the support center.</p>
    <p class="langpick"><a class="btn" href="/support/ko/" lang="ko">한국어</a> <a class="btn ghost" href="/support/en/" lang="en">English</a></p>
  </div>
</div>"""
    write_page(os.path.join(SUPPORT, "index.html"), page_shell(
        "en", "Luma Music Support", body,
        head_extra='<meta name="description" content="Luma Music support center and user guide in Korean and English.">',
        body_class="home", nav_active="support"))

    # ------------------------------------------------------------- redirects
    for lang in ("ko", "en"):
        for old, new in REDIRECTS.items():
            if old == new:
                continue
            target_doc = by_key.get((lang, "article", new))
            if not target_doc:
                continue
            target = f"{new}.html"
            path = os.path.join(SUPPORT, lang, f"{old}.html")
            write_page(path, f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<title>Redirecting…</title>
<link rel="canonical" href="{REPO}/blob/main/docs/support/{lang}/{new}.md">
<meta http-equiv="refresh" content="0; url={target}">
<meta name="robots" content="noindex">
<link rel="stylesheet" href="/support/assets/support.css">
</head>
<body><main id="main"><p>{'이 문서는 <a href="' + target + '">새 위치</a>로 이동했습니다.' if lang == 'ko' else 'This page moved to <a href="' + target + '">' + target + '</a>.'}</p></main></body>
</html>
""")

    # -------------------------------------------------------------- manifest
    for d in docs:
        if d["kind"] in ("hub",) or (d["kind"] == "guide" and d["slug"] == "index"):
            continue
        manifest.append({
            "id": meta_get(d["meta"], "id"),
            "lang": d["lang"],
            "kind": d["kind"],
            "slug": d["slug"],
            "title": meta_get(d["meta"], "title"),
            "summary": meta_get(d["meta"], "summary"),
            "category": meta_get(d["meta"], "category"),
            "type": meta_get(d["meta"], "type"),
            "keywords": d["meta"].get("keywords", []),
            "applies_to": meta_get(d["meta"], "applies_to"),
            "os": meta_get(d["meta"], "os"),
            "reviewed": meta_get(d["meta"], "reviewed"),
            "status": meta_get(d["meta"], "status"),
            "related": d["meta"].get("related", []),
            "url": doc_url(d),
            "source": f"docs/support/{d['lang']}/{d['rel']}",
        })
    json.dump(manifest, open(os.path.join(SUPPORT, "manifest.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)

    write_hubs(docs)

def write_hubs(docs):
    for lang in ("ko", "en"):
        t = UI[lang]
        other = "en" if lang == "ko" else "ko"
        articles = [d for d in docs if d["lang"] == lang and d["kind"] == "article"]
        manual = sorted([d for d in docs if d["lang"] == lang and d["kind"] == "guide" and d["slug"] != "index"],
                        key=lambda d: meta_get(d["meta"], "order", "99"))
        if lang == "ko":
            head = ("# Luma Music 지원\n\n"
                    "Luma Music 사용에 필요한 답을 기능별 안내, 설정 방법, 문제 해결로 정리했습니다. "
                    "각 문서는 검색으로 바로 들어와도 이해할 수 있도록 독립적으로 작성되었습니다.\n\n"
                    "**다른 언어**: [English](../en/README.md) · **웹 사이트**: [지원 센터](index.html) · "
                    "**사용자 설명서**: [설명서](guide/README.md)\n\n"
                    "> 이 문서는 앱 코드와 공식 릴리스(Luma Music 1.0, 빌드 261116)를 기준으로 작성했습니다. "
                    "확인한 날짜는 각 문서의 메타데이터에 기록되어 있습니다.\n\n")
            foot = ("\n---\n\n## 문서가 최신 상태로 유지되는 방식\n\n"
                    "- 각 문서는 `docs/support/{lang}/`의 Markdown 원본과 `manifest.json`의 메타데이터로 관리됩니다.\n"
                    "- 문체와 구조 기준은 `docs/internal/SUPPORT_CONTENT_STYLE_GUIDE.md`를 따릅니다.\n"
                    "- 앱 기능이 바뀌면 같은 변경에서 관련 문서를 갱신합니다. 절차는 `docs/internal/SUPPORT_CONTENT_VALIDATION.md`에 있습니다.\n\n"
                    "## 더 알아보기\n\n"
                    "- [사용자 설명서](guide/README.md) — 처음부터 순서대로 읽는 안내\n"
                    "- [Luma Music README](../README.md) — 앱 소개와 설치\n"
                    "- [문제 신고](https://github.com/GimGyumin/Luma-Music/issues/new/choose) · [Releases](https://github.com/GimGyumin/Luma-Music/releases)\n\n"
                    "<sub>Luma Music은 Apple과 무관한 독립 오픈소스 프로젝트입니다.</sub>\n")
        else:
            head = ("# Luma Music Support\n\n"
                    "Answers for using Luma Music, organized into feature guides, settings, and troubleshooting. "
                    "Each article is written to stand on its own when someone arrives from a search.\n\n"
                    "**Other language**: [한국어](../ko/README.md) · **Web**: [Support center](index.html) · "
                    "**User guide**: [Manual](guide/README.md)\n\n"
                    "> These articles describe the app's code and the official release (Luma Music 1.0, build 261116). "
                    "The date each article was checked is recorded in its metadata.\n\n")
            foot = ("\n---\n\n## How these articles stay current\n\n"
                    "- Each article is managed as Markdown under `docs/support/{lang}/` with metadata in `manifest.json`.\n"
                    "- Voice and structure follow `docs/internal/SUPPORT_CONTENT_STYLE_GUIDE.md`.\n"
                    "- When a feature changes, the related articles change in the same commit. "
                    "The procedure is in `docs/internal/SUPPORT_CONTENT_VALIDATION.md`.\n\n"
                    "## Learn more\n\n"
                    "- [User guide](guide/README.md) — read in order from first launch\n"
                    "- [Luma Music README](../README.md) — what the app is and how to get it\n"
                    "- [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose) · [Releases](https://github.com/GimGyumin/Luma-Music/releases)\n\n"
                    "<sub>Luma Music is an independent open-source project, not affiliated with Apple.</sub>\n")
        body = [head]
        for key, labels in CATEGORIES.items():
            if key in ("manual",):
                continue
            group = [d for d in articles if meta_get(d["meta"], "category", "") == key]
            if not group:
                continue
            body.append(f"## {labels[lang]}\n\n| 문서 | 내용 |\n| :--- | :--- |\n" if lang == "ko"
                        else f"## {labels[lang]}\n\n| Article | What it covers |\n| :--- | :--- |\n")
            for d in sorted(group, key=lambda d: int(meta_get(d["meta"], "order", "99") or 99)):
                body.append(f'| [{meta_get(d["meta"], "title", d["slug"])}]({d["slug"]}.md) | '
                            f'{meta_get(d["meta"], "summary", "")} |\n')
            body.append("\n")
        if manual:
            body.append("## " + ("사용자 설명서" if lang == "ko" else "User guide") + "\n\n")
            for d in manual:
                body.append(f'- [{meta_get(d["meta"], "title", d["slug"])}](guide/{d["slug"]}.md) — '
                            f'{meta_get(d["meta"], "summary", "")}\n')
            body.append("\n")
        body.append(foot)
        open(os.path.join(SUPPORT, lang, "README.md"), "w", encoding="utf-8").write("".join(body))


def _unused():
    print(f"built {len(manifest)} documents, {len([m for m in manifest if m['lang']=='ko'])} ko / "
          f"{len([m for m in manifest if m['lang']=='en'])} en")


if __name__ == "__main__":
    render_site()
