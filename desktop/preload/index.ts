// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { contextBridge, ipcRenderer } from "electron";

import { main } from "../../packages/suite-desktop/src/preload";

main();

// The process owner selects storage. No URL, user flag or renderer request can change it.
contextBridge.exposeInMainWorld("xswarmCanvasDesktop", {
  mode: async () => await ipcRenderer.invoke("desktop-storage-mode"),
  preferences: async (theme: unknown, language: unknown) =>
    await ipcRenderer.invoke("desktop-local-preferences", theme, language),
});
