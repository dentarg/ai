FROM ubuntu:26.04 AS workspace

COPY inside_deps/ubuntu-packages.txt /tmp/ubuntu-packages.txt
RUN apt-get update \
     && xargs apt-get install -y --no-install-recommends < /tmp/ubuntu-packages.txt \
     && yes | unminimize \
     && rm -rf /var/lib/apt/lists /var/cache/apt/archives /tmp/ubuntu-packages.txt

COPY inside_deps/chromium-packages.txt /tmp/chromium-packages.txt
COPY inside_deps/install-utils.sh \
     inside_deps/install-chromium.sh \
     /tmp/ai-build/
RUN bash /tmp/ai-build/install-chromium.sh /tmp/chromium-packages.txt \
    && rm -rf /tmp/ai-build /tmp/chromium-packages.txt

ENV HOME=/workspace
ENV RUBIES_DIR="${HOME}/.local/share/rv/rubies"
RUN useradd --no-create-home --home-dir /workspace --shell /bin/bash ai-build \
    && install -d -o ai-build -g ai-build \
      /workspace /home/linuxbrew /home/linuxbrew/.linuxbrew
WORKDIR $HOME

COPY inside_deps/workspace.sh \
     inside_deps/mise-tools.txt \
     inside_deps/brew-packages.txt \
     inside_deps/npm-packages.txt \
     inside_deps/rv-ruby-versions.txt \
     inside_deps/ruby-package.sh \
     inside_deps/rv-ruby-install.sh \
     inside_deps/ruby-build-versions.txt \
     inside_deps/_brew.sh \
     inside_deps/_mise.sh \
     inside_deps/_nvm.sh \
     inside_deps/_rv.sh \
     /tmp/ai-build/

# Homebrew always installs under /home/linuxbrew/.linuxbrew. Keep the expensive
# user-space toolchain recipe shared with the Lima VM. BuildKit does not expose
# the container markers that Homebrew uses to permit installation as root.
# The optional github_token secret lets rv-ruby-install.sh fetch Rubies that
# rv-ruby has built but not yet released.
ENV BASH_ENV="/workspace/.bash_profile"
USER ai-build
RUN --mount=type=secret,id=github_token,mode=0444 \
    GH_TOKEN=$(cat /run/secrets/github_token 2>/dev/null || true) \
    bash /tmp/ai-build/workspace.sh \
      /tmp/ai-build \
      /tmp/ai-build/mise-tools.txt \
      /tmp/ai-build/brew-packages.txt \
      /tmp/ai-build/npm-packages.txt \
      /tmp/ai-build/rv-ruby-versions.txt \
      /tmp/ai-build/ruby-build-versions.txt
USER root
RUN rm -rf /tmp/ai-build

FROM workspace AS runtime

# Pi can use the shared llama.cpp server running in a GPU VM. The duration
# extension keeps its per-task timing consistent in containers and VMs.
COPY --chmod=755 tools/local-code.sh /usr/local/bin/local-code
COPY --chmod=755 tools/model-download /usr/local/bin/model-download
COPY --chmod=644 tools/pi-duration.ts /usr/local/share/ai/pi-duration.ts

COPY inside_deps/install-utils.sh \
     inside_deps/install-system-tools.sh \
     /tmp/ai-build/
RUN bash /tmp/ai-build/install-system-tools.sh && rm -rf /tmp/ai-build

# amqpcat - AMQP CLI tool
COPY --from=cloudamqp/amqpcat /amqpcat /usr/bin/amqpcat

#
# systemd
#

# Default is SIGTERM (15), but systemd ignores that. Systemd expects SIGRTMIN+3 (37) to initiate a clean shutdown
# Without it, podman would send SIGTERM, systemd ignores it, then after a timeout podman sends SIGKILL
STOPSIGNAL SIGRTMIN+3

# disables login prompt
RUN systemctl mask getty.target console-getty.service

# this gets us the behaviour we had without systemd: a shell is started, container stops when we exit the shell
COPY <<-EOT /etc/systemd/system/shell.service
[Unit]
Description=Interactive Shell
After=multi-user.target

[Service]
Type=simple
Environment=HOME=$HOME
PassEnvironment=HOST_DIR PORT HOST_PORT CLAUDE_PROFILE CLAUDE_RESUME CODEX_AUTO_START CODEX_PROFILE CODEX_RESUME AI_REMOTE AI_FAST OP_BRIDGE_URL OP_BRIDGE_TOKEN OP_BRIDGE_CA
PassEnvironment=AI_FORK_SESSION CLAUDE_TELEPORT CLAUDE_MODEL CLAUDE_REUSE_LOGIN
PassEnvironment=ANTIGRAVITY_AUTO_START ANTIGRAVITY_PROFILE ANTIGRAVITY_RESUME
PassEnvironment=GH_BRIDGE_URL GH_BRIDGE_TOKEN GH_BRIDGE_CA
PassEnvironment=HOST_BROWSER_URL HOST_BROWSER_TOKEN HOST_BROWSER_CA NODE_EXTRA_CA_CERTS
ExecStart=/bin/bash
WorkingDirectory=/app
StandardInput=tty
StandardOutput=tty
StandardError=tty
TTYPath=/dev/console
TTYReset=yes
TTYVHangup=yes
# Quiet the harmless "Failed to make mounts private" warning systemd-shutdown
# emits in the unprivileged container; it inherits the manager log level.
ExecStopPost=/usr/bin/systemctl log-level err
ExecStopPost=/bin/kill -37 1

