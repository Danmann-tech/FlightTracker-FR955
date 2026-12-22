#!/usr/bin/env python3
"""Writes paste-ready plain text for the Connect IQ dashboard from listing.md.

The dashboard's text boxes don't render Markdown, so this strips it:
  store/upload/title.txt, short-description.txt, description.txt, whats-new.txt
and prints each length. Run: python3 store/make_texts.py
"""
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "upload"
LIMIT = 4000   # keep the description under this (the dashboard shows its own limit)


def section(md: str, title: str) -> str:
    m = re.search(rf"^## {re.escape(title)}\n(.*?)(?=^## |\Z)", md, re.S | re.M)
    if not m:
        raise SystemExit(f"section not found: {title}")
    return m.group(1).strip()


def inline(t: str) -> str:
    t = re.sub(r"\*\*(.+?)\*\*", r"\1", t)
    t = re.sub(r"`(.+?)`", r"\1", t)
    return t.replace("®", "")


def plain(md: str) -> str:
    """Paragraphs joined into single lines, bullets as •, bold-only lines as headings."""
    blocks = []
    for block in re.split(r"\n\s*\n", md.strip()):
        lines = [re.sub(r"^> ?", "", l) for l in block.splitlines()]
        out: list[str] = []
        prev = ""                                        # kind of the last line: heading, bullet, para
        for l in lines:
            t = l.strip()
            if re.fullmatch(r"\*\*[^*]+\*\*", t):
                out.append(inline(t)); prev = "heading"
            elif l.startswith("- "):
                out.append("• " + inline(t[2:])); prev = "bullet"
            elif prev in ("bullet", "para"):
                out[-1] += " " + inline(t)               # wrapped line of the same bullet or paragraph
            else:
                out.append(inline(t)); prev = "para"
        blocks.append("\n".join(out))
    return "\n\n".join(blocks).strip() + "\n"


def main() -> None:
    md = (HERE / "listing.md").read_text(encoding="utf-8")
    OUT.mkdir(exist_ok=True)
    title = "Flight Tracker – for passengers"
    files = {
        "title.txt": title + "\n",
        "short-description.txt": plain(section(md, "Short description")),
        "description.txt": plain(section(md, "Description")),
        "whats-new.txt": plain(re.sub(r"^## .*\n", "", section(md, "What's new (version 1.0.0)"))),
    }
    for name, text in files.items():
        (OUT / name).write_text(text, encoding="utf-8")
        flag = "  ← over the limit" if name == "description.txt" and len(text) > LIMIT else ""
        print(f"{name:24} {len(text):5} characters{flag}")


if __name__ == "__main__":
    main()
