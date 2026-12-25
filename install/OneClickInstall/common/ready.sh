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

# The wait for a warmed up portal, loaded by install-Debian.sh, install-RedHat.sh and install-Docker.sh

# Waits while Files answers 503, so until the code of the first document is warm (older versions answer 200 or 404 at once): wait_for_ready <port> [docker exec <container>]
wait_for_ready() {
    local PORT="$1" STATUS DEADLINE=$((SECONDS + 300))
    shift
    echo -n "Waiting for the portal to warm up..."
    while [ "${SECONDS}" -lt "${DEADLINE}" ]; do
        STATUS=$("$@" curl -s -o /dev/null --noproxy '*' --max-time 5 -w '%{http_code}' "http://127.0.0.1:${PORT}/ready" 2>/dev/null) || true
        case "${STATUS}" in
            "" | 000 | 503) sleep 5 ;;
            *) echo "OK"; return 0 ;;
        esac
    done
    echo "FAILED"
    warn "Files is not ready after 5 minutes: the first document may open slowly; if the portal does not work, check the log of Files."
}
