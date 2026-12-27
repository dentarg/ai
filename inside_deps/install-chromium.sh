#!/bin/bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=inside_deps/install-utils.sh
source "$SCRIPT_DIR/install-utils.sh"

packages_file=${1:?chromium package list is required}

# Ubuntu's Chromium package is a snap wrapper, which is unsuitable for both
# the container and VM sandboxes. Install Debian's regular build instead.
apt-get update
# Keep installed prerequisites: explicitly requesting them again can select a
# downgrade when an earlier Chromium install pulled a newer Debian library.
packages=()
while IFS= read -r package; do
  [[ -n "$package" ]] || continue
  if [[ $(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true) != 'install ok installed' ]]; then
    packages+=("$package")
  fi
done < "$packages_file"
if (( ${#packages[@]} )); then
  apt-get install -y --no-install-recommends "${packages[@]}"
fi
# Sid can require a newer glibc than Ubuntu ships. Use the stable build
# and its security updates, keeping Ubuntu preferred for shared libraries.
download --output /usr/share/keyrings/debian-trixie.asc \
  https://ftp-master.debian.org/keys/archive-key-13.asc
download --output /usr/share/keyrings/debian-trixie-security.asc \
  https://ftp-master.debian.org/keys/archive-key-13-security.asc
rm -f /etc/apt/sources.list.d/debian-sid.list /etc/apt/preferences.d/debian-sid
cat > /etc/apt/sources.list.d/debian-chromium.list <<'EOF'
deb [signed-by=/usr/share/keyrings/debian-trixie.asc] https://deb.debian.org/debian trixie main
deb [signed-by=/usr/share/keyrings/debian-trixie-security.asc] https://deb.debian.org/debian-security trixie-security main
EOF
cat > /etc/apt/preferences.d/debian-chromium <<'EOF'
Package: *
Pin: release o=Debian, n=trixie*
Pin-Priority: 100

Package: chromium chromium-common
Pin: release o=Debian, n=trixie*
Pin-Priority: 990
EOF
apt-get update
apt-get install -y --no-install-recommends chromium
rm -rf /var/lib/apt/lists/*
