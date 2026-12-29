// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { app } from "electron";

import { main } from "../../packages/suite-desktop/src/main";
import { resolveDesktopMode } from "../../packages/suite-desktop/src/main/desktopMode";
import { parseDesktopArguments } from "../../packages/suite-desktop/src/main/parseDesktopArguments";

void (async () => {
  const parsed = parseDesktopArguments(process.argv);
  const mode = resolveDesktopMode(
    app.getName(),
    process.execPath,
    parsed.argv,
    parsed.startupInput,
  );
  await main({ mode, startupInput: parsed.startupInput, argv: parsed.argv });
})().catch(() => {
  // Filesystem errors may include private grant paths.
  console.error("Desktop initialization failed. Check the launch mode and storage access.");
  // Startup must fail explicitly; never create a window backed by another store.
  // Electron's app.quit() exits 0 even when process.exitCode is set; app.exit(1)
  // ensures Process Supervisor sees a non-zero exit code.
  process.exitCode = 1;
  app.exit(1);
});
