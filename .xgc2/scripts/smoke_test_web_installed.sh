#!/usr/bin/env bash
set -euo pipefail

package_name="xgc-swarmcanvas-web"
launcher="/usr/bin/xswarmcanvas-web"
node="/usr/lib/xswarmcanvas-web/node/bin/node"
tests="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../xgc2/tests" && pwd)"
unset NODE_PATH
[[ "$(dpkg-query -W -f='${Maintainer}' "$package_name")" == 'XGroundControl Maintainers <apt@xgroundcontrol.com>' ]]
[[ -z "$(dpkg-query -W -f='${Original-Maintainer}' "$package_name")" ]]

[[ "$(dpkg-query -W -f='${db:Status-Abbrev}' "${package_name}")" == ii* ]]
[[ -x "${launcher}" ]]
[[ -x "${node}" ]]
[[ -f /usr/lib/xswarmcanvas-web/web/index.html ]]
# Package installation smoke often runs as root. Check all lazy-loaded
# assets as an ordinary station user even in that case.
"${node}" - <<'NODE'
const fs = require("node:fs");
if (process.getuid() === 0) {
  process.setgroups([]);
  process.setgid(1000);
  process.setuid(1000);
}
const root = "/usr/lib/xswarmcanvas-web/web";
fs.accessSync(root + "/index.html", fs.constants.R_OK);
for (const file of fs.readdirSync(root, { recursive: true })) {
  fs.accessSync(root + "/" + file, fs.constants.R_OK);
}
NODE
[[ -f /usr/lib/xswarmcanvas-web/build-info.json ]]
[[ -f /etc/xswarmcanvas/web.env ]]
definition=/usr/share/xgc2/process-definitions/xswarmcanvas-web.json
[[ -f "${definition}" ]]
"${node}" -e '
  const document = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"));
  const [definition] = document.definitions;
  if (document.apiVersion !== "xgc.execution.process/v1" || definition.command.executable !== "/usr/bin/xswarmcanvas-web" || definition.services[0].service !== "xgc2.lichtblick.v1") process.exit(1);
' "${definition}"
[[ -f /usr/lib/xgc/node_modules/@xgc/xrpc/package.json ]] || { echo "Installed Node xRPC SDK is required." >&2; exit 1; }
"${node}" -e '
  const { createRequire } = require("node:module");
  const fromLauncher = createRequire("/usr/lib/xswarmcanvas-web/xswarmcanvas-web.js");
  require("node:assert/strict").equal(
    fromLauncher.resolve("@xgc/xrpc"), require.resolve("/usr/lib/xgc/node_modules/@xgc/xrpc"),
  );
'
for prerequisite in curl; do
  command -v "${prerequisite}" >/dev/null || { echo "Installed smoke requires ${prerequisite}." >&2; exit 1; }
done

smoke_dir="$(mktemp -d)"
server_pid=""
cleanup() {
  if [[ -n "${server_pid}" ]]; then
    kill -TERM "${server_pid}" 2>/dev/null || true
    for _ in $(seq 1 100); do
      kill -0 "${server_pid}" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL "${server_pid}" 2>/dev/null || true
    wait "${server_pid}" 2>/dev/null || true
  fi
  rm -rf "${smoke_dir}"
}
trap cleanup EXIT

cat > "${smoke_dir}/view-input.json" <<'JSON'
{"layoutMode":"3d","runMode":"simulation","visualizationTopics":[],"robots":[]}
JSON
"${launcher}" --view-input-stdin --control-socket "${smoke_dir}/control.sock" \
  --host 127.0.0.1 --port 0 --control-plane-url ws://127.0.0.1:9 \
  <"${smoke_dir}/view-input.json" >"${smoke_dir}/server.log" 2>&1 &
