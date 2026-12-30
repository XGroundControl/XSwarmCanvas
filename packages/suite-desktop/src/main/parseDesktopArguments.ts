// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

import path from "path";
import { fileURLToPath } from "url";

import { isDesktopLink } from "./desktopMode";
import associations from "../linuxFileAssociations.json";

const registeredExtensions = new Set(associations.map((item) => "." + item.ext));

function desktopOperand(value: string): string {
  // A desktop launch supplies local absolute paths or registered URLs, never
  // a second command line. Do not print file names or link parameters on error.
  if (isDesktopLink(value)) {
    return value;
  }
  const invalid = new Error("Invalid desktop file or link");
  let file = value;
  if (/^file:/i.test(value)) {
    try {
      const url = new URL(value);
      if (url.hostname || url.search || url.hash) {
        throw invalid;
      }
      file = fileURLToPath(url);
    } catch {
      throw invalid;
    }
  }
  if (
    !path.isAbsolute(file) ||
    file.includes("\0") ||
    !registeredExtensions.has(path.extname(file).toLowerCase())
  ) {
    throw invalid;
  }
  return file;
}

export function parseDesktopArguments(argv: readonly string[]): {
  startupInput: string | undefined;
  argv: string[];
} {
  const publicArguments: string[] = [];
  let startupInput: string | undefined;
  for (let index = 0; index < argv.length; index++) {
    const argument = argv[index]!;
    if (argument === "--" && process.platform === "linux") {
      publicArguments.push(...argv.slice(index + 1).map(desktopOperand));
      break;
    }
    if (argument.startsWith("--startup-input=")) {
      throw new Error("Use --startup-input followed by its granted file path");
    }
    if (argument !== "--startup-input") {
      publicArguments.push(argument);
      continue;
    }
    if (startupInput != undefined) {
      throw new Error("Only one --startup-input is allowed");
    }
    const value = argv[++index];
    if (value == undefined || value.length === 0 || value.startsWith("--")) {
      throw new Error("--startup-input requires a granted file path");
    }
    startupInput = value;
  }
  return { startupInput, argv: publicArguments };
}
