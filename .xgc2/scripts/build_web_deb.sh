#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"

# shellcheck disable=SC1090
source "${repo_root}/xgc2/upstream.lock"

package_name="xgc-swarmcanvas-web"
package_distribution="${PACKAGE_DISTRIBUTION:-}"
target_arch="${TARGET_ARCH:-${PACKAGE_ARCHITECTURE:-$(dpkg --print-architecture)}}"
source_dir="${repo_root}"
work_dir="${LICHTBLICK_WEB_BUILD_WORK_DIR:-${repo_root}/.work/web-${package_distribution}-${target_arch}}"
output_dir="${OUTPUT_DIR:-${repo_root}/debs}"

case "${package_distribution}" in
  focal|jammy|noble) ;;
  *) echo "PACKAGE_DISTRIBUTION must be one of: focal, jammy, noble" >&2; exit 2 ;;
esac
case "${target_arch}" in
  amd64|arm64) ;;
  *) echo "TARGET_ARCH must be amd64 or arm64" >&2; exit 2 ;;
esac
[[ "$(dpkg --print-architecture)" == "${target_arch}" ]] || {
  echo "Build host architecture does not match TARGET_ARCH=${target_arch}." >&2
  exit 1
}

product_version="$(sed -n 's/^version:[[:space:]]*//p' "${repo_root}/.xgc2/product.yml" | head -n1)"
package_version="${product_version}~${package_distribution}"
source_date_epoch="${SOURCE_DATE_EPOCH:?build entry must supply the commit timestamp}"

[[ -d "${source_dir}" ]] || { echo "Lichtblick source is missing: ${source_dir}" >&2; exit 1; }
: "${XGC2_SOURCE_SHA:?build entry must supply the source commit}"
[[ "$(node --version)" == "v${LICHTBLICK_NODE_VERSION}" ]]
[[ "$(cd "${source_dir}" && corepack yarn --version)" == "${LICHTBLICK_YARN_VERSION}" ]]

[[ -f /usr/lib/xgc/node_modules/@xgc/xrpc/index.d.cts ]] || { echo "Installed node-xgc-xrpc build dependency is required." >&2; exit 1; }
node - <<'NODE'
const sdk = require("/usr/lib/xgc/node_modules/@xgc/xrpc");
for (const name of ["Diagnostics", "HTTPClient", "createHTTPHost", "createRPCHost", "newInstanceId", "proxyWebSocket"]) {
  if (typeof sdk[name] !== "function") throw new Error(`Installed Node xRPC SDK lacks ${name}`);
}
NODE

# Use a fresh output tree so a previous developer build cannot leak debug
# maps or obsolete chunks into the package, or be overwritten by packaging.
web_root="$(mktemp -d)"
trap 'rm -rf -- "${web_root}"' EXIT
(
  cd "${source_dir}"
  LICHTBLICK_WEB_OUTPUT_DIR="${web_root}" SWARMCANVAS_STANDALONE=0 SWARMCANVAS_SCRIPT_EDITOR=0 XGC_WEB_DEBUG_MAPS=0 corepack yarn web:build:prod
)

[[ -f "${web_root}/index.html" ]] || { echo "Web build did not produce index.html." >&2; exit 1; }

rm -rf -- "${work_dir}"
pkg_root="${work_dir}/package-root"
install -d \
  "${pkg_root}/DEBIAN" \
  "${pkg_root}/etc/xswarmcanvas" \
  "${pkg_root}/usr/bin" \
  "${pkg_root}/usr/lib/xswarmcanvas-web/node/bin" \
  "${pkg_root}/usr/lib/xswarmcanvas-web/web" \
  "${pkg_root}/usr/share/doc/${package_name}" \
  "${pkg_root}/usr/share/xgc2/process-definitions"

# Link only the installed
# SDK, keeping the launcher independent of inherited Node search paths.
install -d "${pkg_root}/usr/lib/xswarmcanvas-web/node_modules/@xgc"
ln -s /usr/lib/xgc/node_modules/@xgc/xrpc \
  "${pkg_root}/usr/lib/xswarmcanvas-web/node_modules/@xgc/xrpc"

cp -a "${web_root}/." "${pkg_root}/usr/lib/xswarmcanvas-web/web/"
# cp -a preserves the private mktemp directory mode. The station runs
# the installed server without root and must be able to read every chunk.
static_dir="${pkg_root}/usr/lib/xswarmcanvas-web/web"
find "${static_dir}" -type d -exec chmod 0755 {} +
find "${static_dir}" -type f -exec chmod 0644 {} +
bash "${script_dir}/install-source.sh" "${static_dir}" web
install -m 0755 "$(command -v node)" \
  "${pkg_root}/usr/lib/xswarmcanvas-web/node/bin/node"
install -m 0755 "${repo_root}/xgc2/launcher/xswarmcanvas-web" \
  "${pkg_root}/usr/bin/xswarmcanvas-web"
install -m 0644 "${repo_root}/xgc2/launcher/xswarmcanvas-web.js" \
  "${pkg_root}/usr/lib/xswarmcanvas-web/xswarmcanvas-web.js"
