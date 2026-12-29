// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0
"use strict";

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { createFixture } = require("./installed_fixture.cjs");

// Drive the actual verification loop with a simulated clock. No renderer,
// network, SDK credentials, packages or multi-second sleeps are needed.
function probe(t, evaluateMillis) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "canvas-deadline-")));
  const ws = path.join(root, "node_modules", "ws");
  const log = path.join(root, "started.log");
  fs.mkdirSync(ws, { recursive: true });
  fs.writeFileSync(log, '{"type":"ready"}\nDevTools listening on ws://127.0.0.1:1/fixture\n');
  fs.writeFileSync(path.join(root, "index.js"), "module.exports = {};");
  const socketPath = path.join(ws, "index.js");
  fs.writeFileSync(socketPath, "module.exports = {};");
  require(socketPath);
  t.after(() => {
    delete require.cache[socketPath];
    delete require.cache[path.join(root, "index.js")];
    fs.rmSync(root, { recursive: true, force: true });
  });

  const calls = [];
  let clock = 0;
  let timer;
  let closed = false;
  t.mock.method(Date, "now", () => clock);
  t.mock.method(globalThis, "setTimeout", (fire, ms) => (timer = { fire, ms }));
  t.mock.method(globalThis, "clearTimeout", () => {
    timer = undefined;
  });
  t.mock.method(globalThis, "fetch", async () => {
    clock += 500;
    return {
      status: 200,
      json: async () => [{ type: "page", url: "file:///fixture", webSocketDebuggerUrl: "ws://fixture" }],
    };
  });
  require.cache[socketPath].exports = class extends EventEmitter {
    constructor(_url, options) {
      super();
      calls.push(["handshake", options.handshakeTimeout]);
      clock += 250;
      queueMicrotask(() => this.emit("open"));
    }
    send(bytes) {
      const { method, id } = JSON.parse(bytes);
      calls.push([method, timer.ms]);
      const cost = method === "Runtime.enable" ? 250 : evaluateMillis;
      clock += cost;
      if (cost > timer.ms) {
        timer.fire();
        return;
      }
      // Retain error detection even if rendering was slow.
      const value = JSON.stringify({ text: "", alerts: ["error in slow panel"], canvas: true });
      this.emit("message", JSON.stringify({ id, result: { result: { value } } }));
    }
    terminate() {
      closed = true;
    }
  };
  const f = createFixture({ sdkPath: root, storageBinary: process.execPath });
  return { run: () => f.verifyDesktop(root, log, 25), calls, closed: () => closed };
}

test("a slow reply within the renderer budget still checks the panel contents", async (t) => {
  const attempt = probe(t, 15500);
  await assert.rejects(attempt.run(), /error in slow panel/);
  assert.deepEqual(attempt.calls, [
    ["handshake", 24500],
    ["Runtime.enable", 24250],
    ["Runtime.evaluate", 24000],
  ]);
  assert.equal(attempt.closed(), true);
});

test("CDP cannot start a fresh timeout for every request", async (t) => {
  const attempt = probe(t, 24001);
  await assert.rejects(attempt.run(), /CDP Runtime.evaluate timed out/);
  assert.equal(attempt.closed(), true);
});
