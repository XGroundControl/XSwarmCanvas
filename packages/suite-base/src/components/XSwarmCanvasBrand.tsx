// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0

import { SvgIcon, type SvgIconProps } from "@mui/material";

export function XSwarmCanvasMark(props: SvgIconProps): React.JSX.Element {
  return (
    <SvgIcon viewBox="0 0 32 32" {...props}>
      <path
        d="M6 21 11 8l15 3-5 13L6 21Zm5-13 10 16M6 21l20-10"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.7"
        strokeLinejoin="round"
      />
      <circle cx="6" cy="21" r="3.3" />
      <circle cx="11" cy="8" r="3.3" />
      <circle cx="26" cy="11" r="3.3" />
      <circle cx="21" cy="24" r="3.3" />
    </SvgIcon>
  );
}

export function XSwarmCanvasBrand(props: SvgIconProps): React.JSX.Element {
  return (
    <SvgIcon titleAccess="XSwarmCanvas" viewBox="0 0 261 40" {...props}>
      <XSwarmCanvasMark x="0" y="2" width="36" height="36" sx={{ width: 36, height: 36 }} />
      <text
        x="43"
        y="29"
        fontFamily="system-ui, sans-serif"
        fontSize="26"
        fontWeight="650"
        letterSpacing="-0.7"
      >
        XSwarmCanvas
      </text>
    </SvgIcon>
  );
}
