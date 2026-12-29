#!/usr/bin/env bash
set -euo pipefail

# First-party products are installed at build/install-check time, never baked
# into the toolchain image. Third-party build tools remain image-owned.
: "${PACKAGE_DISTRIBUTION:?}"
bash "$(dirname "$0")/product-apt.sh" "$PACKAGE_DISTRIBUTION"
apt-get update
