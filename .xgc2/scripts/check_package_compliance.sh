#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
deb_dir=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deb-dir) deb_dir="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

cd "${repo_root}"

# The compliance suite exercises packing before either workflow builds a Deb.
command -v zstd >/dev/null || { echo "Package compliance requires zstd on the runner." >&2; exit 1; }

required_files=(
  xgc2/README.md xgc2/upstream.lock .xgc2/product.yml
  LICENSE NOTICE LICENSING.md package.json desktop/integration-test/verify-archive.cjs
  .xgc2/scripts/copyright.sh .xgc2/scripts/install-source.sh .xgc2/scripts/product-apt.sh
  .xgc2/scripts/sdk-version.sh
  .xgc2/scripts/build_deb.sh .xgc2/scripts/build_deb_in_docker.sh
  .xgc2/scripts/build_web_deb.sh .xgc2/scripts/check_package_compliance.sh
  .xgc2/scripts/web.postinst
  .xgc2/scripts/smoke_test_installed.sh .xgc2/scripts/smoke_test_web_installed.sh
  .xgc2/scripts/xgc2_artifact_manifest.py
  .github/workflows/apt-ci.yml .github/workflows/ci-bootstrap-gate.yml
  .github/workflows/apt-release.yml xgc2/tests/test_artifact_manifest.py
  xgc2/tests/test_lichtblick_web.js xgc2/launcher/web.env
  xgc2/launcher/reverse-proxy-examples.md xgc2/launcher/xswarmcanvas-web
  xgc2/launcher/xswarmcanvas-web.js xgc2/launcher/prepare-layout.cjs
  xgc2/launcher/control-service.cjs xgc2/launcher/view-state.cjs
  xgc2/desktop/managed-storage.cjs xgc2/desktop/startup-input.cjs
  xgc2/launcher/view-gateway.cjs xgc2/process-definitions/xswarmcanvas-web.json
  xgc2/contracts/startup-input.schema.json xgc2/contracts/view-v1.md
  xgc2/tests/test_prepared_layout.cjs xgc2/launcher/testdata/frozen-layouts.json
)
for file in "${required_files[@]}"; do
  [[ -f "${file}" ]] || { echo "Missing required file: ${file}" >&2; exit 1; }
done
python3 - <<'PY'
import json
from pathlib import Path

import yaml

contact = {"name": "XGroundControl Maintainers", "email": "apt@xgroundcontrol.com"}
if json.loads(Path("package.json").read_bytes()).get("author") != contact:
    raise SystemExit("Unexpected application package contact")
revision = "6bd5d639a1d6c55d7ce2dbd4b5a801a04125d28a"
actions = "XGroundControl/xgc-ci-actions/.github/"
gate = actions + "workflows/reusable-check-ci-bootstrap.yml@" + revision
reader = actions + "actions/apt-reader@" + revision
for name in ("ci-bootstrap-gate", "apt-ci", "apt-release"):
    path = Path(".github/workflows") / (name + ".yml")
    doc = yaml.safe_load(path.read_bytes())
    if not isinstance(doc, dict) or doc.get("permissions") != {"contents": "read"}:
        raise SystemExit(f"{path}: expected read-only repository permissions")
    jobs = doc["jobs"]
    if name == "ci-bootstrap-gate":
        if jobs != {"check": {"uses": gate}}:
            raise SystemExit(f"{path}: expected the approved bootstrap workflow")
        continue
    for job in jobs.values():
        if job.get("permissions", doc["permissions"]) != {"contents": "read"}:
            raise SystemExit(f"{path}: unexpected job permissions")
    steps = jobs["deb-build-and-smoke"]["steps"]
    shared = [s["uses"] for s in steps if "uses" in s and not s["uses"].startswith("actions/")]
    if shared != [reader]:
        raise SystemExit(f"{path}: expected the approved public archive check")
