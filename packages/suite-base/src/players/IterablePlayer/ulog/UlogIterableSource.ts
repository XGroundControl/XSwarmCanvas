// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/
import Logger from "@lichtblick/log";
import { ros1 } from "@lichtblick/rosmsg-msgs-common";
import { Time, fromMicros, isTimeInRangeInclusive, toMicroSec } from "@lichtblick/rostime";
import { MessageEvent, Metadata } from "@lichtblick/suite";
import { Topic, TopicStats, PlayerAlert } from "@lichtblick/suite-base/players/types";
import { RosDatatypes } from "@lichtblick/suite-base/types/RosDatatypes";
import { MessageType, ULog } from "@lichtblick/ulog";
import { BlobReader } from "@lichtblick/ulog/web";

import { messageDefinitionToRos, logLevelToRosout } from "./support";
import {
  IIterableSource,
  IteratorResult,
  Initialization,
  MessageIteratorArgs,
  GetBackfillMessagesArgs,
} from "../IIterableSource";

type UlogOptions = { type: "file"; file: File };
type UlogTopic = { name: string; schemaName: string };
export type UlogDropoutRecord = { index: number; rawStartUs: bigint; durationMs: number };

const CHUNK_SIZE = 1024 * 1024;
const LOG_TOPIC = "Log";
// PX4 writes a few latched pre-flight uORB samples whose internal timestamps precede header.timestamp
// by seconds or minutes; include samples within 1s of header.timestamp in the active timeline and
// retain earlier latched samples for getBackfillMessages() so no state is silently lost.
const HEADER_PREROLL_US = 1_000_000n;

const log = Logger.getLogger(__filename);