[Install]
WantedBy=multi-user.target
EOT

RUN systemctl enable shell.service

#
# Coding agents (Claude Code, Codex, Antigravity CLI)
#
# Agent versions are pinned in versions/ and refreshed by build_image flags.

# Codex — npm global, pinned version
COPY versions/codex /tmp/codex-version
COPY versions/claude-code /tmp/claude-version
COPY versions/antigravity-cli.json /tmp/antigravity-release.json
COPY inside_deps/_claude.sh /tmp/claude-installer.sh
COPY inside_deps/_antigravity.sh /tmp/antigravity-installer.sh
COPY inside_deps/install-agents.sh /tmp/install-agents.sh
RUN bash /tmp/install-agents.sh \
      "$(cat /tmp/codex-version)" \
      "$(cat /tmp/claude-version)" \
      /tmp/claude-installer.sh \
      /tmp/antigravity-release.json \
      /tmp/antigravity-installer.sh \
    && rm /tmp/codex-version /tmp/claude-version \
          /tmp/claude-installer.sh /tmp/install-agents.sh \
          /tmp/antigravity-release.json /tmp/antigravity-installer.sh

# Codex plugins — clone pinned marketplaces and build the cache/configuration
# copied into each ephemeral session by tools/codex.sh.
COPY inside_deps/_codex_plugins.sh ./
COPY versions/codex-plugins /tmp/codex-plugins
RUN bash _codex_plugins.sh /tmp/codex-plugins /opt/codex-plugins \
    && rm _codex_plugins.sh /tmp/codex-plugins

# Claude Code plugins — every marketplace pinned in versions/claude-plugins is
# cloned in and its plugins exposed under /opt/claude-plugins/enabled, which
# tools/claude.sh links into each session's ~/.claude/skills/. They then load in
# every project with no marketplace registration and no per-project config.
#
# Deliberately not "claude plugin install": ~/.claude is a fresh per-session
# directory (see tools/claude.sh), and an install writes marketplace and install
# records full of absolute paths into it — all discarded on the next launch.
COPY inside_deps/_claude_plugins.sh ./
COPY versions/claude-plugins /tmp/claude-plugins
RUN bash _claude_plugins.sh /tmp/claude-plugins /opt/claude-plugins \
    && rm _claude_plugins.sh /tmp/claude-plugins

# created by claude native installer and by the plugin validation above
RUN rm -rf $HOME/.claude $HOME/.claude.json

# last, so editing the blocklist doesn't re-clone the marketplaces above
COPY claude/plugins.blocklist /opt/claude-plugins/blocklist
COPY skills /opt/ai-skills
COPY tools/agent-skills.sh /usr/local/bin/agent-skills.sh

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

# do this late to allow tweaking without rebuilding previous layers
COPY ./tools/start.sh /usr/local/bin/start.sh
COPY ./tools/screenshot.sh /usr/local/bin/screenshot.sh
COPY ./tools/claude.sh /usr/local/bin/c
COPY ./tools/codex.sh /usr/local/bin/cx
COPY ./tools/antigravity.sh /usr/local/bin/g
COPY ./tools/exit.sh /usr/local/bin/x
COPY ./tools/loki.sh /usr/local/bin/loki
COPY ./tools/gh-host.sh /usr/local/bin/gh-host
COPY ./tools/op-read.sh /usr/local/bin/op-read
COPY ./tools/claude-hook.sh /usr/local/bin/claude-hook
COPY ./tools/claude-permission-hook.sh /usr/local/bin/claude-permission-hook
COPY ./tools/claude-login.sh /usr/local/bin/claude-login
COPY ./tools/codex-hook.sh /usr/local/bin/codex-hook
COPY dot.bashrc $HOME/.bashrc
COPY dot.gemrc $HOME/.gemrc
COPY .gitconfig /etc/gitconfig
RUN git lfs install --system \
    && test "$(git config --system --get filter.lfs.process)" = "git-lfs filter-process"
COPY gitignore-global /etc/gitignore
COPY bin/codex-login /usr/local/bin/codex-login
COPY bin/refresh-tokens /usr/local/bin/refresh-tokens
RUN chmod +x /usr/local/bin/start.sh \
             /usr/local/bin/screenshot.sh \
             /usr/local/bin/c \
             /usr/local/bin/cx \
             /usr/local/bin/g \
             /usr/local/bin/x \
             /usr/local/bin/loki \
             /usr/local/bin/gh-host \
             /usr/local/bin/op-read \
             /usr/local/bin/claude-hook \
             /usr/local/bin/claude-permission-hook \
             /usr/local/bin/claude-login \
             /usr/local/bin/codex-hook \
             /usr/local/bin/codex-login \
             /usr/local/bin/refresh-tokens

# Quiet systemd: hide status messages and the INFO-level boot banner
# (systemd version, detected virtualization/architecture, "Queued start job…").
RUN mkdir -p /etc/systemd/system.conf.d && \
    printf '[Manager]\nShowStatus=no\nLogLevel=warning\n' > /etc/systemd/system.conf.d/hide-status.conf

# Standalone participant client; no repository checkout is needed to join.
COPY tools/session/session.rb tools/session/remote.rb /usr/local/lib/ai/session/
COPY --chmod=755 tools/session/ai-join /usr/local/bin/ai-join

CMD ["/sbin/init"]