PY
for notice_file in scope.json LicenseRef-XGC-NonCommercial-1.0.txt SOURCE.md Apache-2.0.txt Inter-OFL-1.1.txt PlexMono-OFL-1.1.txt braces-LICENSE.txt; do
  [[ -s "xgc2/notices/${notice_file}" ]] || { echo "Missing or empty notice file: xgc2/notices/${notice_file}" >&2; exit 1; }
done
cmp -s patches/braces/LICENSE xgc2/notices/braces-LICENSE.txt || {
  echo "xgc2/notices/braces-LICENSE.txt must match patches/braces/LICENSE." >&2
  exit 1
}

sh -n .xgc2/scripts/web.postinst
for script in .xgc2/scripts/*.sh; do
  [[ -x "${script}" ]] || { echo "Script is not executable: ${script}" >&2; exit 1; }
  bash -n "${script}"
done

# shellcheck disable=SC1091
source xgc2/upstream.lock
[[ "${LICHTBLICK_UPSTREAM_REPOSITORY}" == "https://github.com/lichtblick-suite/lichtblick.git" ]]
[[ "${LICHTBLICK_UPSTREAM_REF}" == "refs/tags/v${LICHTBLICK_UPSTREAM_VERSION}" ]]
[[ "${LICHTBLICK_UPSTREAM_SHA}" =~ ^[0-9a-f]{40}$ ]]
[[ "${LICHTBLICK_UPSTREAM_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_BUILD_IMAGE_TAG}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_NODE_MAJOR}" =~ ^[0-9]+$ ]] && (( LICHTBLICK_NODE_MAJOR >= 20 ))
[[ "${LICHTBLICK_NODE_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_YARN_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][0-9A-Za-z.-]+)?$ ]]
[[ "${LICHTBLICK_FPM_RELEASE}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_FPM_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_FPM_RUBY_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "${LICHTBLICK_FPM_AMD64_ARCHIVE}" == \
  "fpm-${LICHTBLICK_FPM_VERSION}-ruby-${LICHTBLICK_FPM_RUBY_VERSION}-linux-amd64.7z" ]]
[[ "${LICHTBLICK_FPM_ARM64_ARCHIVE}" == \
  "fpm-${LICHTBLICK_FPM_VERSION}-ruby-${LICHTBLICK_FPM_RUBY_VERSION}-linux-arm64v8.7z" ]]
[[ "${LICHTBLICK_FPM_AMD64_SHA256}" =~ ^[0-9a-f]{64}$ ]]
[[ "${LICHTBLICK_FPM_ARM64_SHA256}" =~ ^[0-9a-f]{64}$ ]]
[[ "${LICHTBLICK_FPM_RELEASE}" == 2.2.1 ]]
[[ "${LICHTBLICK_FPM_VERSION}" == 1.17.0 ]]
[[ "${LICHTBLICK_FPM_RUBY_VERSION}" == 3.4.3 ]]
grep -Fq 'ghcr.io/xgc-team/xgc2-images/xgc2-build-${distribution}-dev:${LICHTBLICK_BUILD_IMAGE_TAG}' \
  .xgc2/scripts/build_deb_in_docker.sh
grep -Fq 'export USE_SYSTEM_FPM=true' .xgc2/scripts/build_deb_in_docker.sh
grep -Fq 'fpm --version' .xgc2/scripts/build_deb_in_docker.sh
grep -Fq 'electron-builder-binaries/releases/download' \
  .xgc2/scripts/build_deb_in_docker.sh
grep -Fq 'sha256sum --check --strict' .xgc2/scripts/build_deb_in_docker.sh
grep -Fq 'bsdtar -xf' .xgc2/scripts/build_deb_in_docker.sh
if grep -Eq 'apt-get -o Acquire::Retries=5 update|nodejs\.org/dist' \
    .xgc2/scripts/build_deb_in_docker.sh; then
  echo "Use the pinned image for distribution packages and Node." >&2
  exit 1
fi

# libasound2 is a virtual package on Noble. Keep both the replacement and
# fallback relationship versioned so the unversioned OSS shim cannot satisfy
# the desktop package. This source-level guard catches release-time rewrites
# before the six expensive package builds start.
alsa_relation_count="$(grep -Foc 'libasound2 (>= 1.0.16)' .xgc2/scripts/build_deb.sh || true)"
if [[ "${alsa_relation_count}" != 2 ]]; then
  echo "build_deb.sh must emit the versioned libasound2 relationship in both paths." >&2
  exit 1
fi

XSWARMCANVAS_VERSION="$(node -p "require('./package.json').version")"
if [[ ! "${XSWARMCANVAS_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid XSwarmCanvas package.json version: ${XSWARMCANVAS_VERSION}." >&2
  exit 1
fi
product_version="$(sed -n 's/^version:[[:space:]]*//p' .xgc2/product.yml | head -n 1)"
case "${product_version}" in
  "${XSWARMCANVAS_VERSION}-"*) product_revision="${product_version#${XSWARMCANVAS_VERSION}-}" ;;
  *)
    echo "Product version ${product_version} must be ${XSWARMCANVAS_VERSION}-<revision>." >&2
    exit 1
    ;;