// The reader indexes all records at open(), but its subscriptions map discards multi_id and
// timeRange() stamps non-data AddLogged records with 0n before the first Data sample.
// Read the existing in-memory index once to capture multi_id topics, true active time bounds,
// pre-start latched backfill state, and stream-anchored logger dropout intervals in a single pass.
async function indexTopics(ulog: ULog) {
  const byId = new Map<number, UlogTopic>();
  const topics: Topic[] = [{ name: LOG_TOPIC, schemaName: "rosgraph_msgs/Log" }];
  const stats = new Map<string, TopicStats>([[LOG_TOPIC, { numMessages: ulog.logCount() ?? 0 }]]);
  const counts = ulog.dataMessageCounts()!;
  let dropouts = 0;
  let durationMs = 0;
  const dropoutRecords: UlogDropoutRecord[] = [];
  const preHeaderLatched = new Map<string, MessageEvent>();
  let preHeaderLatchedCount = 0;

  const headerTimestampUs = ulog.header?.timestamp ?? 0n;
  const activeFloorUs =
    headerTimestampUs > HEADER_PREROLL_US ? headerTimestampUs - HEADER_PREROLL_US : 0n;

  let lastTimestampUs: bigint | undefined;
  let minMessageTsUs: bigint | undefined;
  let minActiveTsUs: bigint | undefined;
  let maxMessageTsUs: bigint | undefined;

  for await (const msg of ulog.readMessages()) {
    if (msg.type === MessageType.Data) {
      const ts = (msg.value as { timestamp?: bigint }).timestamp;
      if (typeof ts === "bigint") {
        lastTimestampUs = ts;
        if (ts > 0n) {
          if (minMessageTsUs == undefined || ts < minMessageTsUs) {
            minMessageTsUs = ts;
          }
          if (maxMessageTsUs == undefined || ts > maxMessageTsUs) {
            maxMessageTsUs = ts;
          }
          if (headerTimestampUs > 0n && ts < activeFloorUs) {
            preHeaderLatchedCount++;
            const sub = byId.get(msg.msgId);
            if (sub) {
              preHeaderLatched.set(sub.name, {
                topic: sub.name,
                receiveTime: fromMicros(Number(ts)),
                message: msg.value,
                sizeInBytes: msg.data.byteLength,
                schemaName: sub.schemaName,
              });
            }
          } else if (minActiveTsUs == undefined || ts < minActiveTsUs) {
            minActiveTsUs = ts;
          }
        }
      }
      continue;
    }
    if (msg.type === MessageType.Log || msg.type === MessageType.LogTagged) {
      const ts = msg.timestamp;
      lastTimestampUs = ts;
      if (ts > 0n) {
        if (minMessageTsUs == undefined || ts < minMessageTsUs) {
          minMessageTsUs = ts;
        }
        if (maxMessageTsUs == undefined || ts > maxMessageTsUs) {
          maxMessageTsUs = ts;
        }
        if (!(headerTimestampUs > 0n && ts < activeFloorUs)) {
          if (minActiveTsUs == undefined || ts < minActiveTsUs) {
            minActiveTsUs = ts;
          }
        }
      }
      continue;
    }
    if (msg.type === MessageType.Dropout) {
      dropoutRecords.push({
        index: dropouts,
        rawStartUs: lastTimestampUs ?? minActiveTsUs ?? headerTimestampUs,
        durationMs: msg.duration,
      });
      dropouts++;
      durationMs += msg.duration;
      continue;
    }
    if (msg.type !== MessageType.AddLogged) {
      continue;
    }

    // Unqualified paths in existing layouts continue to select instance zero.
    const { msgId, multiId, messageName: schemaName } = msg;
    const name = multiId === 0 ? schemaName : `${schemaName}/instance_${multiId}`;
    const previous = byId.get(msgId);
    if (previous) {
      if (previous.name !== name || previous.schemaName !== schemaName) {
        throw new Error(`Ambiguous ULog subscription for message ID ${msgId}`);
      }
      continue;
    }
    if (schemaName.includes("/") || name === LOG_TOPIC) {
      throw new Error(`Reserved ULog topic name: ${schemaName}`);
    }
    const topic = { name, schemaName };
    byId.set(msgId, topic);
    const count = counts.get(msgId) ?? 0;
    if (count > 0) {
      if (!stats.has(name)) {
        topics.push(topic);
      }
      stats.set(name, { numMessages: (stats.get(name)?.numMessages ?? 0) + count });
    }
  }
  const alerts: PlayerAlert[] = [];
  if (dropouts > 0) {
    alerts.push({
      severity: "warn",
      message: `ULog: ${dropouts} dropout record${dropouts === 1 ? "" : "s"} (${durationMs} ms total). Gaps are reported by the logger, not per topic.`,
    });
  }
  return {
    byId,
    topics,
    stats,
    alerts,
    dropoutRecords,
    durationMs,
    minMessageTsUs,
    minActiveTsUs,
    maxMessageTsUs,
    preHeaderLatched,
    preHeaderLatchedCount,
  };
}

export class UlogIterableSource implements IIterableSource {
  #options: UlogOptions;
  #ulog?: ULog;
  #topicsById = new Map<number, UlogTopic>();
  #preHeaderLatched = new Map<string, MessageEvent>();
  #start?: Time;
  #end?: Time;

  public constructor(options: UlogOptions) {
    this.#options = options;
  }

