#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2027
 #
 # This program is a free software product. You can redistribute it and/or
 # modify it under the terms of the GNU Affero General Public License (AGPL)
 # version 3 as published by the Free Software Foundation, together with the
 # additional terms provided in the LICENSE file.
 #
 # This program is distributed WITHOUT ANY WARRANTY; without even the implied
 # warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. For
 # details, see the GNU AGPL at: https://www.gnu.org/licenses/agpl-3.0.html
 #
 # You can contact Ascensio System SIA by email at info@onlyoffice.com
 # or by postal mail at 20A-6 Ernesta Birznieka-Upisha Street, Riga,
 # LV-1050, Latvia, European Union.
 #
 # The interactive user interfaces in modified versions of the Program
 # are required to display Appropriate Legal Notices in accordance with
 # Section 5 of the GNU AGPL version 3.
 #
 # No trademark rights are granted under this License.
 #
 # All non-code elements of the Product, including illustrations,
 # icon sets, and technical writing content, are licensed under the
 # Creative Commons Attribution-ShareAlike 4.0 International License:
 # https://creativecommons.org/licenses/by-sa/4.0/legalcode
 #
 # This license applies only to such non-code elements and does not
 # modify or replace the licensing terms applicable to the Program's
 # source code, which remains licensed under the GNU Affero General
 # Public License v3.
 #
 # SPDX-License-Identifier: AGPL-3.0-only
 #


set -e

# The entry scripts of earlier releases do not load all the shared helpers
declare -F limit_rabbitmq_to_loopback >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

check_hardware 40960 8000 4

ARCH="$(dpkg --print-architecture)"
[[ "$ARCH" =~ ^(amd64|arm64)$ ]] || die "${product_name} doesn't support architecture '$ARCH'"

detect_debian_release
if [ "$ARCH" = "arm64" ] && [[ ! "$DIST" =~ ^(ubuntu|debian)$ ]]; then
    die "${product_name} on architecture '$ARCH' is supported only on Debian and Ubuntu (detected '${DIST}'). Please use a Docker installation."
fi

check_debian_release 22 12
if [ "$DIST" = "ubuntu" ] && ! [[ "$REV" =~ ^[0-9]*[02468]\.04$ ]]; then
    die "only LTS versions of Ubuntu are supported, and ${DIST} ${REV} is not one. Please consider upgrading to an LTS version or using a Docker installation."
fi