esac
if [[ ! "${product_revision}" =~ ^[1-9][0-9]*$ ]]; then
  echo "Invalid product package revision: ${product_revision}." >&2
  exit 1
fi
if ! awk '
  /^apt:[[:space:]]*$/ { in_apt = 1; next }
  in_apt && /^[^[:space:]]/ { exit(found ? 0 : 1) }
  in_apt && /^[[:space:]]+depends:[[:space:]]*$/ { in_depends = 1; next }
  in_depends && /^[[:space:]]*-[[:space:]]*libasound2[[:space:]]*$/ { found = 1 }
  END { exit(found ? 0 : 1) }
' .xgc2/product.yml; then
  echo "apt.depends must include libasound2." >&2
  exit 1
fi

apt_version_for() {
  local distribution="$1"
  awk -v distribution="${distribution}" '
    /^release:[[:space:]]*$/ { in_release = 1; next }
    in_release && /^  apt_versions:[[:space:]]*$/ { in_versions = 1; next }
    in_versions && $0 ~ "^    " distribution ":[[:space:]]*" {
      sub("^    " distribution ":[[:space:]]*", "")
      print
      exit
    }
    in_versions && !/^    / { exit }
  ' .xgc2/product.yml
}

for distribution in focal jammy noble; do
  expected="${product_version}~${distribution}"
  actual="$(apt_version_for "${distribution}")"
  if [[ "${actual}" != "${expected}" ]]; then
    echo "release.apt_versions.${distribution} must be ${expected}; found ${actual:-<missing>}." >&2
    exit 1
  fi
done

# A failing git (for example an untrusted bind-mounted checkout) must fail the
# check instead of reporting that nothing is tracked.
tracked_artifacts="$(git ls-files -- \
      ':(glob)**/.work/**' ':(glob)**/.ci/**' ':(glob)**/debs/**' \
      ':(glob)**/node_modules/**' ':(glob)**/*.deb')"
if [[ -n "${tracked_artifacts}" ]]; then
  echo "Generated build or upstream source artifacts are tracked." >&2
  printf '%s\n' "${tracked_artifacts}" >&2
  exit 1
fi
if grep -REn --exclude=check_package_compliance.sh 'apt@example\.com|StrictHostKeyChecking=(no|accept-new)' .xgc2 .github/workflows/apt-*.yml xgc2/launcher; then
  echo "Placeholder maintainer or insecure SSH host-key policy found." >&2
  exit 1
fi

