// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

import {
  initializeManagedPersistence,
  initializeWebPersistence,
} from "../../packages/suite-base/src/services/persistence/ManagedPersistence";
import { openStandaloneStorage } from "../../packages/suite-base/src/services/persistence/StandaloneStorage";
import { unwrapManagedIPC } from "../../packages/suite-desktop/src/common/managedIPC";
import type { PersistenceBridge } from "../../packages/suite-desktop/src/common/types";

export async function openDesktopPersistence(mode: unknown, bridge?: PersistenceBridge) {
  if (mode === "standalone") {
    return await initializeWebPersistence(openStandaloneStorage);
  }
  if (mode !== "managed") {
    throw new Error("Unknown desktop storage mode");
  }
  if (!bridge) {
    throw new Error("Managed persistence bridge is missing");
  }
  return await initializeManagedPersistence(
    async (request) => unwrapManagedIPC(await bridge.domainRequest(request)),
    {
      publish: async (bytes, info) => unwrapManagedIPC(await bridge.publish(bytes, info)),
      load: async (asset) => unwrapManagedIPC(await bridge.load(asset)),
    },
  );
}
