#!/bin/bash
set -euo pipefail
# BASH_ENV startup files reset HOME and install a DEBUG trap that
# rewrites PATH, defeating fake homes and stubbed commands.
[[ -z "${BASH_ENV:-}" ]] || exec env -u BASH_ENV bash "$0" "$@"
REPO_DIR=$(cd "$(dirname "$0")/.." && pwd)
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
mkdir -p "$tmpdir/bin" "$tmpdir/project with spaces" "$tmpdir/ai/settings"
export MACOS_TEST_LOG="$tmpdir/calls" MACOS_TEST_ARCHIVE="$tmpdir/assets.tar.gz"
export AI_VM_XCODE_APP="$tmpdir/Xcode.app"
mkdir -p "$AI_VM_XCODE_APP/Contents/Developer/usr/bin"
touch "$AI_VM_XCODE_APP/Contents/Developer/usr/bin/xcodebuild"
chmod +x "$AI_VM_XCODE_APP/Contents/Developer/usr/bin/xcodebuild"
cat > "$tmpdir/bin/uname" <<'STUB'
#!/bin/sh
case "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac
STUB
cat > "$tmpdir/bin/limactl" <<'STUB'
#!/bin/bash
printf '<%s>' "$@" >> "$MACOS_TEST_LOG"
printf '\n' >> "$MACOS_TEST_LOG"
case "$1" in
  list)
    case "$*" in
      *SSHConfigFile*) echo /tmp/test-ssh-config ;;
      *VMType*) echo vz ;;
      *Dir*) echo /tmp/test-macos-vm ;;
      *) [[ "${MACOS_BASE_EXISTS:-0}" == 1 ]] && echo ai-base-macos ;;
    esac
    ;;
  copy)
    if [[ "$2" == */assets.tar.gz ]]; then cp "$2" "$MACOS_TEST_ARCHIVE"; fi
    ;;
  shell)
    if [[ "$*" == *provision.sh* && "${FAIL_PROVISION:-0}" == 1 ]]; then exit 1; fi
    ;;
esac
exit 0
STUB
cat > "$tmpdir/bin/ssh" <<'STUB'
#!/bin/sh
printf '<%s>' "$@" >> "$MACOS_TEST_LOG"
printf '\n' >> "$MACOS_TEST_LOG"
STUB
cat > "$tmpdir/bin/osascript" <<'STUB'
#!/bin/sh
printf 'hide-display <%s>\n' "$*" >> "$MACOS_TEST_LOG"
cat >/dev/null
if [ "${HIDE_DISPLAY_HANG:-0}" = 1 ]; then
  echo "$$" > "$MACOS_TEST_LOG.hide-pid"
  exec sleep 30
fi
exit "${HIDE_DISPLAY_STATUS:-0}"
STUB
chmod +x "$tmpdir/bin/"*
export PATH="$tmpdir/bin:$PATH"
"$REPO_DIR/build_vm" --macos >/dev/null
grep -F '<create><--tty=false><--name><ai-base-macos>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<protect><ai-base-macos>' "$MACOS_TEST_LOG" >/dev/null
grep -F 'erl -version' "$MACOS_TEST_LOG" >/dev/null
grep -F 'rabbitmqctl version' "$MACOS_TEST_LOG" >/dev/null
grep -F 'terraform version' "$MACOS_TEST_LOG" >/dev/null
grep -F 'toxiproxy-server --version' "$MACOS_TEST_LOG" >/dev/null
grep -F 'toxiproxy-cli --version' "$MACOS_TEST_LOG" >/dev/null
grep -F 'aws --version' "$MACOS_TEST_LOG" >/dev/null
grep -F '<ai-base-macos:/tmp/ai-xcode.tar>' "$MACOS_TEST_LOG" >/dev/null
grep -F 'hide-display <-l JavaScript - /tmp/test-macos-vm/ha.pid>' "$MACOS_TEST_LOG" >/dev/null
tar -tzf "$MACOS_TEST_ARCHIVE" | grep -Fx 'lima/macos/provision.sh' >/dev/null
mkdir "$tmpdir/extracted"
tar -xzf "$MACOS_TEST_ARCHIVE" -C "$tmpdir/extracted"
for asset in lima/assets/claude.sh lima/assets/gitconfig \
  inside_deps/ruby-package.sh inside_deps/_antigravity.sh versions/antigravity-cli.json tools/antigravity.sh \
  tools/agent-skills.sh skills/gh-host/SKILL.md skills/arbitre/SKILL.md; do
  test -f "$tmpdir/extracted/$asset"
  test ! -L "$tmpdir/extracted/$asset"
  cmp "$REPO_DIR/$asset" "$tmpdir/extracted/$asset"
