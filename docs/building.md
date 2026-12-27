# Building and updating images

[README](../README.md)

## Published images

The image publishing workflow builds `ghcr.io/dentarg/ai` for Linux AMD64 and
ARM64 on pushes to `main` and manual runs from `main`. After both native
builds pass the agent smoke checks and local session integration tests, it publishes
`latest` and `sha-<full-commit-sha>` multi-platform tags. Docker and Podman
select the matching architecture automatically.

The package is public and supports anonymous downloads. The workflow uses
`GITHUB_TOKEN` with `packages: write`; no registry secret is needed.

```shell
# Download instead of building, keeping the local tag used by the host tools.
podman pull ghcr.io/dentarg/ai:latest
podman tag ghcr.io/dentarg/ai:latest ai:latest

# Inside a Linux VM, download directly into its Docker daemon.
docker pull ghcr.io/dentarg/ai:latest
```

Repeat the pull to update, or use a `sha-<full-commit-sha>` tag to select a
particular source revision. Registry digests can be used for an exact image.
`./build_image` still builds the local `ai:latest` image for development.

## Build prerequisites and commands

Podman is required for the default backend. Ruby or Python 3 is needed on the
host to choose a free primary host port. Lima and `jq` are required for
`--vm`. The optional 1Password bridge also requires 1Password 8 and 1Password
CLI on the host.

```shell
brew install podman
brew install lima jq           # for --vm
brew tap libkrun/krun          # for --vm --gpu
brew trust libkrun/krun
brew install krunkit
brew install 1password-cli # optional

# init the Podman machine, enable zram swap, set kernel.keys quotas
bin/setup-vm

# normal builds use the pinned agent versions in "versions/" and do not
# check upstream "latest" endpoints.
./build_image

# update pinned agents and plugin marketplaces, then rebuild
./build_image --update-agents

# update only one pinned version file
./build_image --update-claude
./build_image --update-codex
./build_image --update-antigravity
./build_image --update-plugins

# rebuild all layers and pull latest base image
./build_image --force

# build the stopped ai-base Lima instance used by bin/ai c --vm
./build_vm

# replace an existing base VM; accepts the same agent update flags
./build_vm --force
./build_vm --force --update-agents
./build_vm --force --update-plugins

# build the separate ai-base-gpu instance with Lima's krunkit driver
./build_vm --gpu
./build_vm --gpu --force
```

See [virtual machines](virtual-machines.md) for backend requirements and
lifecycle, and [local models](local-models.md) for GPU setup.

## Ruby 4.1.0

The [image workflow](../.github/workflows/publish-image.yml) builds Ruby
once per platform and package revision. It uses [ORAS](https://oras.land/)
to store each relocatable `ruby.tar.gz` archive as an OCI artifact alongside
the container images in [GitHub Packages](https://github.com/dentarg/ai/pkgs/container/ai/versions).
Provisioning downloads the archive automatically with `curl`. For manual
downloads, use `oras pull` to save `ruby.tar.gz` in the current directory.
GitHub also displays a generic `docker pull` command, but these tags contain
Ruby archives and Docker won't extract the file into your directory.

| Package version on GitHub | Download command |
| --- | --- |
| [Ubuntu 24.04 and 26.04, AMD64](https://github.com/dentarg/ai/pkgs/container/ai/1851885420?tag=ruby-4.1.0-1-linux-amd64) | `oras pull ghcr.io/dentarg/ai:ruby-4.1.0-1-linux-amd64` |
| [Ubuntu 24.04 and 26.04, ARM64](https://github.com/dentarg/ai/pkgs/container/ai/1851884194?tag=ruby-4.1.0-1-linux-arm64) | `oras pull ghcr.io/dentarg/ai:ruby-4.1.0-1-linux-arm64` |
| [macOS 26, Apple silicon](https://github.com/dentarg/ai/pkgs/container/ai/1851912590?tag=ruby-4.1.0-1-macos-arm64) | `oras pull ghcr.io/dentarg/ai:ruby-4.1.0-1-macos-arm64` |

For example, to [pull](https://oras.land/docs/commands/oras_pull/) the
Apple silicon archive into the current directory and try it locally:

```shell
brew install oras
oras pull ghcr.io/dentarg/ai:ruby-4.1.0-1-macos-arm64
mkdir ruby-4.1.0
tar -xzf ruby.tar.gz -C ruby-4.1.0
./ruby-4.1.0/bin/ruby --version
```

The image, Linux VM, and Claude cloud install the archive into rv's Ruby
directory. Check it with `rv run --ruby 4.1.0 --no-install ruby --version`.
The macOS VM keeps Homebrew Ruby as its default. To use the package there,
run `export PATH="$HOME/.rubies/ruby-4.1.0/bin:$PATH"`.

[The installer](../inside_deps/ruby-package.sh) pulls anonymously and
checks the archive against the SHA-256 digest in the registry manifest.
Only a missing tag triggers a local source build, so a checkout can be
used before publication. Registry and checksum failures stop provisioning.
To rebuild a published version, increment `revision` in the installer and
refresh its SHA-256 in `tools/claude-cloud-setup.sh`. The next image
workflow run on `main` publishes the new tags. The image build waits for
both Linux packages. The macOS job runs independently, so its failure
marks the workflow as failed but does not block image publication.

## Unreleased rv Rubies

rv only installs Rubies from the latest
[spinel-coop/rv-ruby](https://github.com/spinel-coop/rv-ruby) release. To use a
version that has been built but not yet released, add the ID of the rv-ruby
Actions run that built it to `inside_deps/rv-ruby-versions.txt`:

```text
4.0.10 44427087743
```

The release is always tried first; the run's artifact is only downloaded,
checked against its digest, and installed when rv cannot find the version.
Remove the run ID once the release is out.

Downloading artifacts requires a GitHub token. `./build_image` passes
`GH_TOKEN` as a build secret, and the publishing workflow passes its
`GITHUB_TOKEN`. Without a token, such as in `./build_vm`, unreleased versions
are skipped with a warning. Claude cloud does not use Actions artifacts.

Provisioning changes must cover the container, both VM backends, and
[Claude cloud setup](cloud-setup.md). See [AGENTS.md](../AGENTS.md) for the
provisioning checks and cache revision rule.
