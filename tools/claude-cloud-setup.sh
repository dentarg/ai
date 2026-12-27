#!/bin/bash

# Download and run this script from Claude Code's cloud environment Setup script.
# Adapted from inside_deps for the hosted Ubuntu sandbox.
set -euo pipefail
trap 'printf "at=error event=setup_failed line=%s\n" "$LINENO" >&2' ERR

# Installer source pinned to a reviewed version of this repository.
ai_revision=352a4a44a44f549666e485ab198011d569fd4ef9
ruby_versions=(3.4.12 4.0.9)

if [[ $(uname -s) != Linux || $(id -u) != 0 ]]; then
  echo 'at=error msg="This setup requires the root Linux cloud sandbox"' >&2
  exit 1
fi
# shellcheck source=/dev/null
source /etc/os-release
if [[ $ID != ubuntu ]]; then
  echo 'at=error msg="This setup requires Ubuntu"' >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
setup_tmp=$(mktemp -d)
trap 'rm -rf "$setup_tmp"' EXIT

download() {
  curl --fail --silent --show-error --location --retry 3 \
    --connect-timeout 15 --max-time 120 "$@"
}

# debconf's noninteractive mode does not handle dpkg conffile prompts.
# Keep the hosted environment's existing configuration on package conflicts.
printf 'at=info event=install_packages\n'
apt-get update -qq
apt-get -o Dpkg::Options::=--force-confold install -y --no-install-recommends \
  bat build-essential ca-certificates cmake curl erlang-dev erlang-nox file git git-lfs gnupg \
  htop imagemagick jq less libcurl4-openssl-dev libffi-dev libgmp-dev liblz4-dev \
  libpq-dev libreadline-dev libssl-dev libyaml-dev libzstd-dev lsof \
  netcat-openbsd pkg-config postgresql-client rabbitmq-server ragel ripgrep rsync \
  shellcheck silversearcher-ag socat sqlite3 strace tmux tree unzip \
  vim wget zip zlib1g-dev zsh

printf 'at=info event=configure_git_ignores\n'
download "https://raw.githubusercontent.com/dentarg/ai/$ai_revision/gitignore-global" \
  --output "$setup_tmp/gitignore-global"
install -m 644 "$setup_tmp/gitignore-global" /etc/gitignore
git config --system core.excludesFile /etc/gitignore

# Keep RabbitMQ opt-in: LavinMQ uses the same default AMQP port.
service rabbitmq-server stop
systemctl disable rabbitmq-server

erl -noshell -eval 'io:format("Erlang/OTP ~s~n", [erlang:system_info(otp_release)]), halt().'
rabbitmqctl version

