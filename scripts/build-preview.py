#!/usr/bin/env python3
"""Build a preview-only static site for Cloudflare Pages."""
import json
import shutil
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "preview-dist"
MARKER = ".timeless-preview-build"
PREFIX = "globalThis.TIMELESS_PREVIEW_SETTINGS = "


def valid_origin(value):
    if not isinstance(value, str):
        return False
    try:
        url = urlsplit(value)
        return (url.scheme == "https" and bool(url.hostname)
                and not url.username and not url.password
                and not url.path and not url.query and not url.fragment
                and value == f"https://{url.netloc}"
                and all(c.isalnum() or c in ".:-" for c in url.netloc)
                and "*" not in value)
    except ValueError:
        return False


def main():
    raw = (ROOT / "preview-settings.js").read_text(encoding="utf-8").strip()
    if not raw.startswith(PREFIX) or not raw.endswith(";"):
        raise SystemExit("Formato inválido de preview-settings.js")
    settings = json.loads(raw[len(PREFIX):-1])
    admin, preview = settings.get("adminOrigin"), settings.get("previewOrigin")
    if not valid_origin(admin) or not valid_origin(preview) or admin == preview:
        raise SystemExit("Configura dos orígenes HTTPS distintos antes de compilar.")
    files = ["index.html", "config.js", "site-visual.js", "preview-settings.js",
             "preview-bridge.js", "preview-inspector.js", "vendor/supabase.js"]
    for name in files:
        if not (ROOT / name).is_file():
            raise SystemExit(f"Falta el archivo {name}")
    if OUT.exists():
        if not (OUT / MARKER).is_file():
            raise SystemExit("preview-dist existe y no pertenece a este proceso.")
        shutil.rmtree(OUT)
    OUT.mkdir()
    (OUT / MARKER).touch()
    for name in files:
        target = OUT / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / name, target)
    (OUT / "_headers").write_text(
        "/*\n"
        f"  Content-Security-Policy: frame-ancestors {admin}\n"
        "  X-Content-Type-Options: nosniff\n"
        "  Referrer-Policy: no-referrer\n"
        "  X-Robots-Tag: noindex, nofollow\n", encoding="utf-8")
    print(f"Vista previa preparada en {OUT}")


if __name__ == "__main__":
    main()
