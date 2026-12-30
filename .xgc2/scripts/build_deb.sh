#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"

# shellcheck disable=SC1090
source "${repo_root}/xgc2/upstream.lock"

package_name="xgc-swarmcanvas"
package_distribution="${PACKAGE_DISTRIBUTION:-}"
target_arch="${TARGET_ARCH:-${PACKAGE_ARCHITECTURE:-$(dpkg --print-architecture)}}"
source_dir="${repo_root}"
work_dir="${LICHTBLICK_BUILD_WORK_DIR:-${repo_root}/.work/build-${package_distribution}-${target_arch}}"
output_dir="${OUTPUT_DIR:-${XGC2_LICHTBLICK_DEB_OUTPUT_DIR:-${repo_root}/debs}}"
maintainer="XGroundControl Maintainers <apt@xgroundcontrol.com>"

case "${package_distribution}" in
  focal|jammy|noble) ;;
  *)
    echo "PACKAGE_DISTRIBUTION must be one of: focal, jammy, noble" >&2
    exit 2
    ;;
esac
case "${target_arch}" in
  amd64) electron_arch=x64 ;;
  arm64) electron_arch=arm64 ;;
  *)
    echo "TARGET_ARCH must be amd64 or arm64" >&2
    exit 2
    ;;
esac

native_arch="$(dpkg --print-architecture)"
if [[ "${native_arch}" != "${target_arch}" ]]; then
  echo "Build environment architecture ${native_arch} does not match TARGET_ARCH=${target_arch}." >&2
  exit 1
fi

if ! command -v node >/dev/null 2>&1 || ! command -v corepack >/dev/null 2>&1; then
  echo "Node.js and Corepack are required." >&2
  exit 1
fi
node_major="$(node --version | sed -E 's/^v([0-9]+).*/\1/')"
if [[ ! "${node_major}" =~ ^[0-9]+$ ]] || (( node_major < LICHTBLICK_NODE_MAJOR )); then
  echo "Node.js >=${LICHTBLICK_NODE_MAJOR} is required; found $(node --version)." >&2
  exit 1
fi
if [[ "$(node --version)" != "v${LICHTBLICK_NODE_VERSION}" ]]; then
  echo "Node.js v${LICHTBLICK_NODE_VERSION} is pinned; found $(node --version)." >&2
  exit 1
fi
if [[ "${USE_SYSTEM_FPM:-}" != true ]]; then
  echo "USE_SYSTEM_FPM=true is required to prevent electron-builder from selecting an architecture-incompatible FPM bundle." >&2
  exit 1
fi
if ! command -v fpm >/dev/null 2>&1; then
  echo "The pinned FPM toolset is required on PATH." >&2
  exit 1
fi
actual_fpm_version="$(fpm --version)"
if [[ "${actual_fpm_version}" != "${LICHTBLICK_FPM_VERSION}" ]]; then
  echo "FPM ${LICHTBLICK_FPM_VERSION} is pinned; found ${actual_fpm_version}." >&2
  exit 1
fi

product_file="${repo_root}/.xgc2/product.yml"
if [[ ! -f "${product_file}" ]]; then
  echo "Missing product metadata: ${product_file}" >&2
  exit 1
fi
XSWARMCANVAS_VERSION="$(node -p "require('${source_dir}/package.json').version")"
if [[ ! "${XSWARMCANVAS_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid XSwarmCanvas package.json version: ${XSWARMCANVAS_VERSION}." >&2
  exit 1
fi
product_version="$(sed -n 's/^version:[[:space:]]*//p' "${product_file}" | head -n 1)"
case "${product_version}" in
  "${XSWARMCANVAS_VERSION}-"*) package_revision="${product_version#${XSWARMCANVAS_VERSION}-}" ;;
  *)
    echo "Product version ${product_version} must be ${XSWARMCANVAS_VERSION}-<revision>." >&2
    exit 1
    ;;
