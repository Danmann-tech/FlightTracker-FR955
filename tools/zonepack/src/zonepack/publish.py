"""Copy a pack into a static-site folder under an unlisted random path."""
from __future__ import annotations

import json
import secrets
from pathlib import Path

TOKEN_FILE = ".zonepack-token"  # kept next to where you run the tool, never in the site


def token(path: str | Path = TOKEN_FILE) -> str:
    p = Path(path)
    if p.exists():
        t = p.read_text().strip()
        if t:
            return t
    t = secrets.token_urlsafe(24)
    p.write_text(t + "\n")
    return t


def publish(pack_file: str | Path, site_dir: str | Path, base_url: str,
            token_file: str | Path = TOKEN_FILE) -> str:
    """Write <site>/<token>/pack.json and its parts (+ .nojekyll, robots.txt).
    Returns the index URL."""
    site = Path(site_dir)
    t = token(token_file)
    src = Path(pack_file)
    folder = site / t
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.json"):
        old.unlink()
    index = json.loads(src.read_text(encoding="utf-8"))
    names = list(index.get("parts", []))
    if isinstance(index.get("map"), str):
        names.append(index["map"])
    for name in names:
        (folder / name).write_bytes((src.parent / name).read_bytes())
    (folder / src.name).write_bytes(src.read_bytes())
    (site / ".nojekyll").touch()
    (site / "robots.txt").write_text("User-agent: *\nDisallow: /\n")
    if not (site / "index.html").exists():
        (site / "index.html").write_text("<!DOCTYPE html><title>.</title>\n")
    return base_url.rstrip("/") + f"/{t}/{src.name}"
