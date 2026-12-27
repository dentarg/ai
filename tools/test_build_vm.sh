#!/bin/bash

set -euo pipefail
# BASH_ENV startup files reset HOME and install a DEBUG trap that
# rewrites PATH, defeating fake homes and stubbed commands.
[[ -z "${BASH_ENV:-}" ]] || exec env -u BASH_ENV bash "$0" "$@"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(dirname "$SCRIPT_DIR")
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

fake_bin="${tmpdir}/bin"
log="${tmpdir}/limactl.log"
captured_template="${tmpdir}/ai.lima.yaml"
captured_archives="${tmpdir}/archives"
mkdir -p "$fake_bin"
mkdir -p "$captured_archives"

cat > "${fake_bin}/limactl" <<'EOF'
#!/bin/bash
printf '<%s>' "$@" >> "$LIMACTL_LOG"
printf '\n' >> "$LIMACTL_LOG"
if [[ "${1:-}" == list && "${BASE_EXISTS:-0}" == 1 ]]; then
  printf '%s\n' ai-base
fi
if [[ "${FAIL_PERSISTENCE_CHECK:-0}" == 1 && "${1:-}" == shell &&
      "${*: -1}" == *'test -s /workspace/.bashrc'* &&
      "${*: -1}" != *'/var/lib/ai-base-provisioned'* ]]; then
  # Run the actual guest verifier with a failed file check and successful sync.
  exec env -u BASH_ENV bash -c '
    test() { return 1; }
    sync() { return 0; }
    systemctl() { return 0; }
    swapon() { echo /dev/zram0; }
    grep() { return 0; }
    AI_VM_GPU=0
  '"${*: -1}"
fi
if [[ "${1:-}" == info ]]; then
  printf '%s\n' '{"vmTypesEx":{"krunkit":{"location":"/fake/krunkit"}}}'
fi
if [[ "${1:-}" == validate ]]; then
  cp "$2" "$CAPTURED_TEMPLATE"
  while IFS= read -r archive; do
    cp "$archive" "$CAPTURED_ARCHIVES/$(basename "$archive")"
  done < <(sed -n 's/^[[:space:]]*file: "\(.*ai-build-[^\"]*\.tar\.gz\.b64\)"$/\1/p' "$2")
fi
EOF
chmod +x "${fake_bin}/limactl"
cat > "${fake_bin}/krunkit" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "${fake_bin}/krunkit"

CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" "$REPO_DIR/build_vm" >/dev/null
grep -F '<validate><' "$log" >/dev/null
grep -F '<create><--tty=false><--name><ai-base><--cpus><4><--memory><8><--disk><100>' "$log" >/dev/null
grep -F '<start><--timeout><60m><ai-base>' "$log" >/dev/null
if grep -F '<--progress>' "$log" >/dev/null; then
  echo 'at=fatal msg="build_vm enabled Lima progress monitoring"' >&2
  exit 1
fi
grep -F '<stop><ai-base>' "$log" >/dev/null
grep -F '<protect><ai-base>' "$log" >/dev/null
if grep -F '@AI_BUILD_' "$captured_template" >/dev/null; then
  echo 'at=fatal msg="build_vm did not resolve the asset archive placeholder"' >&2
  exit 1
fi
if [[ $(find "$captured_archives" -name '*.tar.gz.b64' | wc -l) -ne 3 ]]; then
  echo 'at=fatal msg="build_vm did not split assets into three archives"' >&2
  exit 1
fi
test -s "$captured_archives/ai-build-local-code.tar.gz.b64"
grep -F 'systemd-run' "$captured_template" >/dev/null
grep -F 'env AI_VM_USER="{{.User}}"' \
  "$captured_template" >/dev/null
grep -F 'exec bash /tmp/ai-build/provision.sh >>/var/log/ai-base-provision.log 2>&1' \
  "$captured_template" >/dev/null
grep -F 'timezone: UTC' "$captured_template" >/dev/null
if grep -F 'mode: readiness' "$captured_template" >/dev/null; then
  echo 'at=fatal msg="build_vm readiness probe would delay provisioning failures"' >&2
  exit 1
fi