esac
if [[ ! "${package_revision}" =~ ^[1-9][0-9]*$ ]]; then
  echo "Invalid Debian package revision in product version: ${product_version}." >&2
  exit 1
fi
package_version="${product_version}~${package_distribution}"

: "${XGC2_SOURCE_SHA:?build entry must supply the source commit}"

upstream_package_manager="$(node -p "require('${source_dir}/package.json').packageManager")"
case "${upstream_package_manager}" in
  "yarn@${LICHTBLICK_YARN_VERSION}"|"yarn@${LICHTBLICK_YARN_VERSION}+"*) ;;
  *)
    echo "Upstream packageManager ${upstream_package_manager} does not match yarn@${LICHTBLICK_YARN_VERSION}." >&2
    exit 1
    ;;
esac
node - "${source_dir}/package.json" "${LICHTBLICK_NODE_VERSION}" <<'NODE'
const packageJson = require(process.argv[2]);
const pinned = process.argv[3].split(".").map(Number);
const engine = String(packageJson.engines?.node ?? "");
const match = /^\s*>=\s*(\d+)(?:\.(\d+))?(?:\.(\d+))?\s*$/.exec(engine);
if (match == null) {
  throw new Error(`unsupported engines.node constraint: ${JSON.stringify(engine)}`);
}
const minimum = [Number(match[1]), Number(match[2] ?? 0), Number(match[3] ?? 0)];
for (let index = 0; index < 3; index++) {
  if (pinned[index] > minimum[index]) process.exit(0);
  if (pinned[index] < minimum[index]) {
    throw new Error(`pinned Node ${pinned.join(".")} is below engines.node ${engine}`);
  }
}
NODE

actual_yarn_version="$(cd "${source_dir}" && corepack yarn --version)"
if [[ "${actual_yarn_version}" != "${LICHTBLICK_YARN_VERSION}" ]]; then
  echo "Yarn version ${actual_yarn_version} does not match ${LICHTBLICK_YARN_VERSION}." >&2
  exit 1
fi

export CI=true SWARMCANVAS_SCRIPT_EDITOR=0
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:?build entry must supply the commit timestamp}"
export YARN_ENABLE_IMMUTABLE_INSTALLS=true

[[ -f /usr/lib/xgc/node_modules/@xgc/xrpc/index.d.cts ]] || { echo "Installed node-xgc-xrpc build dependency is required." >&2; exit 1; }
node - <<'NODE'
const sdk = require("/usr/lib/xgc/node_modules/@xgc/xrpc");
for (const name of ["Diagnostics", "HTTPClient"]) {
  if (typeof sdk[name] !== "function") throw new Error(`Installed Node xRPC SDK lacks ${name}`);
}
NODE

resolved_work_dir="$(realpath -m -- "${work_dir}")"
resolved_source_parent="$(dirname "$(realpath -m -- "${source_dir}")")"
case "${resolved_work_dir}" in
  /|"${HOME:-/__xgc2_no_home__}"|"${repo_root}"|"$(realpath -m -- "${source_dir}")"|"$(realpath -m -- "${output_dir}")")
    echo "Refusing unsafe build work directory: ${resolved_work_dir}" >&2
    exit 1
    ;;
esac
case "${resolved_work_dir}" in
  "${repo_root}/.work/"*|"${resolved_source_parent}/"*) ;;
  *)
    echo "Build work directory must be inside ${repo_root}/.work or ${resolved_source_parent}." >&2
    exit 1
    ;;
esac

rm -rf -- "${source_dir}/dist" "${source_dir}/desktop/.webpack" "${resolved_work_dir}"
work_dir="${resolved_work_dir}"
mkdir -p "${work_dir}" "${output_dir}"

(
  cd "${source_dir}"
  corepack yarn install --immutable
  corepack yarn desktop:build:prod
  corepack yarn package --linux deb "--${electron_arch}"
)