done
: > "$MACOS_TEST_LOG"
if FAIL_PROVISION=1 "$REPO_DIR/build_vm" --macos >/dev/null 2>&1; then
  echo 'at=fatal msg="failed macOS provisioning was accepted"' >&2
  exit 1
fi
! grep -F '<protect>' "$MACOS_TEST_LOG"
: > "$MACOS_TEST_LOG"
if MACOS_BASE_EXISTS=1 "$REPO_DIR/build_vm" --macos >/dev/null 2>&1; then
  echo 'at=fatal msg="existing macOS base replaced without --force"' >&2
  exit 1
fi
! grep -F '<delete>' "$MACOS_TEST_LOG"
: > "$MACOS_TEST_LOG"
MACOS_BASE_EXISTS=1 "$REPO_DIR/build_vm" --macos --resume >/dev/null
! grep -E '<(create|delete|unprotect)>' "$MACOS_TEST_LOG"
grep -F '<copy>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<protect><ai-base-macos>' "$MACOS_TEST_LOG" >/dev/null
for args in '--resume' '--resume --force'; do
  if "$REPO_DIR/build_vm" --macos $args >/dev/null 2>&1; then
    echo 'at=fatal msg="invalid resume request accepted"' >&2
    exit 1
  fi
done
MACOS_BASE_EXISTS=1 "$REPO_DIR/build_vm" --macos --force >/dev/null
grep -F '<unprotect><ai-base-macos>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<delete><--force><ai-base-macos>' "$MACOS_TEST_LOG" >/dev/null
: > "$MACOS_TEST_LOG"
(
  cd "$tmpdir/project with spaces"
  MACOS_BASE_EXISTS=1 AI_DIR="$tmpdir/ai" AI_VM_HOST_PORT=45555 \
    "$REPO_DIR/bin/ai" --macos cx --ports 9999,8888:7777 --resume session-id --fork >/dev/null 2>"$tmpdir/launch-output"
)
diff -u <(printf 'http://localhost:%s\n' 45555 9999 8888) \
  <(grep '^http://localhost:' "$tmpdir/launch-output")
grep -F '<ai-base-macos><ai-m-00-project-with-spaces>' "$MACOS_TEST_LOG" >/dev/null
grep -F '/Users/Shared/ai/app' "$MACOS_TEST_LOG" >/dev/null
grep -F 'bundle-macos' "$MACOS_TEST_LOG" >/dev/null
grep -F '.portForwards = []' "$MACOS_TEST_LOG" >/dev/null
grep -F '<-L><127.0.0.1:45555:127.0.0.1:1337>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<-L><127.0.0.1:8888:127.0.0.1:7777>' "$MACOS_TEST_LOG" >/dev/null
grep -F '</opt/homebrew/bin/bash>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<CODEX_AUTO_START=1>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<PORT=1337>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<HOST_PORT=45555>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<CODEX_RESUME=session-id>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<AI_FORK_SESSION=1>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<-O><exit><lima-ai-m-00-project-with-spaces>' "$MACOS_TEST_LOG" >/dev/null
grep -F '<delete><--force><ai-m-00-project-with-spaces>' "$MACOS_TEST_LOG" >/dev/null
! grep -F 'hostnamectl' "$MACOS_TEST_LOG"
: > "$MACOS_TEST_LOG"
AI_VM_SHOW_DISPLAY=1 sh "$REPO_DIR/lima/macos/hide-display.sh" test-vm
test ! -s "$MACOS_TEST_LOG"
HIDE_DISPLAY_STATUS=1 sh "$REPO_DIR/lima/macos/hide-display.sh" test-vm 2>"$tmpdir/hide-error"
grep -F 'could not hide macOS VM display' "$tmpdir/hide-error" >/dev/null
SECONDS=0
HIDE_DISPLAY_HANG=1 sh "$REPO_DIR/lima/macos/hide-display.sh" test-vm 2>"$tmpdir/hide-error"
test "$SECONDS" -lt 15
grep -F 'timed out hiding macOS VM display; continuing' "$tmpdir/hide-error" >/dev/null
! kill -0 "$(cat "$MACOS_TEST_LOG.hide-pid")" 2>/dev/null
if AI_DIR="$tmpdir/ai" "$REPO_DIR/bin/ai" c --macos --udp-ports 9999 >/dev/null 2>&1; then
  echo 'at=fatal msg="macOS launcher accepted unsupported UDP forwarding"' >&2
  exit 1
fi
echo 'at=info msg="macOS VM build and launcher tests passed"'
