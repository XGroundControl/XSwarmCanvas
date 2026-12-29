// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0

const assert = require("node:assert/strict");
const { createRequire } = require("node:module");
const fs = require("node:fs");
const path = require("node:path");

const archive = process.argv[2];
const metadataOnly = process.argv[3] === "--metadata-only";
assert.ok(archive && path.isAbsolute(archive), "pass an absolute app.asar path");
assert.equal(process.argv.length, metadataOnly ? 4 : 3, "unexpected archive check option");

// Package review runs on a clean runner without a Yarn installation.
// Read only the bounded ASAR header and the embedded package manifest.
function readManifest(filename) {
  const fd = fs.openSync(filename, "r");
  try {
    const fileSize = fs.fstatSync(fd).size;
    function read(offset, length) {
      assert.ok(Number.isSafeInteger(offset) && offset >= 0 && offset + length <= fileSize);
      const data = Buffer.alloc(length);
      assert.equal(fs.readSync(fd, data, 0, length, offset), length, "truncated ASAR");
      return data;
    }
    const prefix = read(0, 16);
    assert.equal(prefix.readUInt32LE(0), 4, "invalid ASAR header");
    const headerSize = prefix.readUInt32LE(4);
    const jsonSize = prefix.readUInt32LE(12);
    assert.equal(prefix.readUInt32LE(8) + 4, headerSize);
    assert.ok(headerSize <= 4 * 1024 * 1024 && jsonSize + 8 <= headerSize);
    const index = JSON.parse(read(16, jsonSize).toString("utf8"));
    const entry = index.files["package.json"];
    assert.ok(entry && !entry.unpacked && !entry.link, "expected an embedded package.json");
    assert.ok(typeof entry.offset === "string" && /^\d+$/.test(entry.offset));
    assert.ok(Number.isSafeInteger(entry.size) && entry.size > 0 && entry.size <= 1024 * 1024);
    return read(8 + headerSize + Number(entry.offset), entry.size);
  } finally {
    fs.closeSync(fd);
  }
}

const manifest = readManifest(archive);
const metadata = JSON.parse(manifest.toString("utf8"));
const source = require("../../package.json");
assert.equal(metadata.name, "xswarmcanvas");
assert.equal(metadata.version, source.version);
assert.equal(metadata.license, "SEE LICENSE IN LICENSING.md");
assert.ok(
  metadata.author?.name === "XGroundControl Maintainers" &&
    metadata.author?.email === "apt@xgroundcontrol.com" &&
    Object.keys(metadata.author).length === 2,
  "unexpected desktop package contact",
);
assert.deepEqual(metadata.author, source.author);
assert.deepEqual(Object.keys(metadata.dependencies ?? {}), []);
assert.equal(fs.existsSync(archive + ".unpacked"), false, "unexpected unpacked dependencies");

if (!metadataOnly) {
  // Cross-check the manifest with the archive reader selected by electron-builder.
  const builder = createRequire(require.resolve("app-builder-lib"));
  const asar = builder("@electron/asar");
  const files = asar.listPackage(archive);
  for (const name of files) {
    assert.match(name, /^\/(?:package\.json$|(?:main|renderer|quicklook)(?:\/|$))/, name);
    assert.doesNotMatch(name, /(?:^|\/)node_modules(?:\/|$)|\.map$/i);
  }
  for (const name of ["main/main.js", "main/preload.js", "renderer/index.html", "package.json"]) {
    assert.ok(files.includes("/" + name), "missing " + name);
  }
  assert.ok(manifest.equals(asar.extractFile(archive, "package.json")), "ASAR reader mismatch");
}
console.log("Desktop archive verified", fs.statSync(archive).size);
