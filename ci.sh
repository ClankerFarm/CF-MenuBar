#!/bin/zsh
# SPDX-License-Identifier: PolyForm-Strict-1.0.0
# Copyright (c) 2026 ClankerFarm

set -euo pipefail
cd "$(dirname "$0")"

echo "▸ Checking repository hygiene…"
/usr/bin/python3 - <<'PY'
import os, re, sys

root = "."
bad_pat = re.compile(r"vorss|3D485NHW29|Pedro\s+Gomes|\bCaldis\b|com\.caldis|Pearcleaner|alienator88|CF-MenuBar", re.I)
url_pat = re.compile(r"https?://[^\s\"'\''\)>\]`]+")

allowed_url_prefixes = (
    "https://github.com/ClankerFarm/ClankerBar",
    "https://api.github.com/repos/ClankerFarm/ClankerBar",
    "https://api.github.com/repos/\\(repository",
    "https://raw.githubusercontent.com/ClankerFarm/ClankerBar/",
    "https://speed.cloudflare.com",
    "https://lrclib.net/",
    "https://musicbrainz.org/",
    "https://formulae.brew.sh/",
    "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh",
    "https://claude.ai/download",
    "https://code.claude.com/",
    "https://example.invalid",
    "https://github.com/dloebl/cgif",
    "https://github.com/lwouis/alt-tab-macos/",
)

skip_dirs = {".git", ".build", "build", "dist"}
errors = []

for dp, dirnames, fs in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in skip_dirs]
    for f in fs:
        fp = os.path.join(dp, f)
        rel = os.path.relpath(fp, root)
        if rel == "ci.sh":
            continue
        try:
            text = open(fp, "r", errors="ignore").read()
        except Exception:
            continue
        for i, line in enumerate(text.splitlines(), 1):
            if bad_pat.search(line):
                errors.append(f"Forbidden brand/team match at {rel}:{i}: {line.strip()[:100]}")
        if rel.startswith("Sources/"):
            for m in url_pat.finditer(text):
                u = m.group(0).rstrip(".,;:")
                if not u.startswith(allowed_url_prefixes):
                    errors.append(f"Unapproved URL in {rel}: {u}")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("✓ Repository checks passed.")
PY

echo "▸ Building ClankerBar…"
./build.sh

echo "▸ Verifying signed bundle…"
codesign --verify --deep --strict "build/stage/ClankerBar.app"
echo "✓ ClankerBar.app verified."
