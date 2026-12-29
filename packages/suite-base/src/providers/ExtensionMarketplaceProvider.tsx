// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { useCallback } from "react";

import { useShallowMemo } from "@lichtblick/hooks";
import ExtensionMarketplaceContext, {
  ExtensionMarketplaceDetail,
} from "@lichtblick/suite-base/context/ExtensionMarketplaceContext";

// Offline-first: never contact external Foxglove GitHub marketplace unless an operator explicitly
// configures SWARMCANVAS_MARKETPLACE_URL at build time.
const configuredMarketplaceUrl = process.env.SWARMCANVAS_MARKETPLACE_URL ?? "";

export default function ExtensionMarketplaceProvider({
  children,
}: React.PropsWithChildren): React.JSX.Element {
  const getAvailableExtensions = useCallback(async (): Promise<ExtensionMarketplaceDetail[]> => {
    if (!configuredMarketplaceUrl) {
      return [];
    }
    const res = await fetch(configuredMarketplaceUrl);
    return (await res.json()) as ExtensionMarketplaceDetail[];
  }, []);
  const getMarkdown = useCallback(async (url: string): Promise<string> => {
    if (!configuredMarketplaceUrl) {
      return "";
    }
    const res = await fetch(url);
    return await res.text();
  }, []);
  const marketplace = useShallowMemo({
    getAvailableExtensions,
    getMarkdown,
  });
  return (
    <ExtensionMarketplaceContext.Provider value={marketplace}>
      {children}
    </ExtensionMarketplaceContext.Provider>
  );
}