for module in control-service view-state view-gateway prepare-layout; do
  install -m 0644 "${repo_root}/xgc2/launcher/${module}.cjs" \
    "${pkg_root}/usr/lib/xswarmcanvas-web/${module}.cjs"
done
install -m 0644 "${repo_root}/xgc2/process-definitions/xswarmcanvas-web.json" \
  "${pkg_root}/usr/share/xgc2/process-definitions/xswarmcanvas-web.json"
python3 - \
  "${pkg_root}/usr/lib/xswarmcanvas-web/build-info.json" \
  "${package_version}" \
  "${product_version}" \
  "${package_distribution}" \
  "${target_arch}" \
  "${LICHTBLICK_UPSTREAM_VERSION}" \
  "xgc2" \
  "${XGC2_SOURCE_SHA}" <<'PY'
import json
import pathlib
import sys

(
    output,
    package_version,
    product_version,
    distribution,
    architecture,
    upstream_version,
    upstream_ref,
    upstream_sha,
) = sys.argv[1:]
payload = {
    "schema": "xgc2.lichtblick-web.build.v1",
    "package": "xgc-swarmcanvas-web",
    "entrypoint": "managed",
    "version": package_version,
    "productVersion": product_version,
    "distribution": distribution,
    "architecture": architecture,
    "upstreamVersion": upstream_version,
    "upstreamRef": upstream_ref,
    "upstreamSha": upstream_sha,
}
pathlib.Path(output).write_text(
    json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n",
    encoding="utf-8",
)
PY
install -m 0644 "${repo_root}/xgc2/launcher/web.env" \
  "${pkg_root}/etc/xswarmcanvas/web.env"
install -d -m 0755 "${pkg_root}/usr/share/doc/${package_name}/notices"
install -m 0644 "${repo_root}"/xgc2/notices/* "${pkg_root}/usr/share/doc/${package_name}/notices/"
install -m 0644 "${repo_root}/xgc2/README.md" \
  "${pkg_root}/usr/share/doc/${package_name}/README.md"
install -m 0644 "${repo_root}/xgc2/launcher/reverse-proxy-examples.md" \
  "${pkg_root}/usr/share/doc/${package_name}/reverse-proxy-examples.md"
install -m 0644 "${repo_root}/xgc2/upstream.lock" \
  "${pkg_root}/usr/share/doc/${package_name}/upstream.lock"
bash "${script_dir}/copyright.sh" > "${pkg_root}/usr/share/doc/${package_name}/copyright"
chmod 0644 "${pkg_root}/usr/share/doc/${package_name}/copyright"
if [[ -f /usr/local/LICENSE ]]; then
  install -m 0644 /usr/local/LICENSE \
    "${pkg_root}/usr/share/doc/${package_name}/LICENSE.node"
fi

printf '%s\n' '/etc/xswarmcanvas/web.env' > "${pkg_root}/DEBIAN/conffiles"

install -m 0755 "${script_dir}/web.postinst" "${pkg_root}/DEBIAN/postinst"

cat > "${pkg_root}/DEBIAN/control" <<EOF
Package: ${package_name}
Version: ${package_version}
Section: web
Priority: optional
Architecture: ${target_arch}
Maintainer: XGroundControl Maintainers <apt@xgroundcontrol.com>
Depends: ca-certificates, libc6, libgcc-s1, libstdc++6, node-xgc-xrpc (>= 0.2.1-9~)
Conflicts: xgc2-lichtblick-web
Replaces: xgc2-lichtblick-web
Description: XSwarmCanvas browser-based robotics visualization
 Serves the XSwarmCanvas web application from a command-line HTTP server,
 auto-connects through a same-origin WebSocket proxy, and builds its initial
 layout from a high-level view input on stdin. Hosts the xgc2.lichtblick.v1 control
 service (describe, health and the in-memory desired view) on a
 private Unix socket, and ships its process definition for XGC Core.
EOF

find "${pkg_root}" -exec touch -h -d "@${source_date_epoch}" {} +
(
  cd "${pkg_root}"
  find . -path ./DEBIAN -prune -o -type f -print0 \
    | sort -z | xargs -0 md5sum | sed 's#  \./#  #' > DEBIAN/md5sums
)
chmod 0644 \
  "${pkg_root}/DEBIAN/conffiles" \
  "${pkg_root}/DEBIAN/control" \
  "${pkg_root}/DEBIAN/md5sums"

output_deb="${output_dir}/${package_name}_${package_version}_${target_arch}.deb"
mkdir -p "${output_dir}"
rm -f -- "${output_deb}"
SOURCE_DATE_EPOCH="${source_date_epoch}" \
  dpkg-deb --root-owner-group -Zxz -z9 --build "${pkg_root}" "${output_deb}" >/dev/null

[[ "$(dpkg-deb -f "$output_deb" Maintainer)" == 'XGroundControl Maintainers <apt@xgroundcontrol.com>' ]]
[[ -z "$(dpkg-deb -f "$output_deb" Original-Maintainer)" ]]
dpkg-deb --info "${output_deb}"
sha256sum "${output_deb}"
echo "Web Debian artifact written to ${output_deb}"