verify_source() {
  local root="$1" digest revision
  [[ -s "$root/source.tar.gz" && -s "$root/source.txt" ]]
  revision="$(git rev-parse HEAD)"
  digest="$(sha256sum "$root/source.tar.gz" | cut -d' ' -f1)"
  grep -Fxq "https://github.com/XGroundControl/XSwarmCanvas/tree/$revision" "$root/source.txt"
  grep -Fxq "SHA256 $digest  source.tar.gz" "$root/source.txt"
  gzip -dc "$root/source.tar.gz" | cmp -s - <(git archive "$revision") || {
    echo "Bundled source differs from the selected release." >&2
    exit 1
  }
}

validate_deb() {
  local deb="$1"
  local package version architecture maintainer relation value distribution control_dir contents_file
  package="$(dpkg-deb -f "${deb}" Package)"
  version="$(dpkg-deb -f "${deb}" Version)"
  architecture="$(dpkg-deb -f "${deb}" Architecture)"
  maintainer="$(dpkg-deb -f "${deb}" Maintainer)"
  [[ "${package}" == xgc-swarmcanvas || "${package}" == xgc-swarmcanvas-web ]]
  [[ "${architecture}" == amd64 || "${architecture}" == arm64 ]]
  [[ "$maintainer" == 'XGroundControl Maintainers <apt@xgroundcontrol.com>' ]]
  [[ -z "$(dpkg-deb -f "$deb" Original-Maintainer)" ]]
  if [[ "$package" == xgc-swarmcanvas ]]; then
    [[ "$(dpkg-deb -f "$deb" Vendor)" == "$maintainer" ]]
  else
    [[ -z "$(dpkg-deb -f "$deb" Vendor)" ]]
  fi
  distribution="${version##*~}"
  [[ "${distribution}" == focal || "${distribution}" == jammy || "${distribution}" == noble ]]
  [[ "${version}" == "${product_version}~${distribution}" ]]
  local retired=xgc2-lichtblick
  if [[ "${package}" == xgc-swarmcanvas-web ]]; then retired=xgc2-lichtblick-web; fi
  [[ -z "$(dpkg-deb -f "${deb}" Provides)" ]]
  for relation in Conflicts Replaces; do
    [[ "$(dpkg-deb -f "${deb}" "${relation}")" == "${retired}" ]]
  done
  value="$(dpkg-deb -f "${deb}" Depends)"
  if [[ "$package" == xgc-swarmcanvas-web ]]; then
    [[ ",${value// /}," == *",node-xgc-xrpc(>=0.2.1-9~),"* ]]
  else
    local suggested
    suggested="$(dpkg-deb -f "$deb" Suggests)"
    [[ ",${suggested// /}," == *",node-xgc-xrpc(>=0.2.1-9~),"* ]]
    if dpkg-deb -f "$deb" Pre-Depends Depends Recommends | grep -Eq '(^|[:,|])[[:space:]]*node-xgc2?-xrpc([[:space:],:(]|$)'; then
      echo "Standalone Desktop must not pull the managed SDK." >&2
      exit 1
    fi
  fi
  if printf '%s\\n' "$value" | grep -Eq '(^|[,|])[[:space:]]*xgc2?-storage([[:space:],:(]|$)'; then
    echo "The supervised storage provider is not a local application dependency." >&2
    exit 1
  fi
  if [[ "${package}" == xgc-swarmcanvas ]]; then
    value="$(dpkg-deb -f "${deb}" Depends)"
    [[ ",${value// /}," == *",libasound2(>=1.0.16),"* ]]
    for dependency in libgtk-3-0 libnotify4 libnss3 libxtst6 xdg-utils libatspi2.0-0 libdrm2 libgbm1 libxcb-dri3-0; do
      value="$(dpkg-deb -f "${deb}" Depends)"
      [[ ",${value// /}," == *",${dependency},"* ]]
    done
    control_dir="$(mktemp -d)"
    dpkg-deb --control "${deb}" "${control_dir}"
    [[ -x "${control_dir}/postinst" && -x "${control_dir}/postrm" ]]
    grep -Fq "/opt/XSwarmCanvas/xswarmcanvas" "${control_dir}/postinst"
    grep -Fq "/usr/bin/xswarmcanvas" "${control_dir}/postinst"
    grep -Fq 'rm -f /usr/bin/xswarmcanvas' "${control_dir}/postrm"
    contents_file="${control_dir}/contents"
    dpkg-deb --contents "${deb}" > "${contents_file}"
    # Compare the exact icon sizes and paths with the product metadata.
    sed -nE 's|^  - (/usr/share/icons/hicolor/[^ ]+/apps/xswarmcanvas\.png)$|\1|p' \
      .xgc2/product.yml | LC_ALL=C sort > "${control_dir}/icons.expected"
    awk '$NF ~ /^\.\/usr\/share\/icons\/hicolor\/[^/]+\/apps\/xswarmcanvas\.png$/ {
      print substr($NF, 2)
    }' "${contents_file}" | LC_ALL=C sort > "${control_dir}/icons.actual"
    [[ -s "${control_dir}/icons.expected" ]]
    diff -u "${control_dir}/icons.expected" "${control_dir}/icons.actual"
    grep -Fq './opt/XSwarmCanvas/LICENSE.electron.txt' "${contents_file}"
    grep -Fq './opt/XSwarmCanvas/LICENSES.chromium.html' "${contents_file}"
    if grep -Eq '\./opt/XSwarmCanvas/resources/(package-type|app-update\.yml)$' "${contents_file}"; then
      echo "Electron self-update metadata remains in ${deb}." >&2
      exit 1
    fi
    for doc_file in README.md upstream.lock LICENSE.upstream copyright; do
      grep -Fq "./usr/share/doc/xgc-swarmcanvas/${doc_file}" "${contents_file}"
    done
    mkdir -p "${control_dir}/extract"
    dpkg-deb --fsys-tarfile "$deb" | tar -xf - -C "$control_dir/extract" \
      ./usr/share/doc/xgc-swarmcanvas ./opt/XSwarmCanvas/resources/app.asar \
      ./usr/share/mime/packages/xswarmcanvas.xml ./usr/share/applications/xswarmcanvas.desktop
    python3 - "$control_dir/extract/usr/share" <<'PY'
