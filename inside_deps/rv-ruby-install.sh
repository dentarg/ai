#!/bin/bash

# Install the Rubies listed in an rv version file.
#
# Each line is `<version> [<rv-ruby Actions run ID>]`. rv only installs
# from the latest spinel-coop/rv-ruby release, so a version that has been
# built but not yet released can name the run that built it. The release is
# always tried first; the run's artifact is only used when rv cannot find
# the version. Downloading artifacts requires GH_TOKEN; without it such
# versions are skipped.
set -euo pipefail

versions_file=${1:?rv Ruby version list is required}
repo_api=https://api.github.com/repos/spinel-coop/rv-ruby

case $(uname -m) in
  x86_64) runner=ubuntu-24.04 platform=x86_64_linux ;;
  aarch64) runner=ubuntu-24.04-arm platform=arm64_linux ;;
  *) echo "at=fatal msg=\"unsupported architecture\" arch=$(uname -m)" >&2; exit 1 ;;
esac

github_api() {
  curl --fail --silent --show-error --location --retry 3 \
    --header "Authorization: Bearer $GH_TOKEN" \
    --header 'Accept: application/vnd.github+json' "$@"
}

install_from_artifact() {
  local version=$1 run_id=$2 name artifact id digest tmp
  name="rv-ruby@${version}_${runner}"
  artifact=$(github_api "$repo_api/actions/runs/$run_id/artifacts?name=$name" |
    jq --raw-output --exit-status '.artifacts[0] | select(.expired | not) | "\(.id) \(.digest)"')
  read -r id digest <<< "$artifact"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # expand tmp now; it is local to this function
  trap "rm -rf '$tmp'" RETURN
  github_api "$repo_api/actions/artifacts/$id/zip" --output "$tmp/artifact.zip"
  echo "${digest#sha256:}  $tmp/artifact.zip" | sha256sum --check --quiet
  unzip -q "$tmp/artifact.zip" "ruby-$version.$platform.tar.gz" -d "$tmp"
  rv ruby install "$version" --tarball-path "$tmp/ruby-$version.$platform.tar.gz"
}

while read -r version run_id; do
  if rv ruby install "$version"; then
    continue
  fi
  if [[ -z $run_id ]]; then
    exit 1
  fi
  if [[ -z ${GH_TOKEN:-} ]]; then
    echo "at=warn msg=\"skipping unreleased Ruby, GH_TOKEN is not set\" version=$version" >&2
    continue
  fi
  echo "at=info msg=\"installing rv-ruby build artifact\" version=$version run=$run_id"
  install_from_artifact "$version" "$run_id"
done < "$versions_file"
