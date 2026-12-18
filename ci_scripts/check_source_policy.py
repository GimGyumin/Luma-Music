"""Check localization, platform-neutral Swift code, and release document links."""

import json
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parents[1]


def translated(node, needs_text):
    """Check all plural and device variations when the catalog has them."""
    if not isinstance(node, dict):
        return False
    units = []
    if unit := node.get("stringUnit"):
        value = unit.get("value")
        units.append(unit.get("state") == "translated" and isinstance(value, str)
                     and (not needs_text or bool(value.strip())))
    for variations in node.get("variations", {}).values():
        units.extend(translated(variant, needs_text) for variant in variations.values())
    for substitution in node.get("substitutions", {}).values():
        units.append(translated(substitution, needs_text))
    return bool(units) and all(units)


def localization_errors():
    catalogs = [*(ROOT / "Luma").rglob("*.xcstrings"), *(ROOT / "LumaWatch").rglob("*.xcstrings")]
    for catalog in sorted(catalogs):
        data = json.loads(catalog.read_text(encoding="utf-8"))
        for key, entry in data["strings"].items():
            if entry.get("extractionState") == "stale" or entry.get("shouldTranslate") is False:
                continue
            for language, label in (("en", "English"), ("ko", "Korean")):
                if not translated(entry.get("localizations", {}).get(language), bool(key.strip())):
                    yield f"{catalog.relative_to(ROOT)}: incomplete {label} localization for {key!r}"


def architecture_errors():
    platform_import = re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:\w+\s+)?(SwiftUI|UIKit|AppKit)\b")
    shared_instance = re.compile(r"\bstatic\s+(?:let|var)\s+shared\b")
    for layer in ("Luma/Models/Domain", "Luma/Services/Protocols"):
        for source in sorted((ROOT / layer).rglob("*.swift")):
            for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
                code = line.partition("//")[0]
                if platform_import.search(code) or shared_instance.search(code) or "@unchecked Sendable" in code:
                    yield f"{source.relative_to(ROOT)}:{number}: platform-neutral boundary: {line.strip()}"


def log_privacy_errors():
    # A printed URLError includes the failing URL, which carries the Subsonic user name, token and salt.
    error_value = re.compile(
        r"\\\((?:String\(describing: )?(?:error|failure|[a-z]\w*(?:Error|Failure))(?:\.localizedDescription)?\)?, privacy: \.public\)"
    )
    library_text = re.compile(r"(?:\.|\b)(?:title|shownTitle|absoluteString|baseURL|serverName|stationName|username)\)?"
                              r"(?: \?\? \"[^\"]*\")?, privacy: \.public\)")
    for folder in ("Luma", "LumaWidgets", "LumaWatch"):
        for source in sorted((ROOT / folder).rglob("*.swift")):
            for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
                where = f"{source.relative_to(ROOT)}:{number}"
                if error_value.search(line):
                    yield f"{where}: log errors with .logSummary; the raw value can contain an authenticated URL"
                if library_text.search(line):
                    yield f"{where}: titles, server names and URLs are logged with privacy: .private"


def toolbar_chrome_errors():
    """Toolbar items own their Liquid Glass chrome.

    A custom capsule/glass/background inside a ToolbarItem draws a second
    surface on top of the system one (the account screen's grey glass ring
    around a blue capsule). Keep the system chrome and style the label only.
    """
    custom_chrome = re.compile(
        r"\bLumaDoneButtonStyle\b|\blumaGlassButton\b|\blumaGlassCapsule\b|\.glassEffect\("
    )
    deprecated_style = ROOT / "Luma/DesignSystem/Components/LumaDoneButtonStyle.swift"
    if deprecated_style.exists():
        yield f"{deprecated_style.relative_to(ROOT)}: use a native ButtonRole instead of a custom Done button style"

    role_wrapper = re.compile(r"\bLumaToolbar(Close|Cancel|Confirm)Button\b")
    # Views that are only ever placed inside a ToolbarItem by their caller.
    toolbar_only_views = {
        "Luma/Views/Browse/DownloadedView+Management.swift": "downloadSelectionControls",
    }

    for source in sorted((ROOT / "Luma").rglob("*.swift")):
        text = source.read_text(encoding="utf-8")
        relative = str(source.relative_to(ROOT))
        toolbar_ranges = []
        if relative.endswith("NativeButtonRoles.swift"):
            continue
        for match in re.finditer(r"ToolbarItem(?:Group)?\([^)]*\)\s*\{", text):
            index = match.end() - 1
            depth = 0
            while index < len(text):
                if text[index] == "{":
                    depth += 1
                elif text[index] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                index += 1
            block = text[match.start():index + 1]
            line = text[:match.start()].count("\n") + 1
            toolbar_ranges.append((match.start(), index + 1))
            if ".confirmationAction" in match.group(0) and re.search(r"\bLumaToolbar(Close|Cancel)Button\b", block):
                yield (f"{relative}:{line}: close/cancel belongs in .cancellationAction (leading); "
                       ".confirmationAction puts it on the right with the prominent accent")
            if custom_chrome.search(block):
                yield f"{source.relative_to(ROOT)}:{line}: ToolbarItem draws custom chrome; use the system toolbar background"
            for title in ("Done", "Save", "Close", "Create", "Choose", "Cancel"):
                if f'Button("{title}")' in block:
                    yield f"{source.relative_to(ROOT)}:{line}: toolbar Button(\"{title}\") needs a native ButtonRole"
        # Button(role: .close/.confirm/.cancel) only draws the X / checkmark in a
        # toolbar. In content (a hand-built header) it shows a text label.
        allowed_view = toolbar_only_views.get(relative)
        for match in role_wrapper.finditer(text):
            if any(start <= match.start() < end for start, end in toolbar_ranges):
                continue
            if allowed_view and f"var {allowed_view}" in text[:match.start()]:
                continue
            line = text[:match.start()].count("\n") + 1
            yield (f"{relative}:{line}: {match.group(0)} outside a ToolbarItem renders a text label; "
                   "put it in .toolbar and keep the system navigation bar visible")


