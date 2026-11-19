#!/bin/bash

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(dirname "$SCRIPT_DIR")
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

fake_bin="$tmpdir/bin"
mkdir -p "$fake_bin"
export RV_LOG="$tmpdir/rv.log" CURL_LOG="$tmpdir/curl.log" RELEASED="3.4.12"
touch "$RV_LOG" "$CURL_LOG"

# rv only finds versions listed in RELEASED, like the latest rv-ruby release.
cat > "$fake_bin/rv" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$RV_LOG"
[[ $* == *--tarball-path* || " $RELEASED " == *" $3 "* ]]
EOF
cat > "$fake_bin/curl" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$CURL_LOG"
case $* in
  *'/artifacts?name='*)
    digest=${FAKE_DIGEST:-$(sha256sum "$FAKE_ZIP" | cut -d' ' -f1)}
    printf '{"artifacts":[{"id":7,"expired":false,"digest":"sha256:%s"}]}\n' "$digest" ;;
  *'/artifacts/7/zip'*) cp "$FAKE_ZIP" "${*: -1}" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$fake_bin/rv" "$fake_bin/curl"

case $(uname -m) in
  x86_64) platform=x86_64_linux ;;
  aarch64) platform=arm64_linux ;;
esac
(cd "$tmpdir" && touch "ruby-4.0.10.$platform.tar.gz" &&
  zip -q artifact.zip "ruby-4.0.10.$platform.tar.gz")
export FAKE_ZIP="$tmpdir/artifact.zip"

versions="$tmpdir/versions.txt"
printf '3.4.12\n4.0.10 123\n' > "$versions"
run() {
  GH_TOKEN=test-token PATH="$fake_bin:$PATH" \
    bash "$REPO_DIR/inside_deps/rv-ruby-install.sh" "$versions" >/dev/null 2>&1
}

# An unreleased version is installed from the pinned run's artifact.
run
grep -Fx 'ruby install 3.4.12' "$RV_LOG" >/dev/null
grep -F '/actions/runs/123/artifacts?name=rv-ruby@4.0.10_' "$CURL_LOG" >/dev/null
grep -E '^ruby install 4\.0\.10 --tarball-path .*/ruby-4\.0\.10\.[a-z0-9_]+\.tar\.gz$' \
  "$RV_LOG" >/dev/null

# Once released, rv's release wins and no artifact is downloaded.
: > "$RV_LOG" && : > "$CURL_LOG"
RELEASED="3.4.12 4.0.10" run
if [[ -s $CURL_LOG ]] || grep -F -- '--tarball-path' "$RV_LOG" >/dev/null; then
  echo 'at=fatal msg="artifact used although the version is released"' >&2
  exit 1
fi

# An artifact that does not match its digest is rejected.
: > "$RV_LOG"
if FAKE_DIGEST=0000 run || grep -F -- '--tarball-path' "$RV_LOG" >/dev/null; then
  echo 'at=fatal msg="artifact with wrong digest was installed"' >&2
  exit 1
fi

# Without a token, unreleased versions are skipped instead of failing.
: > "$RV_LOG" && : > "$CURL_LOG"
GH_TOKEN='' PATH="$fake_bin:$PATH" \
  bash "$REPO_DIR/inside_deps/rv-ruby-install.sh" "$versions" >/dev/null 2>&1
if [[ -s $CURL_LOG ]]; then
  echo 'at=fatal msg="artifact downloaded without a token"' >&2
  exit 1
fi

echo 'at=info msg="rv ruby install tests passed"'
