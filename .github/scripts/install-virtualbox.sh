#!/usr/bin/env bash
# Installs the newest VirtualBox from Oracle's apt repository that the installed Vagrant supports; run it after Vagrant is installed
set -euo pipefail

ORACLE_KEY_FINGERPRINT="B9F8D658297AF3EFC18D5CDFA2F683C52980AECF"
# VirtualBox releases that break the Vagrant boxes in CI, space-separated (for example "7.1.14"): they are skipped for an older build or series
EXCLUDED_VERSIONS=""

# virtualbox.org answers 504 or stalls now and then, so retry and fetch to a file that gpg reads only when complete
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 --connect-timeout 30 --speed-limit 10240 --speed-time 60 --max-time 120 \
  https://www.virtualbox.org/download/oracle_vbox_2016.asc -o /tmp/virtualbox.asc
# The repository is trusted only through this key, so refuse a key with any other fingerprint
key_fingerprints=$(gpg --show-keys --with-colons /tmp/virtualbox.asc | awk -F: '/^pub:/ {primary=1; next} primary && /^fpr:/ {print $10; primary=0}' | sort | paste -sd' ')
[ "$key_fingerprints" = "$ORACLE_KEY_FINGERPRINT" ] || { echo "ERROR: unexpected Oracle VirtualBox signing key: ${key_fingerprints:-none}"; exit 1; }
sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/virtualbox.gpg /tmp/virtualbox.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/virtualbox.gpg] https://download.virtualbox.org/virtualbox/debian $(lsb_release -cs) contrib" \
  | sudo tee /etc/apt/sources.list.d/virtualbox.list > /dev/null

# Vagrant refuses a VirtualBox series missing from its driver map, so only those series are candidates, newest first
vagrant_meta=$(find /opt/vagrant -path '*/plugins/providers/virtualbox/driver/meta.rb' -print -quit 2>/dev/null || true)
[ -n "$vagrant_meta" ] || { echo "ERROR: the VirtualBox driver map of the installed Vagrant was not found under /opt/vagrant"; exit 1; }
supported_series=$(grep -oE '"[0-9]+\.[0-9]+" *=> *Version_' "$vagrant_meta" | grep -oE '[0-9]+\.[0-9]+' | sort -rV || true)
[ -n "$supported_series" ] || { echo "ERROR: no VirtualBox series found in ${vagrant_meta}"; exit 1; }

vbox_pkg=""
vbox_version=""
for attempt in 1 2 3; do
  sudo apt-get -o Acquire::Retries=5 update -y || echo "apt-get update failed (attempt ${attempt} of 3)"
  series_listed=false
  for series in $supported_series; do
    for version in $(apt-cache madison "virtualbox-${series}" 2>/dev/null | awk -F'|' '{gsub(/ /, "", $2); print $2}' | sort -rV); do
      series_listed=true
      if [[ " ${EXCLUDED_VERSIONS} " == *" ${version%%-*} "* ]]; then
        echo "Skipping virtualbox-${series} ${version}: listed in EXCLUDED_VERSIONS"
        continue
      fi
      vbox_pkg="virtualbox-${series}"
      vbox_version="$version"
      break 3
    done
  done
  # Every build in the lists is excluded, so refreshing them changes nothing
  if [ "$series_listed" = true ]; then break; fi
  # apt-get update only warns when the Oracle index cannot be fetched, so refresh the lists before giving up
  echo "No supported virtualbox-X.Y package in the package lists (attempt ${attempt} of 3)"
  if [ "$attempt" -lt 3 ]; then sleep 30; fi
done
[ -n "$vbox_pkg" ] || { echo "ERROR: no build of the VirtualBox series Vagrant supports ($(echo "$supported_series" | paste -sd' ')) outside EXCLUDED_VERSIONS (${EXCLUDED_VERSIONS:-none}) is in the Oracle repository"; exit 1; }

echo "Installing ${vbox_pkg} ${vbox_version}, the newest build supported by $(vagrant --version)"
sudo apt-get -o Acquire::Retries=5 install -y "${vbox_pkg}=${vbox_version}"
VBoxManage --version
