#!/bin/bash
set -euo pipefail
assets=/tmp/ai-macos-build
export HOMEBREW_NO_ASK=1 HOMEBREW_NO_ANALYTICS=1 NONINTERACTIVE=1
if [[ ! -x /opt/homebrew/bin/brew ]]; then
  curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o /tmp/ai-homebrew.sh
  /bin/bash /tmp/ai-homebrew.sh
  rm /tmp/ai-homebrew.sh
fi
eval "$(/opt/homebrew/bin/brew shellenv)"
brew install bash coreutils findutils gnu-sed gnu-tar grep jq git git-lfs \
  ripgrep ast-grep bat imagemagick ncurses node@22 ruby python go rust mise fnox \
  postgresql@17 redis lavinmq erlang@28 rabbitmq toxiproxy hashicorp/tap/terraform awscli
brew tap jdx/arbitre https://github.com/jdx/arbitre
brew install --cask jdx/arbitre/arbitre
arbitre --version
cat > "$HOME/.bash_profile" <<'PROFILE'
export PATH=/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:$HOME/.local/bin:$PATH
export PATH=/opt/homebrew/opt/node@22/bin:/opt/homebrew/opt/ruby/bin:$PATH
export PATH=/opt/homebrew/opt/postgresql@17/bin:$PATH
export PATH=/opt/homebrew/opt/erlang@28/bin:/opt/homebrew/opt/rabbitmq/sbin:$PATH
for tool in coreutils findutils gnu-sed gnu-tar grep; do
  export PATH="/opt/homebrew/opt/$tool/libexec/gnubin:$PATH"
done
PROFILE
source "$HOME/.bash_profile"
bash "$assets/lima/macos/xcode.sh"
# Keep Homebrew Ruby available while providing the exact project version.
bash "$assets/inside_deps/ruby-package.sh" install "$HOME/.rubies/ruby-4.1.0"
while IFS= read -r package; do
  [[ -n "$package" ]] && npm install -g "$package"
done < "$assets/inside_deps/npm-packages.txt"
npm install -g "@openai/codex@$(cat "$assets/versions/codex")"
bash "$assets/lima/assets/claude.sh" "$(cat "$assets/versions/claude-code")"
bash "$assets/inside_deps/_antigravity.sh" "$assets/versions/antigravity-cli.json"
rm -rf "$HOME/.claude"
# This is a generated cache, and the installer expects an empty destination.
sudo rm -rf /opt/codex-plugins
sudo mkdir -p /usr/local/bin /opt/codex-plugins
sudo chown "$(id -un)":staff /opt/codex-plugins
bash "$assets/inside_deps/_codex_plugins.sh" "$assets/versions/codex-plugins" /opt/codex-plugins
sudo chown -R root:wheel /opt/codex-plugins
sudo install -m 644 "$assets/tools/agent-skills.sh" /usr/local/bin/agent-skills.sh
sudo install -d /opt/ai-skills/gh-host
sudo install -m 644 "$assets/skills/gh-host/SKILL.md" /opt/ai-skills/gh-host/SKILL.md
sudo install -d /opt/ai-skills/arbitre
sudo install -m 644 "$assets/skills/arbitre/SKILL.md" /opt/ai-skills/arbitre/SKILL.md
for mapping in claude.sh:c codex.sh:cx antigravity.sh:g claude-hook.sh:claude-hook \
  claude-permission-hook.sh:claude-permission-hook claude-login.sh:claude-login \
  codex-hook.sh:codex-hook gh-host.sh:gh-host op-read.sh:op-read exit.sh:x; do
  sudo install -m 755 "$assets/tools/${mapping%:*}" "/usr/local/bin/${mapping#*:}"
done
for tool in codex-login refresh-tokens; do
  sudo install -m 755 "$assets/bin/$tool" "/usr/local/bin/$tool"
done
sudo install -m 755 "$assets/lima/macos/start.sh" /usr/local/bin/start.sh
install -m 644 "$assets/dot.bashrc" "$HOME/.bashrc"
install -m 644 "$assets/dot.gemrc" "$HOME/.gemrc"
sudo install -m 644 "$assets/lima/assets/gitconfig" /etc/gitconfig
sudo install -m 644 "$assets/gitignore-global" /etc/gitignore
# Homebrew Git reads its own system config; retain its credential helper.
sudo "$(command -v git)" config --system --fixed-value --replace-all \
  include.path /etc/gitconfig /etc/gitconfig
git lfs install
# Native macOS gems stay separate from the Linux bundle cache on the host.
mkdir -p "$HOME/.local/bin"
touch "$HOME/.ai-macos-provisioned"
echo 'at=info msg="macOS provisioning complete"'