import configparser
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

share = Path(sys.argv[1])
expected = {
    "application/x-rosbag": ["*.bag"],
    "application/x-mcap": ["*.mcap"],
    "application/x-px4-ulog": ["*.ulg", "*.ulog"],
    "application/x-foxglove-extension": ["*.foxe"],
}
xml = ET.parse(share / "mime/packages/xswarmcanvas.xml").getroot()
ns = "{http://www.freedesktop.org/standards/shared-mime-info}"
actual = {}
for node in xml:
    if node.tag != ns + "mime-type" or node.get("type") in actual:
        raise SystemExit("Invalid or duplicate shared MIME type")
    if any(child.tag not in (ns + "glob", ns + "icon") for child in node):
        raise SystemExit("Unexpected MIME matching rule")
    actual[node.get("type")] = sorted(glob.get("pattern") for glob in node.findall(ns + "glob"))
if actual != expected:
    raise SystemExit("Desktop package must register exactly the supported file extensions")
document = configparser.ConfigParser(interpolation=None)
document.read(share / "applications/xswarmcanvas.desktop")
entry = document["Desktop Entry"]
if entry["Exec"] != "/opt/XSwarmCanvas/xswarmcanvas -- %U":
    raise SystemExit("Desktop operands must be separate from application flags")
protocols = ["x-scheme-handler/xswarmcanvas", "x-scheme-handler/lichtblick"]
if entry["MimeType"] != ";".join(list(expected) + protocols) + ";":
    raise SystemExit("Unexpected desktop MIME or protocol registration")
