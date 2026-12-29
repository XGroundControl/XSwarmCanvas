// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { AppSetting } from "@lichtblick/suite-base";

import { openDesktopPersistence } from "./desktopPersistence";
import { ManagedAppConfiguration } from "../../packages/suite-base/src/services/persistence/ManagedAppConfiguration";
import type { PersistenceBridge } from "../../packages/suite-desktop/src/common/types";
import { main as rendererMain } from "../../packages/suite-desktop/src/renderer/index";

const isDevelopment = process.env.NODE_ENV === "development";

async function main() {
  const { xswarmCanvasDesktop: desktop, persistenceBridge } = global as typeof global & {
    persistenceBridge?: PersistenceBridge;
    xswarmCanvasDesktop: {
      mode: () => Promise<unknown>;
      preferences: (theme: unknown, language: unknown) => Promise<void>;
    };
  };
  const mode = await desktop.mode();
  const store = await openDesktopPersistence(mode, persistenceBridge);
  const appConfiguration = new ManagedAppConfiguration(store, {
    [AppSetting.SHOW_DEBUG_PANELS]: isDevelopment,
  });

  if (mode === "standalone") {
    const sync = async () =>
      await desktop.preferences(
        appConfiguration.get(AppSetting.COLOR_SCHEME),
        appConfiguration.get(AppSetting.LANGUAGE),
      );
    await sync();
    for (const key of [AppSetting.COLOR_SCHEME, AppSetting.LANGUAGE]) {
      appConfiguration.addChangeListener(key, () => {
        void sync();
      });
    }
  }

  await rendererMain({ appConfiguration });
}

void main().catch((error: unknown) => {
  console.error("XSwarmCanvas could not open the workspace", error);
  document.body.textContent =
    "XSwarmCanvas could not open this workspace. Check storage access and restart.";
});
