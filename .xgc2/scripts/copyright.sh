#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
# SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."
for file in NOTICE LICENSING.md LICENSE xgc2/notices/{SOURCE.md,*.txt}; do
  [[ -f "$file" && -s "$file" && ! -L "$file" ]]
  printf '%s\n\n' "$file"
  cat "$file"
  printf '\n'
done