def ux_writing_errors():
    """Keep the glossary and the requested tone from drifting."""
    catalog = ROOT / "Luma/Localizable.xcstrings"
    data = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
    forbidden = {
        "ko": re.compile(
            r"비밀번호|라이브러리|볼륨|디바이스|스토리지|하세요|해 주세요|활성화|비활성화|"
            r"보관함를|보관함로|액범|퀵 커넥트|(?<!GitHub )저장소|모바일 데이터|세부 사항|켬을|"
            r"재생목록|대기열|셔플|앨범 커버"
        ),
        "en": re.compile(r"\b(Login|Logout|Log Out|Please|Successfully)\b", re.IGNORECASE),
    }
    required = (
        "You’re All Set",
        "You can now enjoy your music in Luma Music.",
        "Library indexing and background tasks will continue. During this time, battery usage may temporarily increase, and your device may feel warm. You can check the progress in the Profile tab.",
        "Waiting for Approval…",
        "Verifying Account…",
        "Signed In",
        "Code Expired",
        "Connection Required",
        "Approve this code on your server.",
        "You’re All Set",
        "You can now enjoy your music in Luma Music.",
    )
    for key in required:
        if key not in data:
            yield f"{catalog.relative_to(ROOT)}: missing required UX string {key!r}"
    watch = json.loads((ROOT / "LumaWatch/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
    for key, entry in [*data.items(), *watch.items()]:
        if entry.get("extractionState") == "stale":
            continue
        for lang, pattern in forbidden.items():
            value = entry.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value", "")
            if pattern.search(value):
                yield f"{catalog.relative_to(ROOT)}: {lang} value for {key!r} uses a retired term"
            if "..." in value:
                yield f"{catalog.relative_to(ROOT)}: {lang} value for {key!r} uses three periods instead of …"

    user_facing_sources = ("Luma/Views", "Luma/Models/Help", "LumaWidgets", "LumaWatch", "Luma/DesignSystem", "Luma/Siri")
    korean_retired = re.compile(r"비밀번호|라이브러리|볼륨|디바이스|스토리지|하세요|해 주세요|활성화|비활성화")
    for folder in user_facing_sources:
        for source in sorted((ROOT / folder).rglob("*.swift")):
            for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
                if "//" in line:
                    line = line.partition("//")[0]
                if korean_retired.search(line):
                    yield f"{source.relative_to(ROOT)}:{number}: retired Korean term in user-facing source"


def documentation_errors():
    documents = (
        "README.md",
        "docs/ARCHITECTURE.md",
        "docs/RELEASE.md",
        "docs/PERFORMANCE_AB_TEST.md",
        "docs/APPLE_UI_COPY_RESEARCH.md",
        "docs/UX_WRITING_GUIDELINES.md",
        "docs/CONTENT_STYLE_GUIDE.md",
        "docs/LOCALIZATION_GLOSSARY.md",
        "docs/LOCALIZATION_AUDIT.md",
    )
    for name in documents:
        document = ROOT / name
        # The maintainer's internal notes are not part of the public tree.
        if not document.exists():
            continue
        for number, line in enumerate(document.read_text(encoding="utf-8").splitlines(), 1):
            for link in re.findall(r"\]\(([^\s)]+)\)", line):
                if link.startswith(("#", "mailto:")) or "://" in link:
                    continue
                path = document.parent / link.partition("#")[0]
                if not path.exists():
                    yield f"{name}:{number}: missing document link {link!r}"


def main():
    errors = [
        *localization_errors(),
        *architecture_errors(),
        *log_privacy_errors(),
        *toolbar_chrome_errors(),
        *ux_writing_errors(),
        *documentation_errors(),
    ]
    if errors:
        sys.exit("\n".join(errors))
    print("Korean and English UX copy, platform-neutral boundaries, log privacy, toolbar chrome and release document links passed.")


if __name__ == "__main__":
    main()
