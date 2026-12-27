#!/bin/bash
# Publish once per platform, or install into an rv or macOS Ruby directory.
set -euo pipefail

version=4.1.0
revision=1
ruby_build_revision=3f76961400e8a07426921455355d5a6fd0637233
repository=dentarg/ai
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) platform=linux-amd64 ;;
  Linux-aarch64) platform=linux-arm64 ;;
  Darwin-arm64) platform=macos-arm64 ;;
  *) echo 'at=error msg="unsupported Ruby platform"' >&2; exit 1 ;;
esac
tag="ruby-$version-$revision-$platform"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

build_ruby() {
  curl -fsSL --retry 3 "https://codeload.github.com/rbenv/ruby-build/tar.gz/$ruby_build_revision" \
    -o "$tmp/ruby-build.tar.gz"
  tar -xzf "$tmp/ruby-build.tar.gz" -C "$tmp"
  RUBY_CONFIGURE_OPTS="--disable-install-doc --enable-load-relative" \
    "$tmp/ruby-build-$ruby_build_revision/bin/ruby-build" "$version" "$tmp/prefix"
  tar -czf "$tmp/ruby.tar.gz" -C "$tmp/prefix" .
  # Test the archive without the original prefix, including generated launchers.
  rm -rf "$tmp/prefix"
}

check_ruby() {
  "$1/bin/ruby" -ropenssl -rpsych -rzlib -rrbconfig -e '
    abort unless RUBY_VERSION == ARGV[0]
    abort unless File.identical?(RbConfig::CONFIG.fetch("prefix"), ARGV[1])
  ' "$version" "$1"
  "$1/bin/bundle" --version
}

# The public image package allows anonymous pulls, including in tokenless VMs.
token=$(curl -fsSL --retry 3 "https://ghcr.io/token?service=ghcr.io&scope=repository:$repository:pull" |
  jq -er .token)
registry="https://ghcr.io/v2/$repository"
status=$(curl -sS --retry 3 -H "Authorization: Bearer $token" \
  -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
  -o "$tmp/manifest" -w '%{http_code}' "$registry/manifests/$tag")
case "$status" in
  200)
    digest=$(jq -er '.layers | select(length == 1) | .[0] |
      select(.mediaType == "application/gzip") | .digest |
      select(test("^sha256:[0-9a-f]{64}$"))' "$tmp/manifest")
    ;;
  404) jq -e '.errors[0].code == "MANIFEST_UNKNOWN"' "$tmp/manifest" >/dev/null ;;
  *) echo "at=error msg=\"Ruby manifest request failed\" status=$status" >&2; exit 1 ;;
esac

case ${1:-} in
  publish)
    if [[ $status == 200 ]]; then
      echo "at=info msg=\"Ruby already published\" tag=$tag"
      exit 0
    fi
    case $platform in
      linux-*)
        sudo apt-get update -qq
        sudo apt-get install -y libssl-dev libyaml-dev zlib1g-dev libffi-dev
        ;;
      macos-*) brew install openssl@3 libyaml ;;
    esac
    build_ruby
    mkdir "$tmp/test"
    tar -xzf "$tmp/ruby.tar.gz" -C "$tmp/test"
    check_ruby "$tmp/test"
    cd "$tmp"
    oras push --annotation "org.opencontainers.image.source=https://github.com/$repository" \
      "ghcr.io/$repository:$tag" ruby.tar.gz:application/gzip
    ;;
  install)
    destination=${2:?Ruby install directory required}
    if [[ $status == 404 ]]; then
      echo "at=warn msg=\"Ruby package not published, building locally\" tag=$tag" >&2
      build_ruby
    else
      curl -fsSL --retry 3 -H "Authorization: Bearer $token" \
        "$registry/blobs/$digest" -o "$tmp/ruby.tar.gz"
      if [[ $platform == macos-* ]]; then
        echo "${digest#sha256:}  $tmp/ruby.tar.gz" | shasum -a 256 -c -
      else
        echo "${digest#sha256:}  $tmp/ruby.tar.gz" | sha256sum -c -
      fi
    fi
    mkdir -p "$destination"
    tar -xzf "$tmp/ruby.tar.gz" -C "$destination"
    check_ruby "$destination"
    ;;
  *) echo "Usage: $0 publish | install DIRECTORY" >&2; exit 1 ;;
esac
