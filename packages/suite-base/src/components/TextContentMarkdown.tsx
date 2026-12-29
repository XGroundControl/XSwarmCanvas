// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-FileCopyrightText: Copyright (C) 2026 XGC-Team
// SPDX-License-Identifier: MPL-2.0

// This Source Code Form is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/
//
// This file incorporates work covered by the following copyright and
// permission notice:
//
//   Copyright 2018-2021 Cruise LLC
//
//   This source code is licensed under the Apache License, Version 2.0,
//   found at http://www.apache.org/licenses/LICENSE-2.0
//   You may not use this file except in compliance with the License.

import { Link } from "@mui/material";
import { useCallback, useContext } from "react";
import Markdown, { type Options } from "react-markdown";
import rehypeRaw from "rehype-raw";

import LinkHandlerContext from "@lichtblick/suite-base/context/LinkHandlerContext";

type TextContentMarkdownProps = {
  children: string;
  allowMarkdownHtml?: boolean;
};

export default function TextContentMarkdown(
  props: TextContentMarkdownProps,
): React.JSX.Element {
  const { children, allowMarkdownHtml } = props;
  const handleLink = useContext(LinkHandlerContext);

  const linkRenderer = useCallback(
    (linkProps: React.AnchorHTMLAttributes<HTMLAnchorElement>) => {
      return (
        <Link
          color="primary"
          underline="hover"
          variant="inherit"
          href={linkProps.href}
          rel="noopener noreferrer"
          onClick={(event) => {
            handleLink(event, linkProps.href ?? "");
          }}
          target="_blank"
        >
          {linkProps.children}
        </Link>
      );
    },
    [handleLink],
  );

  return (
    <Markdown
      rehypePlugins={allowMarkdownHtml === true ? ([rehypeRaw] as Options["rehypePlugins"]) : []}
      components={{ a: linkRenderer }}
    >
      {children}
    </Markdown>
  );
}
