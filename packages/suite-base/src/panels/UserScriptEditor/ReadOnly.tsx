// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

import { Box, Typography } from "@mui/material";

import Panel from "@lichtblick/suite-base/components/Panel";
import PanelToolbar from "@lichtblick/suite-base/components/PanelToolbar";
import Stack from "@lichtblick/suite-base/components/Stack";
import {
  LayoutState,
  useCurrentLayoutSelector,
} from "@lichtblick/suite-base/context/CurrentLayoutContext";

import Config from "./Config";

const selectScripts = (state: LayoutState) => state.selectedLayout?.data?.userNodes;

export function ReadOnlyScripts({ config }: { config: Config }): React.JSX.Element {
  const scripts = Object.entries(useCurrentLayoutSelector(selectScripts) ?? {});
  return (
    <Stack fullHeight>
      <PanelToolbar />
      <Box sx={{ overflow: "auto", p: 2 }}>
        <Typography variant="subtitle1">Saved scripts</Typography>
        <Typography variant="body2" color="text.secondary" sx={{ mb: 2 }}>
          Scripts in this layout can still run. To edit them, open the layout in a build with the
          script editor enabled.
        </Typography>
        {scripts.length === 0 && <Typography>No scripts in this layout.</Typography>}
        {scripts.map(([id, script]) => (
          <details key={id} open={id === config.selectedNodeId}>
            <summary>{script.name}</summary>
            <Box component="pre" sx={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>
              {script.sourceCode}
            </Box>
          </details>
        ))}
      </Box>
    </Stack>
  );
}

// Read the existing selection without changing panel settings or userNodes.
ReadOnlyScripts.panelType = "NodePlayground";
const defaultConfig: Config = {};
ReadOnlyScripts.defaultConfig = defaultConfig;

export default Panel(ReadOnlyScripts);
