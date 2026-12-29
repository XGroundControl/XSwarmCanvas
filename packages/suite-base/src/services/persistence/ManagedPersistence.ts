// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

import { CoreUiDocumentAssets } from "./CoreUiDocumentAssets";
import { CoreUiDocumentStore } from "./CoreUiDocumentStore";
import {
  EphemeralAssetTransport,
  EphemeralDocumentStore,
  isEphemeralGuestViewerLocation,
} from "./EphemeralDocumentStore";
import type { ManagedAssetTransport } from "./ManagedAsset";
import type { ManagedDocumentStore, ManagedTransport } from "./ManagedDocumentStore";
import { type ManagedDocumentStorage, ManagedRequestError } from "./ManagedDocumentStore.types";
import type { UserProfile } from "../../context/UserProfileStorageContext";

export type { ManagedAssetReference, ManagedAssetTransport } from "./ManagedAsset";

let documentStore: ManagedDocumentStorage | undefined;
let assetTransport: ManagedAssetTransport | undefined;

export function initializeManagedPersistence(): Promise<
  CoreUiDocumentStore | EphemeralDocumentStore
>;
/** Desktop keeps its existing IPC transport, document protocol and asset grants. */
export function initializeManagedPersistence(
  transport: ManagedTransport,
  assets: ManagedAssetTransport,
): Promise<ManagedDocumentStore>;
export async function initializeManagedPersistence(
  transport?: ManagedTransport,
  assets?: ManagedAssetTransport,
): Promise<CoreUiDocumentStore | EphemeralDocumentStore | ManagedDocumentStore> {
  if (!transport) {
    return await initializeWebPersistence();
  }
  if (!assets) {
    throw new Error("Desktop persistence requires an asset transport");
  }
  const { ManagedDocumentStore: DesktopStore } = await import("./ManagedDocumentStore");
  return await loadPersistence(new DesktopStore(transport), assets);
}

/** Only the standalone entrypoint supplies a local opener. A URL cannot select storage. */
export async function initializeWebPersistence(
  openStandalone?: () => Promise<{ store: CoreUiDocumentStore; assets: ManagedAssetTransport }>,
): Promise<CoreUiDocumentStore | EphemeralDocumentStore> {
  if (isEphemeralGuestViewerLocation()) {
    return await loadPersistence(new EphemeralDocumentStore(), new EphemeralAssetTransport());
  }
  if (openStandalone) {
    const { store, assets } = await openStandalone();
    return await loadPersistence(store, assets);
  }
  return await loadPersistence(new CoreUiDocumentStore(), new CoreUiDocumentAssets());
}

async function loadPersistence<
  T extends CoreUiDocumentStore | EphemeralDocumentStore | ManagedDocumentStore,
>(store: T, assets: ManagedAssetTransport): Promise<T> {
  await store.bootstrap();
  const profile = store.get<UserProfile>("profile", "user") ?? {};
  if (!profile.firstSeenTime) {
    try {
      await store.commit([
        {
          family: "profile",
          key: "user",
          value: {
            ...profile,
            firstSeenTime: new Date().toISOString(),
            firstSeenTimeIsFirstLoad: profile.currentLayoutId == undefined,
          },
        },
      ]);
    } catch (error) {
      // On first launch two tabs may read the empty profile. The web store
      // rereads the winner after a conflict. Never replay our stale profile.
      if (
        !(error instanceof ManagedRequestError) ||
        error.code !== "conflict" ||
        !(store instanceof CoreUiDocumentStore) ||
        !store.get<UserProfile>("profile", "user")?.firstSeenTime
      ) {
        throw error;
      }
      // Reset the failed save state and load the winner's related layout.
      await store.bootstrap();
      if (!store.get<UserProfile>("profile", "user")?.firstSeenTime) {
        throw error;
      }
    }
  }
  documentStore = store;
  assetTransport = assets;
  return store;
}

export function getManagedDocumentStore(): ManagedDocumentStorage {
  if (!documentStore) {
    throw new Error("Managed persistence must load before the application starts");
  }
  return documentStore;
}

export function getManagedAssetTransport(): ManagedAssetTransport {
  if (!assetTransport) {
    throw new Error("Managed extension transport is not initialized");
  }
  return assetTransport;
}

export function reloadManagedApplication(): void {
  window.location.reload();
}