mapfile -t upstream_debs < <(
  find "${source_dir}/dist" -maxdepth 1 -type f -name '*.deb' -print | sort
)
matching_debs=()
for deb in "${upstream_debs[@]}"; do
  if [[ "$(dpkg-deb -f "${deb}" Architecture)" == "${target_arch}" ]]; then
    matching_debs+=("${deb}")
  fi
done
if (( ${#matching_debs[@]} != 1 )); then
  echo "Expected exactly one upstream ${target_arch} Deb; found ${#matching_debs[@]}." >&2
  printf '%s\n' "${upstream_debs[@]}" >&2
  exit 1
fi

upstream_deb="${matching_debs[0]}"
if [[ "$(dpkg-deb -f "${upstream_deb}" Package)" != "xswarmcanvas" ]]; then
  echo "Unexpected upstream package name in ${upstream_deb}." >&2
  exit 1
fi
if [[ "$(dpkg-deb -f "${upstream_deb}" Version)" != "${XSWARMCANVAS_VERSION}" ]]; then
  echo "Unexpected upstream package version in ${upstream_deb} (expected ${XSWARMCANVAS_VERSION})." >&2
  exit 1
fi

pkg_root="${work_dir}/package-root"
dpkg-deb --raw-extract "${upstream_deb}" "${pkg_root}"
node "${source_dir}/desktop/integration-test/verify-archive.cjs" \
  "$(realpath "${pkg_root}/opt/XSwarmCanvas/resources/app.asar")"

# electron-builder produces one XML element and one desktop MIME token per
# extension. Merge the two ULog globs under their single registered type.
python3 - "$pkg_root" "$source_dir/packages/suite-desktop/src/linuxFileAssociations.json" <<'PY'
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

share = Path(sys.argv[1]) / "usr/share"
xml = share / "mime/packages/xswarmcanvas.xml"
desktop = share / "applications/xswarmcanvas.desktop"
associations = json.loads(Path(sys.argv[2]).read_bytes())
types = [entry["mimeType"] for entry in associations]
ns = "http://www.freedesktop.org/standards/shared-mime-info"
ET.register_namespace("", ns)
tree = ET.parse(xml)
root = tree.getroot()
nodes = {}
if len(root) != len(associations):
    raise SystemExit("Missing desktop association")
for row, node in zip(associations, list(root)):
    mime = row["mimeType"]
    globs = node.findall("{%s}glob" % ns)
    if node.get("type") != mime or len(globs) != 1 or globs[0].get("pattern") != "*." + row["ext"]:
        raise SystemExit("Desktop MIME glob differs from the selected file type")
    if mime in nodes:
        nodes[mime].append(globs[0])
        root.remove(node)
    else:
        nodes[mime] = node
tree.write(xml, encoding="utf-8", xml_declaration=True)
lines = desktop.read_text().splitlines()
protocols = ["x-scheme-handler/xswarmcanvas", "x-scheme-handler/lichtblick"]
registration = "MimeType=" + ";".join(types + protocols) + ";"
if lines.count(registration) != 1:
    raise SystemExit("Unexpected desktop handler list")
lines[lines.index(registration)] = "MimeType=" + ";".join(list(nodes) + protocols) + ";"
desktop.write_text("\n".join(lines) + "\n")
PY

# APT owns package updates.
for updater_file in \
  "${pkg_root}/opt/XSwarmCanvas/resources/package-type" \
  "${pkg_root}/opt/XSwarmCanvas/resources/app-update.yml"; do
  if [[ ! -f "${updater_file}" ]]; then
    echo "Expected upstream updater marker is missing: ${updater_file}" >&2
    exit 1
  fi
  rm -f -- "${updater_file}"
done

for maintainer_script in postinst postrm; do
  if [[ ! -x "${pkg_root}/DEBIAN/${maintainer_script}" ]]; then
    echo "Upstream ${maintainer_script} is missing or not executable." >&2
    exit 1
  fi
done
cp -a "${pkg_root}/DEBIAN/postrm" "${work_dir}/postrm.upstream"
find "${pkg_root}/DEBIAN" -maxdepth 1 -type f \
  ! -name control ! -name md5sums ! -name postrm -print0 \
  | sort -z \
  | xargs -0 sha256sum > "${work_dir}/maintainer-scripts.before.sha256"

# FPM packages this project directly. Stop if another distributor is declared.
for field in Maintainer Vendor; do
  [[ "$(dpkg-deb -f "$upstream_deb" "$field")" == "$maintainer" ]] || {
    echo "Review the generated $field before repackaging." >&2
    exit 1
  }
done
[[ -z "$(dpkg-deb -f "$upstream_deb" Original-Maintainer)" ]] || {
  echo "Review the original package attribution before repackaging." >&2
  exit 1
}
awk \
  -v package_name="${package_name}" \
  -v package_version="${package_version}" '
    BEGIN { conflicts_seen = replaces_seen = 0 }
    /^Package:/ { print "Package: " package_name; next }
    /^Version:/ { print "Version: " package_version; next }
    /^Provides:/ { next }
    /^Conflicts:/ { print "Conflicts: xgc2-lichtblick"; conflicts_seen = 1; next }
    /^Replaces:/ { print "Replaces: xgc2-lichtblick"; replaces_seen = 1; next }
    /^Depends:/ {
      depends_value = $0
      sub(/^Depends:[[:space:]]*/, "", depends_value)
      dependency_count = split(depends_value, dependencies, /,[[:space:]]*/)
      rewritten_depends = "Depends:"
      alsa_seen = 0
      for (dep_index = 1; dep_index <= dependency_count; dep_index++) {
        dependency = dependencies[dep_index]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", dependency)
        if (dependency ~ /^libasound2([[:space:]]*\([^)]*\))?$/) {
          # Require a versioned ALSA provider, including the Noble t64 package.
          dependency = "libasound2 (>= 1.0.16)"
          alsa_seen = 1
        }
        rewritten_depends = rewritten_depends (dep_index == 1 ? " " : ", ") dependency
      }
      if (!alsa_seen) {
        rewritten_depends = rewritten_depends (dependency_count ? ", " : " ") "libasound2 (>= 1.0.16)"
      }
      print rewritten_depends
      next
    }
    /^Description:/ {
      if (!conflicts_seen) print "Conflicts: xgc2-lichtblick"
      if (!replaces_seen) print "Replaces: xgc2-lichtblick"
      print
      next
    }
    { print }
  ' "${pkg_root}/DEBIAN/control" > "${pkg_root}/DEBIAN/control.new"
mv "${pkg_root}/DEBIAN/control.new" "${pkg_root}/DEBIAN/control"
chmod 0644 "${pkg_root}/DEBIAN/control"

# Refresh only this application's handlers. Never set a user's default application.
{
  cat "$work_dir/postrm.upstream"
  cat <<'CLEANUP'

if [ "$1" = remove ] || [ "$1" = purge ]; then
    if [ "$(readlink /usr/bin/xswarmcanvas)" = /opt/XSwarmCanvas/xswarmcanvas ]; then
        rm -f /usr/bin/xswarmcanvas
    fi
    if command -v update-mime-database >/dev/null 2>&1; then
        update-mime-database /usr/share/mime || echo "Could not refresh the MIME database" >&2
    fi
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database /usr/share/applications || echo "Could not refresh the desktop database" >&2
    fi
fi
CLEANUP
} > "$work_dir/postrm.expected"
install -m 0755 "$work_dir/postrm.expected" "$pkg_root/DEBIAN/postrm"
if ! cmp -s "${pkg_root}/DEBIAN/postrm" "${work_dir}/postrm.expected"; then
  echo "postrm differs from the audited upstream-plus-cleanup form." >&2
  exit 1
fi

doc_dir="${pkg_root}/usr/share/doc/${package_name}"
# electron-builder uses the executable identity. Only the Debian package
# and its documentation directory belong to the APT namespace.
if [[ -d "${pkg_root}/usr/share/doc/xswarmcanvas" ]]; then
  mv "${pkg_root}/usr/share/doc/xswarmcanvas" "${doc_dir}"
fi
mkdir -p "${doc_dir}"
gzip -dc "$doc_dir/changelog.gz" | grep -F " -- $maintainer  " >/dev/null || {
  echo "Unexpected FPM changelog contact." >&2
  exit 1
}
install -d -m 0755 "${doc_dir}/notices"
install -m 0644 "${repo_root}"/xgc2/notices/* "${doc_dir}/notices/"
install -m 0644 "${repo_root}/xgc2/README.md" "${doc_dir}/README.md"
install -m 0644 "${repo_root}/xgc2/upstream.lock" "${doc_dir}/upstream.lock"
install -m 0644 "${source_dir}/LICENSE" "${doc_dir}/LICENSE.upstream"
bash "${script_dir}/copyright.sh" > "${doc_dir}/copyright"
chmod 0644 "${doc_dir}/copyright"
bash "${script_dir}/install-source.sh" "${doc_dir}"

(
  cd "${pkg_root}"
  find . -path ./DEBIAN -prune -o -type f -print0 \
    | sort -z \
    | xargs -0 md5sum \
    | sed 's#  \./#  #' > DEBIAN/md5sums
)
chmod 0644 "${pkg_root}/DEBIAN/md5sums"

find "${pkg_root}/DEBIAN" -maxdepth 1 -type f \
  ! -name control ! -name md5sums ! -name postrm -print0 \
  | sort -z \
  | xargs -0 sha256sum > "${work_dir}/maintainer-scripts.after.sha256"
if ! cmp -s \
  "${work_dir}/maintainer-scripts.before.sha256" \
  "${work_dir}/maintainer-scripts.after.sha256"; then
  echo "A maintainer script changed while repackaging the upstream Deb." >&2
  exit 1
fi

if [[ ! -f "${pkg_root}/opt/XSwarmCanvas/LICENSE.electron.txt" ]] ||
   [[ ! -f "${pkg_root}/opt/XSwarmCanvas/LICENSES.chromium.html" ]]; then
  echo "Upstream Electron/Chromium license files are missing from the package." >&2
  exit 1
fi
for doc_file in README.md upstream.lock LICENSE.upstream copyright; do
  if [[ ! -f "${doc_dir}/${doc_file}" ]]; then
    echo "Required package documentation is missing: ${doc_file}" >&2
    exit 1
  fi
done

find "${pkg_root}" -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +

output_deb="${output_dir}/${package_name}_${package_version}_${target_arch}.deb"
rm -f -- "${output_deb}"
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}" \
  dpkg-deb --root-owner-group -Zxz -z9 --build "${pkg_root}" "${output_deb}" >/dev/null

[[ "$(dpkg-deb -f "${output_deb}" Package)" == "${package_name}" ]]
[[ "$(dpkg-deb -f "${output_deb}" Version)" == "${package_version}" ]]
[[ "$(dpkg-deb -f "${output_deb}" Architecture)" == "${target_arch}" ]]
[[ "$(dpkg-deb -f "${output_deb}" Maintainer)" == "${maintainer}" ]]
[[ "$(dpkg-deb -f "$output_deb" Vendor)" == "$maintainer" ]]
[[ -z "$(dpkg-deb -f "$output_deb" Original-Maintainer)" ]]
[[ -z "$(dpkg-deb -f "${output_deb}" Provides)" ]]
for relation in Conflicts Replaces; do
  [[ "$(dpkg-deb -f "${output_deb}" "${relation}")" == "xgc2-lichtblick" ]]
done
package_depends="$(dpkg-deb -f "${output_deb}" Depends)"
if [[ ",${package_depends// /}," != *",libasound2(>=1.0.16),"* ]]; then
  echo "Debian artifact must require a versioned, real ALSA libasound2 provider." >&2
  exit 1
fi
dpkg-deb --info "${output_deb}"
sha256sum "${output_deb}"
echo "Debian artifact written to ${output_deb}"
