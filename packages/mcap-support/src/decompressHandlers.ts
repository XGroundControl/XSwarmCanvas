// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { McapTypes } from "@mcap/core";

export type SupportedMcapCodec = "zstd" | "lz4" | "bz2";
type DecompressFn = NonNullable<McapTypes.DecompressHandlers[string]>;

// MCAP v0 specification defines zstd and lz4 chunk compression. Keep bz2 strictly opt-in
// so opening zstd/lz4 MCAP files never downloads the 1 MiB wasm-bz2 binary.
const DEFAULT_MCAP_CODECS: readonly SupportedMcapCodec[] = ["zstd", "lz4"];
const codecPromises = new Map<SupportedMcapCodec, Promise<DecompressFn>>();

function isSupportedCodec(codec: string): codec is SupportedMcapCodec {
  return codec === "zstd" || codec === "lz4" || codec === "bz2";
}

function loadCodec(codec: SupportedMcapCodec): Promise<DecompressFn> {
  let promise = codecPromises.get(codec);
  if (!promise) {
    switch (codec) {
      case "zstd":
        promise = import("@lichtblick/wasm-zstd").then(async (mod) => {
          await mod.isLoaded;
          return (buffer, decompressedSize): Uint8Array =>
            new Uint8Array(mod.decompress(buffer, Number(decompressedSize)));
        });
        break;
      case "lz4":
        promise = import("@lichtblick/wasm-lz4").then(async (mod) => {
          await mod.default.isLoaded;
          return (buffer, decompressedSize): Uint8Array =>
            new Uint8Array(mod.default(buffer, Number(decompressedSize)));
        });
        break;
      case "bz2":
        promise = import("@lichtblick/wasm-bz2").then(async (mod) => {
          const bzip2 = await mod.default.init();
          return (buffer, decompressedSize): Uint8Array =>
            new Uint8Array(bzip2.decompress(buffer, Number(decompressedSize), { small: false }));
        });
        break;
    }
    codecPromises.set(codec, promise);
  }
  return promise;
}

export function collectMcapChunkCompressions(
  chunkIndexes: readonly { compression: string }[],
): Set<string> {
  const codecs = new Set<string>();
  for (const chunk of chunkIndexes) {
    if (chunk.compression.length > 0) {
      codecs.add(chunk.compression);
    }
  }
  return codecs;
}

export async function loadDecompressHandlers(
  codecs?: Iterable<string>,
): Promise<McapTypes.DecompressHandlers> {
  const requested = codecs == undefined ? DEFAULT_MCAP_CODECS : Array.from(new Set(codecs));
  const entries = await Promise.all(
    requested
      .filter(isSupportedCodec)
      .map(async (codec): Promise<[SupportedMcapCodec, DecompressFn]> => [
        codec,
        await loadCodec(codec),
      ]),
  );
  return Object.fromEntries(entries);
}
