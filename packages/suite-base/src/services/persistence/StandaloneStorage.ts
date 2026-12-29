// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

import { encodeCoreUiKey, type CoreUiDocument, type CoreUiMetadata } from "./CoreUiDocumentClient";
import { CoreUiDocumentStore, type WebDocumentClient } from "./CoreUiDocumentStore";
import {
  managedAssetSha256,
  verifyManagedAsset,
  type ManagedAssetReference,
  type ManagedAssetTransport,
} from "./ManagedAsset";
import { ManagedRequestError } from "./ManagedDocumentStore.types";

async function openDatabase(): Promise<IDBDatabase> {
  return await new Promise((resolve, reject) => {
    const request = indexedDB.open("xswarmcanvas.standalone", 1);
    let blocked = false;
    request.onupgradeneeded = () => {
      request.result.createObjectStore("documents");
      request.result.createObjectStore("assets");
    };
    request.onblocked = () => {
      blocked = true;
      reject(new Error("Close other XSwarmCanvas tabs before upgrading storage"));
    };
    request.onerror = () => {
      reject(request.error ?? new Error("IndexedDB open failed"));
    };
    request.onsuccess = () => {
      const db = request.result;
      db.onversionchange = () => {
        db.close();
      };
      if (blocked) {
        db.close();
        return;
      }
      resolve(db);
    };
  });
}

// Wait for the transaction, not just put() success. A quota error can still abort a write.
async function completed<T>(request: IDBRequest<T>): Promise<T> {
  return await new Promise((resolve, reject) => {
    const transaction = request.transaction!;
    transaction.oncomplete = () => {
      resolve(request.result);
    };
    transaction.onabort = () => {
      reject(transaction.error ?? new Error("Local transaction aborted"));
    };
  });
}

class LocalDocuments implements WebDocumentClient {
  public constructor(private readonly db: IDBDatabase) {}

  public async list(kind: string, after = ""): Promise<{ items: CoreUiDocument[]; next: string }> {
    const docs = this.db.transaction("documents").objectStore("documents");
    const page = IDBKeyRange.bound([kind, after], [kind, []], true);
    const items: CoreUiDocument[] = await completed(docs.getAll(page, 101));
    const next = items.length > 100 ? items[99]!.id : "";
    return { items: items.slice(0, 100), next };
  }

  public async get(kind: string, key: string): Promise<CoreUiDocument | undefined> {
    const docs = this.db.transaction("documents").objectStore("documents");
    return await completed(
      docs.get([kind, encodeCoreUiKey(key)]) as IDBRequest<CoreUiDocument | undefined>,
    );
  }

  public async put(
    kind: string,
    key: string,
    value: unknown,
    expectedRevision: string,
    encodedBody?: string,
  ): Promise<CoreUiMetadata> {
    const body = encodedBody ?? JSON.stringify({ key, value })!;
    const size = new TextEncoder().encode(body).length;
    return (await this.#write(kind, key, expectedRevision, { value, size, body }))!;
  }

  public async delete(kind: string, key: string, expectedRevision: string): Promise<void> {
    await this.#write(kind, key, expectedRevision);
  }

  // The read, comparison and write share one transaction across tabs. Keep a monotonic
  // counter under a scalar key outside every [family, id] range, even after deletion.
  async #write(
    kind: string,
    key: string,
    expected: string,
    update?: { value: unknown; size: number; body: string },
  ): Promise<CoreUiMetadata | undefined> {
    const id = encodeCoreUiKey(key);
    return await new Promise((resolve, reject) => {
      const tx = this.db.transaction("documents", "readwrite");
      const docs = tx.objectStore("documents");
      const previous = docs.get([kind, id]);
      const counter = docs.get("revision");
      const count = docs.count();
      let result: CoreUiMetadata | undefined;
      let failure: Error | undefined;
      tx.onabort = () => {
        reject(failure ?? tx.error ?? new Error("Local save aborted"));
      };
      tx.oncomplete = () => {
        resolve(result);
      };
      count.onsuccess = () => {
        const record = previous.result as CoreUiDocument | undefined;
        if (!record && !update) {
          return; // Repeated DELETE is idempotent even with a stale revision.
        }
        if ((record?.revision ?? "0") !== expected) {
          failure = new ManagedRequestError("Document changed in another tab", "conflict");
          tx.abort();
          return;
        }
        if (record && JSON.stringify(record.body) === update?.body) {
          result = record;
          return;
        }
        // Include the scalar counter in the count. Never persist more than bootstrap can read.
        if (update && !record && count.result >= 1025) {
          failure = new Error("Document count limit exceeded");
          tx.abort();
          return;
        }
        const revision = ((counter.result as number | undefined) ?? 0) + 1;
        docs.put(revision, "revision");
        result = {
          kind,
          id,
          revision: String(revision),
          updatedAt: new Date().toISOString(),
          size: update?.size ?? 0,
        };
        if (update) {
          docs.put({ ...result, body: { key, value: update.value } }, [kind, id]);
        } else {
          docs.delete([kind, id]);
        }
      };
    });
  }
}

class LocalAssets implements ManagedAssetTransport {
  public constructor(private readonly db: IDBDatabase) {}

  public async publish(bytes: Uint8Array): Promise<ManagedAssetReference> {
    if (bytes.length < 1 || bytes.length > 8 * 1024 * 1024) {
      throw new Error("Extension archive must contain 1 byte to 8 MiB");
    }
    const content = new Uint8Array(bytes);
    const sha256 = await managedAssetSha256(content);
    // Reinstalling a version cannot replace bytes referenced by an earlier document.
    const id = `local-${sha256}`;
    const assets = this.db.transaction("assets", "readwrite").objectStore("assets");
    await completed(assets.put(content, id));
    return { owner: "lichtblick", asset_id: id, sha256, bytes: content.length };
  }

  public async load(asset: ManagedAssetReference): Promise<Uint8Array> {
    if (asset.asset_id !== `local-${asset.sha256}` || !/^[a-f0-9]{64}$/.test(asset.sha256)) {
      throw new Error("Invalid standalone asset reference");
    }
    const assets = this.db.transaction("assets").objectStore("assets");
    const bytes = await completed(assets.get(asset.asset_id) as IDBRequest<Uint8Array | undefined>);
    if (!bytes) {
      throw new Error("Missing standalone extension archive");
    }
    await verifyManagedAsset(bytes, asset);
    return bytes;
  }
}

export async function openStandaloneStorage(): Promise<{
  store: CoreUiDocumentStore;
  assets: ManagedAssetTransport;
}> {
  const db = await openDatabase();
  return { store: new CoreUiDocumentStore(new LocalDocuments(db)), assets: new LocalAssets(db) };
}
