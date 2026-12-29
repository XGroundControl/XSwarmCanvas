// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

import * as path from "path";

import { isDesktopLink } from "./desktopMode";
import { isFileToOpen } from "./fileUtils";
import { parseCLIFlags } from "./parseCLIFlags";
import { resolveSourcePaths } from "./resolveSourcePaths";

export const getFilesToOpen = (argv: string[]): string[] => {
  // Get the command line flags passed to the app when it was launched
  const parsedCLIFlags = parseCLIFlags(argv);

  const filesToOpen: string[] = argv
    .slice(1)
    .filter((arg) => !arg.startsWith("--") && !isDesktopLink(arg))
    .map((filePath) => path.resolve(filePath)) // Convert to absolute path, linux has some problems to resolve relative paths
    .filter(isFileToOpen);

  // Get file paths passed through the parameter "--source="
  const source = parsedCLIFlags.source;
  const filesToOpenFromSourceParameter = source
    ?.split(",")
    .some((part) => isDesktopLink(part.trim()))
    ? []
    : resolveSourcePaths(source);

  filesToOpen.push(...filesToOpenFromSourceParameter);

  const uniqueFilesToOpen = [...new Set(filesToOpen)];

  return uniqueFilesToOpen.filter(isFileToOpen);
};
