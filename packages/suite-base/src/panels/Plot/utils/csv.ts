// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import { Immutable, Time } from "@lichtblick/suite";
import type { Bounds1D } from "@lichtblick/suite-base/components/TimeBasedChart/types";
import {
  CsvDataset,
  CsvTimeWindow,
} from "@lichtblick/suite-base/panels/Plot/builders/IDatasetsBuilder";
import { downloadFiles } from "@lichtblick/suite-base/util/download";
import { formatTimeRaw } from "@lichtblick/suite-base/util/time";

import { PlotXAxisVal } from "./config";
import type { OriginalValue } from "./datum";

// Quoted paths and string values can contain commas, line endings and quotes.
// String() preserves all digits for bigint, unlike conversion through Number.
function csvLine(cells: readonly OriginalValue[]): string {
  return cells
    .map((cell) => {
      const text =
        cell != undefined && typeof cell === "object"
          ? (JSON.stringify(cell) ?? "")
          : String(cell ?? "");
      return /[",\r\n]/.test(text) ? `"${text.replaceAll('"', '""')}"` : text;
    })
    .join(",");
}

function getCSVRow(label: string, data: CsvDataset["data"][0]) {
  const { x, receiveTime, headerStamp, value } = data;
  const receiveTimeFloat = formatTimeRaw(receiveTime);
  const stampTime = headerStamp ? formatTimeRaw(headerStamp) : "";
  return [x, receiveTimeFloat, stampTime, label, value];
}

const getCSVColName = (xAxisVal: PlotXAxisVal): string => {
  switch (xAxisVal) {
    case "custom":
    case "currentCustom":
      return "x value";
    case "index":
      return "index";
    case "timestamp":
      return "elapsed time";
  }
  return "x";
};

function generateCSV(datasets: Immutable<CsvDataset[]>, xAxisVal: PlotXAxisVal): string {
  const headLine = [getCSVColName(xAxisVal), "receive time", "header.stamp", "topic", "value"];
  const combinedLines = [csvLine(headLine)];
  for (const dataset of datasets) {
    for (const datum of dataset.data) {
      combinedLines.push(csvLine(getCSVRow(dataset.label, datum)));
    }
  }
  return combinedLines.join("\n");
}

// A row describes one retained observation, with no interpolation. Logger-wide
// ULog dropouts cannot be attributed to a particular series here.
function generateTimeWindowCSV(snapshot: Immutable<CsvTimeWindow>): string {
  const lines = [
    "series_index,topic,message_path,time_source,window_start_s,window_end_s,elapsed_s,receive_time_s,header_stamp_s,value,value_type",
  ];
  for (const series of snapshot.datasets) {
    const prefix = csvLine([
      series.configIndex,
      series.topic,
      series.label,
      series.timestampMethod,
      snapshot.bounds.min,
      snapshot.bounds.max,
    ]);
    for (const { x, receiveTime, headerStamp, value } of series.data) {
      const isTime = value != undefined && typeof value === "object";
      const row = csvLine([
        x,
        formatTimeRaw(receiveTime),
        headerStamp ? formatTimeRaw(headerStamp) : "",
        value,
        value == undefined ? "missing" : isTime ? "time" : typeof value,
      ]);
      lines.push(`${prefix},${row}`);
    }
  }
  return lines.join("\n");
}

function downloadTimeWindowCSV(filename: string, snapshot: Immutable<CsvTimeWindow>): void {
  saveCSV(`${filename}-window`, generateTimeWindowCSV(snapshot));
}

function downloadCSV(
  filename: string,
  datasets: Immutable<CsvDataset[]>,
  xAxisVal: PlotXAxisVal,
): void {
  saveCSV(filename, generateCSV(datasets, xAxisVal));
}

function saveCSV(filename: string, csvData: string): void {
  const blob = new Blob([csvData], { type: "text/csv;charset=utf-8;" });
  downloadFiles([{ blob, fileName: `${filename}.csv` }]);
}

type CustomXYDatum = {
  sampleIndex: number;
  receiveTime: Time;
  xNumeric: number;
  xValue: OriginalValue;
  yNumeric: number;
  yValue: OriginalValue;
};

type CsvCustomXYWindow = {
  xBounds: Bounds1D;
  yBounds: Bounds1D;
  xTopic: string;
  xMessagePath: string;
  datasets: {
    configIndex: number;
    yTopic: string;
    yMessagePath: string;
    data: CustomXYDatum[];
  }[];
};

const CUSTOM_XY_CSV_HEADER =
  "series_index,x_topic,x_message_path,y_topic,y_message_path,x_window_min,x_window_max,y_window_min,y_window_max,sample_index,receive_time_s,x_value,x_value_type,y_value,y_value_type";

function classifyCsvValueType(value: OriginalValue): string {
  if (value == undefined) {
    return "missing";
  }
  if (typeof value === "object") {
    return "time";
  }
  return typeof value;
}

// Visible-viewport slicing for xAxisVal === "custom" (e.g. spatial XY trajectories).
// Preserves lossless OriginalValue (including bigint and null -> missing) on both axes
// with zero downsampling, zero interpolation, and zero off-screen guard points.
function sliceCustomXYWindow(
  xTopic: string,
  xMessagePath: string,
  xItems: readonly { numeric: number; originalValue: OriginalValue; receiveTime: Time }[],
  ySeries: readonly {
    configIndex: number;
    enabled: boolean;
    yTopic: string;
    yMessagePath: string;
    items: readonly { numeric: number; originalValue: OriginalValue; receiveTime: Time }[];
  }[],
  xBounds: Bounds1D,
  yBounds: Bounds1D,
): CsvCustomXYWindow {
  if (
    !Number.isFinite(xBounds.min) ||
    !Number.isFinite(xBounds.max) ||
    !Number.isFinite(yBounds.min) ||
    !Number.isFinite(yBounds.max) ||
    xBounds.min > xBounds.max ||
    yBounds.min > yBounds.max
  ) {
    throw new Error("Invalid finite XY window bounds");
  }
  const datasets: CsvCustomXYWindow["datasets"] = [];
  for (const series of ySeries) {
    if (!series.enabled) {
      continue;
    }
    const n = Math.min(xItems.length, series.items.length);
    const data: CustomXYDatum[] = [];
    for (let i = 0; i < n; i++) {
      const xItem = xItems[i];
      const yItem = series.items[i];
      if (xItem == undefined || yItem == undefined) {
        continue;
      }
      const xFinite = Number.isFinite(xItem.numeric);
      const yFinite = Number.isFinite(yItem.numeric);
      const xIn = xFinite
        ? xItem.numeric >= xBounds.min && xItem.numeric <= xBounds.max
        : xItem.originalValue === null;
      const yIn = yFinite
        ? yItem.numeric >= yBounds.min && yItem.numeric <= yBounds.max
        : yItem.originalValue === null;
      if (xIn && yIn) {
        data.push({
          sampleIndex: i,
          receiveTime: xItem.receiveTime,
          xNumeric: xItem.numeric,
          xValue: xItem.originalValue,
          yNumeric: yItem.numeric,
          yValue: yItem.originalValue,
        });
      }
    }
    datasets.push({
      configIndex: series.configIndex,
      yTopic: series.yTopic,
      yMessagePath: series.yMessagePath,
      data,
    });
  }
  return { xBounds, yBounds, xTopic, xMessagePath, datasets };
}

function generateCustomXYWindowCSV(snapshot: Immutable<CsvCustomXYWindow>): string {
  const lines = [CUSTOM_XY_CSV_HEADER];
  for (const series of snapshot.datasets) {
    const prefix = csvLine([
      series.configIndex,
      snapshot.xTopic,
      snapshot.xMessagePath,
      series.yTopic,
      series.yMessagePath,
      snapshot.xBounds.min,
      snapshot.xBounds.max,
      snapshot.yBounds.min,
      snapshot.yBounds.max,
    ]);
    for (const datum of series.data) {
      const row = csvLine([
        datum.sampleIndex,
        formatTimeRaw(datum.receiveTime),
        datum.xValue,
        classifyCsvValueType(datum.xValue),
        datum.yValue,
        classifyCsvValueType(datum.yValue),
      ]);
      lines.push(`${prefix},${row}`);
    }
  }
  return lines.join("\n");
}

function downloadCustomXYWindowCSV(filename: string, snapshot: Immutable<CsvCustomXYWindow>): void {
  saveCSV(`${filename}-xy-window`, generateCustomXYWindowCSV(snapshot));
}

export type { CsvCustomXYWindow, CustomXYDatum };
export {
  CUSTOM_XY_CSV_HEADER,
  downloadCSV,
  downloadCustomXYWindowCSV,
  downloadTimeWindowCSV,
  generateCSV,
  generateCustomXYWindowCSV,
  generateTimeWindowCSV,
  sliceCustomXYWindow,
};
