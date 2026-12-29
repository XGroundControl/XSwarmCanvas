#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
# SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0
set -euo pipefail
dest="${1:?installation directory}"
[[ "${XGC2_SOURCE_SHA:?}" =~ ^[a-f0-9]{40}$ ]]
[[ -s /workspace/source.tar.gz ]]
install -m 0644 /workspace/source.tar.gz "$dest/source.tar.gz"
checksum=$(sha256sum /workspace/source.tar.gz | cut -d' ' -f1)
printf '%s\n' 'XSwarmCanvas source code and per-file licenses' \
  "https://github.com/XGroundControl/XSwarmCanvas/tree/$XGC2_SOURCE_SHA" \
  "SHA256 $checksum  source.tar.gz" 'See LICENSING.md in the archive for file-level terms.' > "$dest/source.txt"
chmod 0644 "$dest/source.txt"
if [[ "${2:-}" == web ]]; then
  python3 - "$dest/index.html" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
html = p.read_text()
if html.count('</head>') != 1:
    raise SystemExit("unexpected application index")
links = ('<link rel="license" type="text/plain" href="source.txt">'
         '<link rel="alternate" type="application/gzip" href="source.tar.gz" title="XSwarmCanvas source code">')
p.write_text(html.replace('</head>', links + '</head>'))
PY
fi