archive_dir="${tmpdir}/archive"
mkdir -p "$archive_dir"
for archive in "$captured_archives"/*.tar.gz.b64; do
  base64 -d < "$archive" | tar -xzf - -C "$archive_dir"
done
grep -F 'https://deb.debian.org/debian trixie main' \
  "$archive_dir/install-chromium.sh" >/dev/null
grep -F 'https://deb.debian.org/debian-security trixie-security main' \
  "$archive_dir/install-chromium.sh" >/dev/null
grep -F 'Pin: release o=Debian, n=trixie*' \
  "$archive_dir/install-chromium.sh" >/dev/null
grep -F 'Pin-Priority: 100' "$archive_dir/install-chromium.sh" >/dev/null
grep -F 'Package: chromium chromium-common' \
  "$archive_dir/install-chromium.sh" >/dev/null
grep -F 'Pin-Priority: 990' "$archive_dir/install-chromium.sh" >/dev/null
for package in erlang-dev erlang-nox rabbitmq-server; do
  grep -Fx "$package" "$archive_dir/ubuntu-packages.txt" >/dev/null
done
grep -F 'systemctl disable rabbitmq-server' "$archive_dir/install-system-tools.sh" >/dev/null
grep -Fx 'poppler-utils' "$archive_dir/ubuntu-packages.txt" >/dev/null
grep -Fx 'tesseract-ocr' "$archive_dir/ubuntu-packages.txt" >/dev/null
grep -Fx 'hashicorp/tap/terraform' "$archive_dir/brew-packages.txt" >/dev/null
grep -Fx 'toxiproxy' "$archive_dir/brew-packages.txt" >/dev/null
grep -Fx 'awscli' "$archive_dir/brew-packages.txt" >/dev/null
grep -F 'systemctl disable docker.service' "$archive_dir/provision.sh" >/dev/null
grep -F 'systemctl enable --now docker.socket' "$archive_dir/provision.sh" >/dev/null
while read -r destination source archive; do
  case "$destination" in
    ''|'#'*) continue ;;
  esac
  cmp "$REPO_DIR/$source" "$archive_dir/$destination"
done < "$REPO_DIR/lima/assets/manifest.txt"

if BASE_EXISTS=1 CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" \
  "$REPO_DIR/build_vm" >/dev/null 2>&1; then
  echo 'at=fatal msg="build_vm replaced an existing base without --force"' >&2
  exit 1
fi

: > "$log"
BASE_EXISTS=1 CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" \
  "$REPO_DIR/build_vm" --force >/dev/null
grep -F '<unprotect><ai-base>' "$log" >/dev/null
grep -F '<delete><--force><ai-base>' "$log" >/dev/null

: > "$log"
AI_VM_BUILD_TIMEOUT=90m CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" \
  "$REPO_DIR/build_vm" >/dev/null
grep -F '<start><--timeout><90m><ai-base>' "$log" >/dev/null

: > "$log"
CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" \
  "$REPO_DIR/build_vm" --gpu >/dev/null
grep -F '<info>' "$log" >/dev/null
grep -F '<create><--tty=false><--vm-type><krunkit><--name><ai-base-gpu>' "$log" >/dev/null
grep -F '<--cpus><24><--memory><48><--disk><100>' "$log" >/dev/null
grep -F '<start><--timeout><60m><ai-base-gpu>' "$log" >/dev/null
grep -F '<stop><ai-base-gpu>' "$log" >/dev/null
grep -F '<protect><ai-base-gpu>' "$log" >/dev/null
grep -F '<AI_VM_GPU=1>' "$log" >/dev/null
grep -F 'test -c /dev/dri/renderD128' "$log" >/dev/null
grep -F 'command -v fnox' "$log" >/dev/null
grep -F 'command -v tailcat' "$log" >/dev/null
grep -F 'command -v terraform' "$log" >/dev/null
grep -F 'command -v toxiproxy-server' "$log" >/dev/null
grep -F 'command -v toxiproxy-cli' "$log" >/dev/null
grep -F 'command -v aws' "$log" >/dev/null
grep -F 'command -v model-download' "$log" >/dev/null
grep -F 'command -v llama-cli' "$log" >/dev/null
grep -F 'command -v llama-server' "$log" >/dev/null
grep -F 'llama-cli --list-devices' "$log" >/dev/null
grep -F 'docker image inspect ai-llama.cpp' "$log" >/dev/null
grep -F '<AI_VM_BUILD_TIMEOUT=60m>' "$log" >/dev/null
grep -F 'tail --pid="$provision_pid"' "$log" >/dev/null
grep -F 'test -L /usr/local/bin/llama-cli' "$log" >/dev/null
grep -F 'test -L /usr/local/bin/llama-server' "$log" >/dev/null
grep -F 'test -s /workspace/.bashrc' "$log" >/dev/null
grep -F 'test -s /usr/local/bin/cx' "$log" >/dev/null
grep -F 'test -s /usr/local/bin/x' "$log" >/dev/null
grep -F 'test -x /usr/local/bin/model-download' "$log" >/dev/null
grep -F 'alias x=exit' "$log" >/dev/null
grep -F 'swapon --show=NAME --noheadings' "$log" >/dev/null
grep -F 'systemctl is-enabled --quiet docker.socket' "$log" >/dev/null
grep -F 'if systemctl is-enabled --quiet docker.service; then' "$log" >/dev/null
grep -F 'sync' "$log" >/dev/null
if [[ $(grep -Fc '<start><--timeout><60m><ai-base-gpu>' "$log") -ne 2 ]]; then
  echo 'at=fatal msg="build_vm did not restart the GPU base for persistence verification"' >&2
  exit 1
fi
if [[ $(grep -Fc '<stop><ai-base-gpu>' "$log") -ne 2 ]]; then
  echo 'at=fatal msg="build_vm did not stop the GPU base after persistence verification"' >&2
  exit 1
fi

: > "$log"
AI_VM_CPUS=20 AI_VM_MEMORY=72 \
  CAPTURED_TEMPLATE="$captured_template" CAPTURED_ARCHIVES="$captured_archives" \
  LIMACTL_LOG="$log" PATH="${fake_bin}:${PATH}" \
  "$REPO_DIR/build_vm" --gpu >/dev/null
grep -F '<--cpus><20><--memory><72><--disk><100>' "$log" >/dev/null

: > "$log"
if FAIL_PERSISTENCE_CHECK=1 CAPTURED_TEMPLATE="$captured_template" \
  CAPTURED_ARCHIVES="$captured_archives" LIMACTL_LOG="$log" \
  PATH="${fake_bin}:${PATH}" "$REPO_DIR/build_vm" >/dev/null 2>&1; then
  echo 'at=fatal msg="build accepted a failed persistence check"' >&2
  exit 1
fi
if grep -F '<protect>' "$log" >/dev/null; then
  echo 'at=fatal msg="build protected an invalid base"' >&2
  exit 1
fi

echo 'at=info msg="build_vm tests passed"'