PY
    for script in "$control_dir/postinst" "$control_dir/postrm"; do
      grep -Fq "update-mime-database /usr/share/mime" "$script"
      grep -Fq "update-desktop-database /usr/share/applications" "$script"
      if grep -Eq 'xdg-(mime default|settings set)' "$script"; then
        echo "Installation must not change user defaults." >&2
        exit 1
      fi
    done
    local docs="$control_dir/extract/usr/share/doc/xgc-swarmcanvas"
    verify_source "$docs"
    cmp -s LICENSE "$docs/LICENSE.upstream"
    node desktop/integration-test/verify-archive.cjs \
      "$control_dir/extract/opt/XSwarmCanvas/resources/app.asar" --metadata-only
    python3 - "$docs/changelog.gz" "$maintainer" <<'PY'
import gzip
import sys

with gzip.open(sys.argv[1], "rt", encoding="utf-8") as stream:
    signatures = [line for line in stream if line.startswith(" -- ")]
if len(signatures) != 1 or not signatures[0].startswith(f" -- {sys.argv[2]}  "):
    raise SystemExit("Unexpected desktop changelog contact")
PY
    [[ -s "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas/copyright" ]]
    cmp -s <(bash .xgc2/scripts/copyright.sh) "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas/copyright"
    for notice_path in xgc2/notices/*; do
      notice_file="$(basename "${notice_path}")"
      grep -Fq "./usr/share/doc/xgc-swarmcanvas/notices/${notice_file}" "${contents_file}"
      [[ -s "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas/notices/${notice_file}" ]]
      cmp -s "${notice_path}" "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas/notices/${notice_file}"
    done
    if grep -Fq './usr/share/doc/lichtblick/' "${contents_file}"; then
      echo "Legacy upstream documentation directory remains in ${deb}." >&2
      exit 1
    fi
    rm -rf "${control_dir}"
    return
  fi

  value="$(dpkg-deb -f "${deb}" Depends)"
  for dependency in ca-certificates libc6 libgcc-s1 libstdc++6; do
    [[ ",${value// /}," == *",${dependency},"* ]]
  done
  if [[ ",${value// /}," == *",util-linux,"* ]]; then
    echo "The web package must not depend on Storage or the asset lease helper." >&2
    exit 1
  fi
  # The WebSocket provider may be remote. Default APT installs Recommends.
  for relation in Pre-Depends Depends Recommends; do
    value="$(dpkg-deb -f "${deb}" "$relation")"
    if grep -Eq '(^|[,|])[[:space:]]*ros-' <<<"$value"; then
      echo "Web must not install ROS through $relation: $value" >&2
      exit 1
    fi
  done
  control_dir="$(mktemp -d)"
  contents_file="${control_dir}/contents"
  dpkg-deb --control "${deb}" "${control_dir}"
  dpkg-deb --contents "${deb}" > "${contents_file}"
  [[ -x "${control_dir}/postinst" ]]
  cmp .xgc2/scripts/web.postinst "${control_dir}/postinst"
  grep -Fq './usr/bin/xswarmcanvas-web' "${contents_file}"
  grep -Fq './usr/lib/xswarmcanvas-web/node_modules/@xgc/xrpc -> /usr/lib/xgc/node_modules/@xgc/xrpc' "${contents_file}"
  grep -Fq './usr/lib/xswarmcanvas-web/node/bin/node' "${contents_file}"
  grep -Fq './usr/lib/xswarmcanvas-web/web/index.html' "${contents_file}"
  if ! awk '
    $6 ~ /^\.\/usr\/lib\/xswarmcanvas-web\/web\// {
      if ($1 != "drwxr-xr-x" && $1 != "-rw-r--r--") exit 1
    }' "${contents_file}"; then
    echo "Unexpected static Web permissions in ${deb}." >&2
    exit 1
  fi
  if grep -Eq '\./usr/lib/xswarmcanvas-web/web/.*\.map$' "${contents_file}"; then
    echo "Browser source maps must stay out of ${deb}." >&2
    exit 1
  fi
  grep -Fq './usr/lib/xswarmcanvas-web/build-info.json' "${contents_file}"
  grep -Fq './etc/xswarmcanvas/web.env' "${contents_file}"
  grep -Fq './usr/share/xgc2/process-definitions/xswarmcanvas-web.json' "${contents_file}"
  for module in control-service view-state view-gateway prepare-layout; do
    grep -Fq "./usr/lib/xswarmcanvas-web/${module}.cjs" "${contents_file}"
  done
  if grep -Fq 'managed-rpc' "${contents_file}"; then
    echo "The retired managed RPC wrapper remains in ${deb}." >&2
    exit 1
  fi
  [[ "$(cat "${control_dir}/conffiles")" == '/etc/xswarmcanvas/web.env' ]]
  for doc_file in README.md upstream.lock copyright; do
    grep -Fq "./usr/share/doc/xgc-swarmcanvas-web/${doc_file}" "${contents_file}"
  done
  mkdir -p "${control_dir}/extract"
  dpkg-deb --fsys-tarfile "$deb" | tar -xf - -C "$control_dir/extract" \
    ./usr/share/doc/xgc-swarmcanvas-web ./usr/lib/xswarmcanvas-web/web/LICENSE \
    ./usr/lib/xswarmcanvas-web/web/notices ./usr/lib/xswarmcanvas-web/web/source.tar.gz \
    ./usr/lib/xswarmcanvas-web/web/source.txt
  verify_source "$control_dir/extract/usr/lib/xswarmcanvas-web/web"
  [[ -s "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas-web/copyright" ]]
  cmp -s <(bash .xgc2/scripts/copyright.sh) "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas-web/copyright"
  [[ -f "${control_dir}/extract/usr/lib/xswarmcanvas-web/web/LICENSE" ]]
  cmp -s LICENSE "${control_dir}/extract/usr/lib/xswarmcanvas-web/web/LICENSE"
  for notice_path in xgc2/notices/*; do
    notice_file="$(basename "${notice_path}")"
    grep -Fq "./usr/share/doc/xgc-swarmcanvas-web/notices/${notice_file}" "${contents_file}"
    [[ -s "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas-web/notices/${notice_file}" ]]
    cmp -s "${notice_path}" "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas-web/notices/${notice_file}"
    [[ -f "${control_dir}/extract/usr/lib/xswarmcanvas-web/web/notices/${notice_file}" ]]
    cmp -s "${notice_path}" "${control_dir}/extract/usr/lib/xswarmcanvas-web/web/notices/${notice_file}"
  done
  if grep -Eq '\./(usr/)?lib/systemd/' "${contents_file}"; then
    echo "The web package must be managed by XGC Process Supervisor, not systemd." >&2
    exit 1
  fi
  rm -rf "${control_dir}"
}

if [[ -n "${deb_dir}" ]]; then
  mapfile -t debs < <(find "${deb_dir}" -maxdepth 1 -type f -name '*.deb' -print | sort)
  (( ${#debs[@]} == 2 )) || { echo "Expected desktop and web Debs in ${deb_dir}." >&2; exit 1; }
  declare -A found=()
  target=""
  for deb in "${debs[@]}"; do
    package="$(dpkg-deb -f "$deb" Package)"
    current="$(dpkg-deb -f "$deb" Version Architecture)"
    [[ -z "$target" || "$target" == "$current" ]] || { echo "Mixed package targets." >&2; exit 1; }
    target="$current"
    validate_deb "$deb"
    found["$package"]=1
  done
  [[ "${found[xgc-swarmcanvas]:-}" && "${found[xgc-swarmcanvas-web]:-}" ]] || {
    echo "Expected one desktop package and one web package." >&2
    exit 1
  }
fi

git diff --check
python3 -m unittest discover -s xgc2/tests -p 'test_*.py' -v
node --test xgc2/tests/test_prepared_layout.cjs
echo "xswarmcanvas package compliance checks passed."