server_pid=$!
"${node}" - "${smoke_dir}" "${tests}/raw_call.cjs" <<'NODE'
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { setTimeout: delay } = require("node:timers/promises");
const { rawCall } = require(process.argv[3]);
(async () => {
  const root = process.argv[2];
  const socketPath = path.join(root, "control.sock");
  const deadline = Date.now() + 20000;
  while (!fs.existsSync(socketPath)) {
    const log = fs.readFileSync(path.join(root, "server.log"), "utf8");
    assert.ok(!/startup failed|cannot prepare web entrypoint/.test(log), log);
    assert.ok(Date.now() < deadline, log);
    await delay(50);
  }
  const response = await rawCall(socketPath, "GET", "/v1/describe?wait_ready_ms=30000", { timeoutMs: 15000 });
  assert.equal(response.status, 200);
  const described = response.json;
  assert.equal(described.service, "xgc2.lichtblick.v1");
  assert.equal(described.ready, true);
  assert.deepEqual(described.facts.capabilities, ["view.v1", "viewpoint.v1"]);
  const origin = `http://127.0.0.1:${described.facts.http_port}`;
  fs.writeFileSync(path.join(root, "origin"), origin);
  fs.writeFileSync(path.join(root, "actual-describe.json"), JSON.stringify(described));
  const call = (method, target, body) => rawCall(socketPath, method, target, { instance: described.instance_id, body });
  assert.equal((await rawCall(socketPath, "GET", "/v1/view")).status, 409);
  assert.equal((await call("GET", "/v1/view")).json.revision, "0");
  assert.equal((await call("GET", "/v1/health")).json.status, "ok");
  const view = { layoutId: "installed-camera", followRobot: "uav1", perspective: true, visibleSurfaces: ["3d-tools"] };
  const stated = await call("PUT", "/v1/view", { view, expectedRevision: "0" });
  assert.equal(stated.status, 200);
  assert.equal(stated.json.revision, "1");
  const page = await fetch(`${origin}/xgc2/view`, { headers: { Origin: origin }, signal: AbortSignal.timeout(3000) });
  assert.deepEqual(await page.json(), { revision: "1", view });
  const layout = await fetch(`${origin}/layout.json`, { signal: AbortSignal.timeout(3000) });
  assert.equal((await layout.json()).layout, "3D!xgc2");
})().catch((error) => { console.error(error); process.exitCode = 1; });
NODE
origin="$(cat "${smoke_dir}/origin")"
port="${origin##*:}"
cat "${smoke_dir}/actual-describe.json"
printf '\n'

curl --fail --silent --show-error "http://127.0.0.1:${port}/healthz" \
  | grep -Fq '"status":"ok"'
curl --fail --silent --show-error "http://127.0.0.1:${port}/version" \
  > "${smoke_dir}/version.json"
grep -Fq '"schema":"xgc2.lichtblick-web.build.v1"' "${smoke_dir}/version.json"
grep -Fq '"package":"xgc-swarmcanvas-web"' "${smoke_dir}/version.json"
grep -Fq '"version":' "${smoke_dir}/version.json"
curl --fail --silent --show-error "http://127.0.0.1:${port}/" \
  > "${smoke_dir}/index.html"
grep -Fq 'foxglove-websocket' "${smoke_dir}/index.html"
grep -Fq '/ws' "${smoke_dir}/index.html"
grep -Fq 'href="source.txt"' "${smoke_dir}/index.html"
curl -fsS "${origin}/source.tar.gz" -o "${smoke_dir}/source.tar.gz"
curl -fsS "${origin}/source.txt" -o "${smoke_dir}/source.txt"
cmp "${smoke_dir}/source.tar.gz" /usr/share/doc/xgc-swarmcanvas/source.tar.gz
cmp "${smoke_dir}/source.txt" /usr/share/doc/xgc-swarmcanvas/source.txt
curl --fail --silent --show-error --dump-header "${smoke_dir}/headers" \
  --output /dev/null "http://127.0.0.1:${port}/"
grep -Fiq "content-security-policy: frame-ancestors 'self'" "${smoke_dir}/headers"
if grep -Fiq 'x-frame-options:' "${smoke_dir}/headers"; then
  echo "X-Frame-Options must not block the supported iframe integration." >&2
  exit 1
fi

kill -TERM "${server_pid}"
for _ in $(seq 1 100); do
  kill -0 "${server_pid}" 2>/dev/null || break
  sleep 0.1
done
if kill -0 "${server_pid}" 2>/dev/null; then
  echo "Installed web launcher did not drain after SIGTERM." >&2
  exit 1
fi
wait "${server_pid}"
server_pid=""
[[ ! -e "${smoke_dir}/control.sock" ]]

echo "xswarmcanvas-web installed view input, control socket, in-memory desired view and shutdown smoke passed on port ${port}."