# Use the same Crystal and LavinMQ repositories as the image build.
# Both publish Ubuntu noble packages; use scoped signing keys.
install -d -m 755 /usr/share/keyrings
for entry in 84codes/crystal cloudamqp/lavinmq; do
  name=${entry##*/}
  download "https://packagecloud.io/$entry/gpgkey" \
    --output "$setup_tmp/$name.asc"
  gpg --batch --yes --dearmor --output "/usr/share/keyrings/ai-$name.gpg" \
    "$setup_tmp/$name.asc"
  chmod 644 "/usr/share/keyrings/ai-$name.gpg"
  printf 'deb [signed-by=/usr/share/keyrings/ai-%s.gpg] https://packagecloud.io/%s/ubuntu noble main\n' \
    "$name" "$entry" > "/etc/apt/sources.list.d/ai-$name.list"
done
apt-get update -qq
apt-get -o Dpkg::Options::=--force-confold install -y --no-install-recommends crystal lavinmq

printf 'at=info event=install_ruby\n'
download "https://raw.githubusercontent.com/dentarg/ai/$ai_revision/inside_deps/_rv.sh" \
  --output "$setup_tmp/rv-installer.sh"
# RV_INSTALL_DIR is a prefix; the installer adds /bin.
RV_INSTALL_DIR=/usr/local RV_NO_MODIFY_PATH=1 \
  sh "$setup_tmp/rv-installer.sh"
# Verify the installed versions independently of the checkout's .ruby-version.
# Keep the hosted default Ruby and shell initialization files unchanged.
for version in "${ruby_versions[@]}"; do
  /usr/local/bin/rv ruby install "$version"
  /usr/local/bin/rv run --ruby "$version" --no-install ruby --version
  /usr/local/bin/rv run --ruby "$version" --no-install bundle --version
done

download "https://raw.githubusercontent.com/dentarg/ai/main/inside_deps/ruby-package.sh" \
  --output "$setup_tmp/ruby-package.sh"
echo "36624ccf468d2df73403c2d36dde8ec93a25fa5db9201d138627a54f7c0b8c66  $setup_tmp/ruby-package.sh" | sha256sum -c -
bash "$setup_tmp/ruby-package.sh" install "$(/usr/local/bin/rv ruby dir)/ruby-4.1.0"
/usr/local/bin/rv run --ruby 4.1.0 --no-install ruby --version
/usr/local/bin/rv run --ruby 4.1.0 --no-install bundle --version

printf 'at=info event=install_node_tools\n'
# Claude's hosted image already provides Node 22 and npm.
# A fixed prefix makes the CLIs available without shell activation.
npm install --global --prefix /usr/local @ast-grep/cli puppeteer-core

printf 'at=info event=install_aws_cli\n'
# Homebrew provides awscli elsewhere. Here, install AWS's release zip after
# verifying its signature with the AWS CLI Team key, as documented in
# https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html
# Key fingerprint: FB5D B77F D5C1 18B8 0511  ADA8 A631 0ACC 4672 475C
gpg --batch --yes --dearmor --output "$setup_tmp/aws-cli.gpg" <<'KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQINBF2Cr7UBEADJZHcgusOJl7ENSyumXh85z0TRV0xJorM2B/JL0kHOyigQluUG
ZMLhENaG0bYatdrKP+3H91lvK050pXwnO/R7fB/FSTouki4ciIx5OuLlnJZIxSzx
PqGl0mkxImLNbGWoi6Lto0LYxqHN2iQtzlwTVmq9733zd3XfcXrZ3+LblHAgEt5G
TfNxEKJ8soPLyWmwDH6HWCnjZ/aIQRBTIQ05uVeEoYxSh6wOai7ss/KveoSNBbYz
gbdzoqI2Y8cgH2nbfgp3DSasaLZEdCSsIsK1u05CinE7k2qZ7KgKAUIcT/cR/grk
C6VwsnDU0OUCideXcQ8WeHutqvgZH1JgKDbznoIzeQHJD238GEu+eKhRHcz8/jeG
94zkcgJOz3KbZGYMiTh277Fvj9zzvZsbMBCedV1BTg3TqgvdX4bdkhf5cH+7NtWO
lrFj6UwAsGukBTAOxC0l/dnSmZhJ7Z1KmEWilro/gOrjtOxqRQutlIqG22TaqoPG
fYVN+en3Zwbt97kcgZDwqbuykNt64oZWc4XKCa3mprEGC3IbJTBFqglXmZ7l9ywG
EEUJYOlb2XrSuPWml39beWdKM8kzr1OjnlOm6+lpTRCBfo0wa9F8YZRhHPAkwKkX
XDeOGpWRj4ohOx0d2GWkyV5xyN14p2tQOCdOODmz80yUTgRpPVQUtOEhXQARAQAB
tCFBV1MgQ0xJIFRlYW0gPGF3cy1jbGlAYW1hem9uLmNvbT6JAlQEEwEIAD4CGwMF
CwkIBwIGFQoJCAsCBBYCAwECHgECF4AWIQT7Xbd/1cEYuAURraimMQrMRnJHXAUC
akV0ygUJDqP4lQAKCRCmMQrMRnJHXFHjD/9eyZLYcKuQOlLvtqSDtUBiEZf6ZZjM
i3ygYH8rJNtuToUH+HvSpe819urJCquXhDrlK6N+aqW0hCLtNABJG/vsafIgvIYJ
hSGgpgtNnQyMV1jViRWqPjbouw8OkYKBThUfT1i2Y+wn58ifs6ODBCmTexWtXspA
Si+Gt49xDOW0APmbOPnI+a4HJW6tVEo6MWS0WjzpiBayR3d1A4pt4YrPfSdDgpLo
h2SLQqlRqvvVZJaWBjhkErNFpfsBA06sDcPEOb0G8LBUbR4WOcdvhe5LubJbZuxC
AG9kNPCVeQP1ixwjgjXKysaxeQ6rv0VzIQgRp6tLVLWhy6AKDNvLjFSsmXZ1Wl08
Y/RlOHXlzLuQMRE6sR1wOdRxc9TsrNWTGiBK65cvSWOy03JeBkQQ8pesqltiyxI9
U21kkgiXtTSKNGfKK8pO27D81YANhRqPK7iTp6kuFiY2WtOg90KTMNlIT+Ff85Y2
b1rHj6Z0SrCkJujhWk3IBPic/wJgz01LEc/OAdUPlby90RJZcIBhSlWhT7mXnXIO
c0HWlNQrns2s3CTyYwZSiSlYe9ApeLwhjDo8NhbFuCAy61l6O5UsR4AfZxx/rGKv
2wFb1/RN/P4gNe6vmxZAPjR0AQcwD3tc2McimOLr/22kmPz8IH3I0X7WoSFr0Biz
E91G7bb0hOb/cA==
=knv7
-----END PGP PUBLIC KEY BLOCK-----
KEY
aws_cli_zip="$setup_tmp/awscli.zip"
download "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" \
  --output "$aws_cli_zip"
download "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip.sig" \
  --output "$aws_cli_zip.sig"
gpgv --keyring "$setup_tmp/aws-cli.gpg" "$aws_cli_zip.sig" "$aws_cli_zip"
unzip -q "$aws_cli_zip" -d "$setup_tmp"
"$setup_tmp/aws/install" --update

# Only add bat's conventional name if the environment doesn't provide it.
if ! command -v bat >/dev/null 2>&1; then
  ln -s /usr/bin/batcat /usr/local/bin/bat
fi

crystal --version
/usr/local/bin/ast-grep --version
aws --version
shellcheck --version
printf 'at=info event=setup_complete\n'
