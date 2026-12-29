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

# RabbitMQ settings of the DEB and RPM installers, also loaded by the uninstall scripts

# Makes RabbitMQ and epmd listen only on loopback, with the settings of setup_rabbitmq (install/common/product-configuration, keep in sync). It runs before the package starts RabbitMQ, so that RabbitMQ never listens on all interfaces
limit_rabbitmq_to_loopback() {
    # An installed RabbitMQ keeps its settings
    ! package_installed rabbitmq-server || return 0
    install -d /etc/rabbitmq /etc/systemd/system/epmd.socket.d
    touch /etc/rabbitmq/rabbitmq.conf /etc/rabbitmq/rabbitmq-env.conf
    sed -i '/^[[:space:]]*listeners\.tcp\([.][^=]*\)\?[[:space:]]*=/d; /^[[:space:]]*distribution\.listener\.interface[[:space:]]*=/d' /etc/rabbitmq/rabbitmq.conf
    printf '\nlisteners.tcp.1 = 127.0.0.1:%s\n' "${RABBITMQ_PORT:-5672}" >> /etc/rabbitmq/rabbitmq.conf
    printf '{host, {127,0,0,1}, ["%s"]}.\n{lookup, [file,native]}.\n' "$(hostname -s)" > /etc/rabbitmq/apps_erl_inetrc
    delete_erlang_loopback_settings
    printf 'export ERL_EPMD_ADDRESS=127.0.0.1\nexport ERL_INETRC=/etc/rabbitmq/apps_erl_inetrc\nSERVER_ADDITIONAL_ERL_ARGS="${SERVER_ADDITIONAL_ERL_ARGS:-} -kernel inet_dist_use_interface {127,0,0,1}"\n' >> /etc/rabbitmq/rabbitmq-env.conf
    printf '[Socket]\nListenStream=\nListenStream=127.0.0.1:4369\n' > /etc/systemd/system/epmd.socket.d/apps.conf
    systemctl daemon-reload
    # An epmd socket left by an earlier Erlang has to reopen on loopback
    if systemctl is-active --quiet epmd.socket; then
        systemctl stop epmd.service epmd.socket >/dev/null 2>&1 || true
        systemctl start epmd.socket
    fi
}

delete_erlang_loopback_settings() {
    [ ! -f /etc/rabbitmq/rabbitmq-env.conf ] || sed -i '/^[[:space:]]*\(export[[:space:]]\+\)\?ERL_\(EPMD_ADDRESS\|INETRC\)=/d; /inet_dist_use_interface/d' /etc/rabbitmq/rabbitmq-env.conf
}

# Removes the loopback settings after RabbitMQ was uninstalled: they outlive its package, and the epmd override breaks the next RabbitMQ installed without them
remove_rabbitmq_loopback_settings() {
    ! package_installed rabbitmq-server || return 0
    rm -f /etc/systemd/system/epmd.socket.d/apps.conf /etc/rabbitmq/apps_erl_inetrc
    rmdir /etc/systemd/system/epmd.socket.d 2>/dev/null || true
    delete_erlang_loopback_settings
    [ ! -f /etc/rabbitmq/rabbitmq.conf ] || sed -i '/^[[:space:]]*listeners\.tcp\.1[[:space:]]*=[[:space:]]*127\.0\.0\.1:[0-9]\+[[:space:]]*$/d' /etc/rabbitmq/rabbitmq.conf
    systemctl daemon-reload
}
