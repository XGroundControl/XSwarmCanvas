#!/usr/bin/env bash

set -euo pipefail

package_name="xgc-swarmcanvas"
binary="/opt/XSwarmCanvas/xswarmcanvas"
launcher="/usr/bin/xswarmcanvas"
fixture="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../xgc2/tests" && pwd)/installed_fixture.cjs"
unset NODE_PATH
[[ "$(dpkg-query -W -f='${Maintainer}' "$package_name")" == 'XGroundControl Maintainers <apt@xgroundcontrol.com>' ]]
[[ -z "$(dpkg-query -W -f='${Original-Maintainer}' "$package_name")" ]]
[[ "$(dpkg-query -W -f='${Vendor}' "$package_name")" == 'XGroundControl Maintainers <apt@xgroundcontrol.com>' ]]
gzip -dc /usr/share/doc/xgc-swarmcanvas/changelog.gz | grep -F ' -- XGroundControl Maintainers <apt@xgroundcontrol.com>  ' >/dev/null

status="$(dpkg-query -W -f='${db:Status-Abbrev}' "${package_name}")"
[[ "${status}" == ii* ]]
[[ -x "${binary}" ]]
[[ -L "${launcher}" ]]
[[ "$(readlink -f "${launcher}")" == "${binary}" ]]
[[ -u /opt/XSwarmCanvas/chrome-sandbox ]]
[[ -f /usr/share/applications/xswarmcanvas.desktop ]]
[[ -f /usr/share/mime/packages/xswarmcanvas.xml ]]
[[ -f /opt/XSwarmCanvas/LICENSE.electron.txt ]]
[[ -f /opt/XSwarmCanvas/LICENSES.chromium.html ]]
[[ ! -e /opt/XSwarmCanvas/resources/package-type ]]
[[ ! -e /opt/XSwarmCanvas/resources/app-update.yml ]]
[[ -f /usr/share/doc/xgc-swarmcanvas/README.md ]]
[[ -f /usr/share/doc/xgc-swarmcanvas/upstream.lock ]]
[[ -f /usr/share/doc/xgc-swarmcanvas/LICENSE.upstream ]]
[[ -f /usr/share/doc/xgc-swarmcanvas/copyright ]]
[[ -x /usr/bin/xgc2-storage ]] || { echo "Installed /usr/bin/xgc2-storage is required." >&2; exit 1; }
[[ -f /usr/lib/xgc/node_modules/@xgc/xrpc/package.json ]] || { echo "Installed Node xRPC SDK is required." >&2; exit 1; }
for prerequisite in xvfb-run dbus-run-session setsid; do
  command -v "${prerequisite}" >/dev/null || { echo "Installed smoke requires ${prerequisite}." >&2; exit 1; }
done
if dpkg-query -L "${package_name}" | grep -q '^/usr/share/doc/lichtblick/'; then
  echo "Legacy upstream documentation directory remains installed." >&2
  exit 1
fi

if [[ -n "${TARGET_ARCH:-}" ]]; then
  [[ "$(dpkg-query -W -f='${Architecture}' "${package_name}")" == "${TARGET_ARCH}" ]]
fi
if [[ -n "${PACKAGE_DISTRIBUTION:-}" ]]; then
  installed_version="$(dpkg-query -W -f='${Version}' "${package_name}")"
  [[ "${installed_version}" == *"~${PACKAGE_DISTRIBUTION}" ]]
fi

ldd_output="$(mktemp)"
smoke_dir="$(mktemp -d)"
launcher_pid=""
# The control client uses the release's maintained Node runtime. Electron owns
# the application listener and renderer, not the external SDK test client.
fixture_runtime="/usr/lib/xswarmcanvas-web/node/bin/node"
[[ -x "${fixture_runtime}" ]]
fixture_node() { "${fixture_runtime}" "${fixture}" "$@"; }
cleanup() {
  if [[ -n "${launcher_pid}" ]]; then
    kill -TERM -- "-${launcher_pid}" 2>/dev/null || true
    for _ in $(seq 1 100); do
      kill -0 "${launcher_pid}" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL -- "-${launcher_pid}" 2>/dev/null || true
    wait "${launcher_pid}" 2>/dev/null || true
  fi
  fixture_node stop "${smoke_dir}" || true
  rm -f "${ldd_output}"
  rm -rf "${smoke_dir}"
}
trap cleanup EXIT

ldd "${binary}" | tee "${ldd_output}"
if grep -Fq 'not found' "${ldd_output}"; then
  echo "Unresolved shared library dependency detected." >&2
  exit 1
fi

case "$(dpkg-query -W -f='${Architecture}' "${package_name}")" in
  amd64) file "${binary}" | grep -Eq 'x86-64|x86_64' ;;
  arm64) file "${binary}" | grep -Eq 'aarch64|ARM aarch64' ;;
esac

dpkg --verify "${package_name}"

launch_seconds="${LICHTBLICK_SMOKE_LAUNCH_SECONDS:-25}"
fixture_node prepare "${smoke_dir}"
setsid xvfb-run -a dbus-run-session -- \
  "${launcher}" \
    --startup-input "${smoke_dir}/startup-input.json" \
    --user-data-dir="${smoke_dir}/electron" \
    --remote-debugging-address=127.0.0.1 \
    --remote-debugging-port=0 \
    --no-sandbox \
    --enable-unsafe-swiftshader \
    --disable-dev-shm-usage \
    >"${smoke_dir}/lichtblick.log" 2>&1 &
launcher_pid=$!
fixture_node verify-desktop "${smoke_dir}" "${smoke_dir}/lichtblick.log" "${launch_seconds}"

kill -TERM -- "-${launcher_pid}"
for _ in $(seq 1 100); do
  kill -0 "${launcher_pid}" 2>/dev/null || break
  sleep 0.1
done
if kill -0 "${launcher_pid}" 2>/dev/null; then
  echo "Installed desktop process group did not stop after SIGTERM." >&2
  exit 1
fi
set +e
wait "${launcher_pid}"
launch_status=$?
set -e
launcher_pid=""
[[ "${launch_status}" == 0 || "${launch_status}" == 143 ]]
fixture_node verify-closed "${smoke_dir}"
fixture_node stop "${smoke_dir}"

echo "xswarmcanvas installed startup input, ready line, renderer restore and shutdown smoke passed."
