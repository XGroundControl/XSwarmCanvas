// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0

import { existsSync, mkdirSync } from "fs";
import path from "path";

export type DesktopMode = "managed" | "standalone";

// The product entrypoint resolves ownership before registering any windows.
// Legacy executables and explicitly supervised launches always require a grant.
export function resolveDesktopMode(
  product: string,
  executable: string,
  argv: readonly string[],
  startupInput: string | undefined,
): DesktopMode {
  if (startupInput != undefined) {
    return "managed";
  }
  const legacy = /^lichtblick(?:\.exe)?$/i.test(path.basename(executable));
  if (
    legacy ||
    !/^xswarmcanvas(?: dev)?$/i.test(product) ||
    argv.some((arg) => /^--(?:managed|startup-input)(?:=|$)/.test(arg))
  ) {
    throw new Error("Managed desktop startup requires --startup-input <granted file>");
  }
  return "standalone";
}

// Keep private, supervised data in the original Electron profile if present.
// Never copy a browser profile or discover a storage grant from its contents.
export function legacyProfile(appData: string): string | undefined {
  return ["Lichtblick", "lichtblick"]
    .map((name) => path.join(appData, name))
    .find((directory) => existsSync(directory));
}

// Electron scopes the single-instance lock to userData. A fresh installation
// must not send an independent open request into a supervised workspace.
export function managedProfile(appData: string): string {
  const legacy = legacyProfile(appData);
  if (legacy != undefined) {
    return legacy;
  }
  const directory = path.join(appData, "XSwarmCanvas-managed");
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  return directory;
}

let mode: DesktopMode = "managed";

export function selectDesktopMode(selected: DesktopMode): void {
  mode = selected;
}

export function desktopPartition(): string {
  return mode === "standalone" ? "persist:xswarmcanvas-standalone" : "lichtblick-runtime";
}

export const desktopProtocols = ["xswarmcanvas", "lichtblick"] as const;

// Keep the internal link format shared with saved links and older consumers.
export function normalizeDesktopLink(value: string): string {
  return value.replace(/^(?:xswarmcanvas|lichtblick):\/\//i, "lichtblick://");
}

export function isDesktopLink(value: string): boolean {
  return normalizeDesktopLink(value).startsWith("lichtblick://");
}
