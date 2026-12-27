#!/bin/bash
set -euo pipefail
[[ -z ${BASH_ENV:-} ]] || exec env -u BASH_ENV bash "$0"
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A corrupt package must fail before extraction, even if it is a valid tarball.
mkdir "$tmp/bin"
touch "$tmp/untrusted"
export PACKAGE="$tmp/package.tar.gz"
tar -czf "$PACKAGE" -C "$tmp" untrusted
cat > "$tmp/bin/curl" <<'STUB'
#!/bin/bash
set -eu
case "$*" in
  *ghcr.io/token*) echo '{"token":"fixture"}' ;;
  *'/manifests/ruby-4.1.0-'*)
    while [[ $1 != -o ]]; do shift; done
    printf '{"layers":[{"mediaType":"application/gzip","digest":"sha256:%064d"}]}' 0 > "$2"
    printf 200 ;;
  *'/blobs/sha256:'*) cp "$PACKAGE" "${!#}" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
if bash "$repo/inside_deps/ruby-package.sh" install "$tmp/install" > "$tmp/log" 2>&1; then
  echo 'Corrupt package accepted' >&2
  exit 1
fi
grep -F 'ruby.tar.gz: FAILED' "$tmp/log" >/dev/null
test ! -e "$tmp/install/untrusted"
echo 'at=info msg="Ruby package checksum test passed"'
