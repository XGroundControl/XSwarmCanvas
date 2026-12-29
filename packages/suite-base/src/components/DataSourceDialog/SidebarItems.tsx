// SPDX-FileCopyrightText: Copyright (C) 2023-2026 Bayerische Motoren Werke Aktiengesellschaft (BMW AG)<lichtblick@bmwgroup.com>
// SPDX-License-Identifier: MPL-2.0

import { Typography } from "@mui/material";
import { useTranslation } from "react-i18next";

import Stack from "@lichtblick/suite-base/components/Stack";

import DontShowThisAgainCheckbox from "./DontShowThisAgainCheckbox";

export default function SidebarItems(): React.JSX.Element {
  const { t } = useTranslation("openDialog");
  return (
    <Stack fullHeight gap={4} justifyContent="space-between">
      <Stack gap={3}>
        <Stack gap={1}>
          <Typography variant="h5">{t("fleetView")}</Typography>
          <Typography variant="body2" color="text.secondary">
            {t("fleetViewDescription")}
          </Typography>
        </Stack>
        <Stack gap={1}>
          <Typography variant="h5">{t("flightAnalysis")}</Typography>
          <Typography variant="body2" color="text.secondary">
            {t("flightAnalysisDescription")}
          </Typography>
        </Stack>
      </Stack>
      <DontShowThisAgainCheckbox />
    </Stack>
  );
}
