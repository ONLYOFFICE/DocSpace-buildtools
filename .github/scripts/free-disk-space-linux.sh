#!/usr/bin/env bash
# Frees disk space on a GitHub-hosted runner, run it as root. Runners start with 85 GB or more free, so the preinstalled tools are deleted only when a runner has less than TARGET_FREE_GB

set -euo pipefail
shopt -s nullglob
export LC_ALL=C

: "${TARGET_FREE_GB:=50}"  # stop deleting the tools at this much free space; 999 = delete all of them
: "${VBOX_SAFE:=0}"        # 1 = keep the compiler that builds the VirtualBox kernel modules
: "${CLEAN_DOCKER:=1}"     # 1 = delete the preloaded images whatever the free space, the offline archive packs every image it finds
: "${CLEAN_SWAP:=1}"       # 1 = turn the swap off and delete its file

# Largest and fastest to delete first. Google Chrome with chromedriver (smoke tests) and /usr/local/aws-cli (upload of the offline archive) must stay
TOOLS=(
  /opt/hostedtoolcache/* /usr/share/dotnet /usr/local/.ghcup /usr/share/swift /usr/local/julia* /usr/lib/jvm/temurin-*
  /usr/local/lib/android /home/runner/.rustup /etc/skel/.rustup
  /opt/microsoft/{msedge,powershell} /usr/lib/firefox* /usr/local/share/{chromium,edge_driver,gecko_driver}
  /usr/local/bin/{azcopy,bicep,cmake*,cpack,ctest,helm,kind,kustomize,minikube,packer,phpunit,pulumi*,stack,node,npm}
  /var/lib/snapd /snap /usr/share/{kotlinc,gradle-*,apache-maven-*} /usr/local/share/cmake-* /usr/local/aws-sam-cli
  /usr/share/{miniconda,az_*} /usr/lib/google-cloud-sdk /opt/{az,pipx} /usr/local/share/{powershell,vcpkg} /home/linuxbrew /usr/local/lib/node_modules
  /{usr,var}/lib/{postgresql,mysql}
)
[[ "$VBOX_SAFE" == 1 ]] || TOOLS+=(/usr/lib/llvm-* /usr/lib/clang /usr/include/clang /usr/lib/gcc /usr/include/c++)

free_gb() { echo $(( $(df --output=avail -B1 / | tail -n 1) / 1024 ** 3 )); }

# The time goes to waiting for the disk, not to the CPU, so many processes share the third level of a tree
delete_tree() {
  find "${1:?}" -mindepth 3 -maxdepth 3 -print0 2>/dev/null | xargs -0 -r -n 4 -P 16 rm -rf || true
  rm -rf "$1" || echo "::warning::Could not delete all of $1"
}

FREE_BEFORE=$(free_gb)

if [[ "$CLEAN_SWAP" == 1 ]]; then
  SWAP_FILES=$(swapon --show=NAME,TYPE --noheadings | awk '$2 == "file" { print $1 }')
  # shellcheck disable=SC2086
  if swapoff -a; then rm -f $SWAP_FILES; fi
fi

if [[ "$CLEAN_DOCKER" == 1 ]] && command -v docker >/dev/null; then
  docker system prune -af --volumes | tail -n 1 || true
fi

for tool in "${TOOLS[@]}"; do
  (( $(free_gb) < TARGET_FREE_GB )) || break
  # A mounted snap is read-only, and its image takes up space until the unmount
  [[ "$tool" != /var/lib/snapd ]] || awk '$2 ~ "^/snap/" { print $2 }' /proc/mounts | xargs -r umount -l || true
  delete_tree "$tool"
done

echo "Free space on /: ${FREE_BEFORE} GB before, $(free_gb) GB after ${SECONDS} s (target ${TARGET_FREE_GB} GB)"
