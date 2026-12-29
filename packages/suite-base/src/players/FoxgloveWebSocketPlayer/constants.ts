// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

/** Suppress warnings about messages on unknown subscriptions if the susbscription was recently canceled. */
export const SUBSCRIPTION_WARNING_SUPPRESSION_MS = 2000;

export const ZERO_TIME = Object.freeze({ sec: 0, nsec: 0 });
export const GET_ALL_PARAMS_REQUEST_ID = "get-all-params";
export const GET_ALL_PARAMS_PERIOD_MS = 15000;
export const ROS_ENCODINGS = ["ros1", "cdr"];
export const SUPPORTED_PUBLICATION_ENCODINGS = ["json", ...ROS_ENCODINGS];
export const FALLBACK_PUBLICATION_ENCODING = "json";
export const SUPPORTED_SERVICE_ENCODINGS = ["json", ...ROS_ENCODINGS];

/**
 * When the tab is inactive setTimeout's are throttled to at most once per second.
 * Because the MessagePipeline listener uses timeouts to resolve its promises, it throttles our ability to
 * emit a frame more than once per second. In the websocket player this was causing
 * an accumulation of messages that were waiting to be emitted, this could keep growing
 * indefinitely if the rate at which we emit a frame is low enough.
 * 400MB
 */
export const CURRENT_FRAME_MAXIMUM_SIZE_BYTES = 400 * 1024 * 1024;

// The raw worker bridge has its own admission budget before the parsed frame
// queue: payload bytes include the single in-flight batch, and frame count
// independently bounds tiny/control-message work. These are resource budgets,
// not a heap measurement or a rendering-rate limit.
export const WORKER_BUFFER_MAXIMUM_SIZE_BYTES = CURRENT_FRAME_MAXIMUM_SIZE_BYTES;
export const WORKER_BUFFER_MAXIMUM_MESSAGES = 4096;
export const WORKER_BATCH_MAXIMUM_MESSAGES = 128;
export const WORKER_BATCH_TARGET_SIZE_BYTES = 64 * 1024;

// Per-emit drain floor and byte cap. Above 256 active subscribed topics (e.g.
// 100-robot fleets with 6+ topics/robot), the drain message ceiling scales with
// activeTopicCount * 2 so one 30 Hz swarm tick does not split across multiple
// React/MessagePipeline commit cycles while staying within the 16 MiB bound.
export const MIN_MESSAGES_PER_DRAIN = 512;
export const MAX_BYTES_PER_DRAIN = 16 * 1024 * 1024;

// Minimum interval between fresh #topicsStats Map identity clones during steady-state
// streaming. Structural changes (new topic keys) still mint immediately.
export const TOPIC_STATS_EMIT_INTERVAL_MS = 250;