  public async initialize(): Promise<Initialization> {
    const file = this.#options.file;
    const bytes = this.#options.file.size;
    log.debug(`initialize(${bytes} bytes)`);

    const startTime = performance.now();
    this.#ulog = new ULog(new BlobReader(file), { chunkSize: CHUNK_SIZE });
    await this.#ulog.open();
    const durationMs = performance.now() - startTime;
    log.debug(`opened in ${durationMs.toFixed(2)}ms`);

    const {
      byId,
      topics,
      stats: topicStats,
      alerts,
      dropoutRecords,
      durationMs: dropoutDurationMs,
      minMessageTsUs,
      minActiveTsUs,
      maxMessageTsUs,
      preHeaderLatched,
      preHeaderLatchedCount,
    } = await indexTopics(this.#ulog);
    this.#topicsById = byId;
    this.#preHeaderLatched = preHeaderLatched;

    const rawRange = this.#ulog.timeRange() ?? [0n, 0n];
    const header = this.#ulog.header!;
    // Eliminate both the 0n AddLogged index artifact and multi-minute latched pre-flight voids,
    // while keeping zero-message files and synthetic header.timestamp==0n fixtures safe.
    const startUs =
      header.timestamp > 0n && minActiveTsUs != undefined
        ? minActiveTsUs
        : (minMessageTsUs ?? rawRange[0]);
    const endUs = maxMessageTsUs ?? rawRange[1];
    const start = fromMicros(Number(startUs));
    const end = fromMicros(Number(endUs));

    const datatypes: RosDatatypes = new Map();
    datatypes.set("rosgraph_msgs/Log", ros1["rosgraph_msgs/Log"]);

    for (const msgDef of header.definitions.values()) {
      datatypes.set(msgDef.name, messageDefinitionToRos(msgDef));
    }

    log.debug(`message definitions parsed`);

    this.#start = start;
    this.#end = end;

    const metadata: Metadata[] = [
      {
        name: "ulog.time_bounds",
        metadata: {
          raw_index_start_us: rawRange[0].toString(),
          raw_index_end_us: rawRange[1].toString(),
          header_start_us: header.timestamp.toString(),
          earliest_latched_us: (minMessageTsUs ?? startUs).toString(),
          data_start_us: startUs.toString(),
          data_end_us: endUs.toString(),
          pre_header_latched_count: String(preHeaderLatchedCount),
          trimmed_zero_sentinel: String(rawRange[0] === 0n && startUs > 0n),
        },
      },
    ];
    if (dropoutRecords.length > 0) {
      metadata.push({
        name: "ulog.dropouts",
        metadata: {
          count: String(dropoutRecords.length),
          total_duration_ms: String(dropoutDurationMs),
          scope: "logger_wide",
          records_json:
            JSON.stringify(dropoutRecords.map((r) => [r.rawStartUs.toString(), r.durationMs])) ??
            "[]",
        },
      });
    }

    return {
      start,
      end,
      topics,
      datatypes,
      profile: "ulog",
      alerts,
      metadata,
      publishersByTopic: new Map(),
      topicStats,
    };
  }

  public async *messageIterator(
    args: MessageIteratorArgs,
  ): AsyncIterableIterator<Readonly<IteratorResult>> {
    if (this.#ulog == undefined) {
      throw new Error(`UlogDataProvider is not initialized`);
    }

    const topics = args.topics;
    const start = args.start ?? this.#start;
    const end = args.end ?? this.#end;

    if (!start || !end) {
      throw new Error(`UlogDataProvider is not initialized`);
    }

    if (topics.size === 0) {
      return;
    }

    const startTime = BigInt(Math.floor(toMicroSec(start)));
    const endTime = BigInt(Math.floor(toMicroSec(end)));

    for await (const msg of this.#ulog.readMessages({ startTime, endTime })) {
      if (msg.type === MessageType.Data) {
        const timestamp = (msg.value as { timestamp: bigint }).timestamp;
        const receiveTime = fromMicros(Number(timestamp));
        const sub = this.#topicsById.get(msg.msgId);
        const topic = sub?.name;
        if (topic && topics.has(topic) && isTimeInRangeInclusive(receiveTime, start, end)) {
          yield {
            type: "message-event",
            msgEvent: {
              topic,
              receiveTime,
              message: msg.value,
              sizeInBytes: msg.data.byteLength,
              schemaName: sub.schemaName,
            },
          };
        }
      } else if (msg.type === MessageType.Log || msg.type === MessageType.LogTagged) {
        const receiveTime = fromMicros(Number(msg.timestamp));
        if (topics.has(LOG_TOPIC) && isTimeInRangeInclusive(receiveTime, start, end)) {
          yield {
            type: "message-event",
            msgEvent: {
              topic: LOG_TOPIC,
              receiveTime,
              message: {
                file: "",
                function: "",
                header: { stamp: receiveTime },
                level: logLevelToRosout(msg.logLevel),
                line: 0,
                msg: msg.message,
                name: "",
              },
              schemaName: "rosgraph_msgs/Log",
              sizeInBytes: msg.size,
            },
          };
        }
      }
    }
  }

  public async getBackfillMessages(args: GetBackfillMessagesArgs): Promise<MessageEvent[]> {
    const out: MessageEvent[] = [];
    for (const topic of args.topics.keys()) {
      const latched = this.#preHeaderLatched.get(topic);
      if (latched) {
        out.push(latched);
      }
    }
    return out;
  }
}
