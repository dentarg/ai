source /workspace/.bash_profile

# The VM deliberately uses Bash, including Apple's bundled version.
export BASH_SILENCE_DEPRECATION_WARNING=1

# share installed gems across containers via a host-mounted volume (see bin/ai).
# bundler namespaces installs as /bundle/ruby/<abi>/..., so multiple ruby
# versions coexist and native extensions are reused. start.sh (run via `s`)
# inherits this from the interactive shell.
export BUNDLE_PATH=/bundle
# due to https://github.com/ruby/rubygems/issues/9124
export BUNDLE_DEFAULT_CLI_COMMAND=install
export BUNDLE_IGNORE_FUNDING_REQUESTS=1 # no post install messages will be printed
export BUNDLE_IGNORE_MESSAGES=1 # no funding requests will be printed
export BUNDLE_SILENCE_ROOT_WARNING=1
export HOMEBREW_NO_ASK=1
export HISTFILE=/commandhistory/.bash_history
# append to history file after each command
export PROMPT_COMMAND="history -a"
# allows claude to start with --dangerously-skip-permissions as root
export IS_SANDBOX=1
# our own tools
export PATH=$PATH:/usr/local/bin

# Claude Code
#
# Dynamic flavor text (AI-generated filler)
export DISABLE_NON_ESSENTIAL_MODEL_CALLS=1
# No "here's what happened while you were away" recap
export CLAUDE_CODE_ENABLE_AWAY_SUMMARY=0

# the default is too low
ulimit -n 10480

# chruby
chruby_dir="${HOME}/chruby/share/chruby"
if [ -f $chruby_dir/chruby.sh ]; then
    . $chruby_dir/chruby.sh

    # Set RUBIES after chruby.sh (which initializes it as empty) but before
    # auto.sh (which sets up a DEBUG trap that fires immediately)
    RUBIES_DIR="${HOME}/.local/share/rv/rubies"
    if [[ -d $RUBIES_DIR ]]; then
      find $RUBIES_DIR -type d -empty -delete
      RUBIES=($RUBIES_DIR/*)
    fi

    # auto.sh sets a DEBUG trap for auto-switching ruby versions on cd.
    # Only useful in interactive shells; in scripts it breaks set -u (nounset)
    # because chruby_auto uses uninitialized variables.
    if [[ $- == *i* ]]; then
      . $chruby_dir/auto.sh
    fi
fi

alias lsa="ls -ahl"
alias b=bundle
alias bat='bat --pager='
alias l=/usr/local/bin/claude-login
alias s=/usr/local/bin/start.sh
alias x=exit

link_dotfiles () {
  local dir=${1:-/settings/dotfiles}
  local file base target excludes_file

  for file in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
    [[ -e "$file" || -L "$file" ]] || continue
    base=${file##*/}
    case "$base" in
      .bashrc|.bash_profile) continue ;;
    esac
    target="$HOME/$base"
    # Preserve real directories, but replace symlinks without following them.
    [[ -d "$target" && ! -L "$target" ]] && continue
    ln -sfn "$file" "$target"
  done

  # Check after linking: the personal ignore file may be another dotfile.
  file="$dir/.gitconfig"
  target="$HOME/.gitconfig"
  [[ -f "$file" && -L "$target" ]] || return 0
  excludes_file=$(git config --file "$file" --includes --path \
    --get core.excludesFile) || return 0
  if [[ -n "$excludes_file" && ! -f "$excludes_file" ]]; then
    # Keep host settings intact and override only the missing ignore path.
    rm -f "$target"
    git config --file "$target" include.path "$file"
    git config --file "$target" core.excludesFile /etc/gitignore
  fi
}

__git_ps1() {
  local branch
  branch=$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)
  [[ -z "$branch" ]] && return

  local status=""
  local git_status
  git_status=$(git status --porcelain 2>/dev/null)

  [[ -n "$git_status" ]] && status="*"
  git rev-parse --verify --quiet @{upstream} >/dev/null 2>&1 && {
    local ahead behind
    ahead=$(git rev-list --count @{upstream}..HEAD 2>/dev/null)
    behind=$(git rev-list --count HEAD..@{upstream} 2>/dev/null)
    [[ "$ahead" -gt 0 ]] && status="${status}↑${ahead}"
    [[ "$behind" -gt 0 ]] && status="${status}↓${behind}"
  }

  echo " (${branch}${status})"
}

PS1='\[\e[1;32m\]\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[1;33m\]$(__git_ps1)\[\e[0m\]\$ '

# Include the VM hostname in terminal tabs, where every workspace is /app.
case "${TERM:-}" in
  xterm*|screen*|tmux*|rxvt*) PS1='\[\e]0;\h:\w\a\]'"$PS1" ;;
esac

link_dotfiles

# source user's bashrc from dotfiles if present (after container setup)
[[ -f /settings/dotfiles/.bashrc ]] && source /settings/dotfiles/.bashrc

# When bin/ai selects an agent, auto-launch the requested
# agent on the console shell. These flags live in the container env, so they
# also leak into every later `podman exec` shell (e.g. bin/pod) — guard on the
# console tty so only the systemd shell.service session auto-launches.
# /dev/console is a symlink to the console's pts (e.g. /dev/pts/0); the
# shell.service runs on that pts, while `podman exec` shells get the next pts
# and drop to a normal prompt.
# Unset first so nested shells (and claude's own subshells) don't relaunch;
# on exit you're left at a normal prompt.
auto_launch_requested=false
if [[ -n "${CLAUDE_AUTO_START:-}" || -n "${CLAUDE_PROFILE:-}" || -n "${CLAUDE_RESUME:-}" || -n "${CLAUDE_TELEPORT:-}" || -n "${CLAUDE_MODEL:-}" || -n "${CODEX_AUTO_START:-}" || -n "${CODEX_PROFILE:-}" || -n "${CODEX_RESUME:-}" ]]; then
  auto_launch_requested=true
fi
if [[ -n "${ANTIGRAVITY_AUTO_START:-}" || -n "${ANTIGRAVITY_PROFILE:-}" || -n "${ANTIGRAVITY_RESUME:-}" ]]; then
  auto_launch_requested=true
fi

if [[ $- == *i* && "$auto_launch_requested" == true ]] && \
   { [[ "${AI_AUTO_LAUNCH:-}" == 1 ]] || [[ "$(tty)" == "$(readlink -f /dev/console)" ]]; }; then
  profile="${CLAUDE_PROFILE:-}"
  resume="${CLAUDE_RESUME:-}"
  teleport="${CLAUDE_TELEPORT:-}"
  model="${CLAUDE_MODEL:-}"
  reuse_login="${CLAUDE_REUSE_LOGIN:-}"
  codex_auto_start="${CODEX_AUTO_START:-}"
  codex_profile="${CODEX_PROFILE:-}"
  codex_resume="${CODEX_RESUME:-}"
  antigravity_auto_start="${ANTIGRAVITY_AUTO_START:-}"
  antigravity_profile="${ANTIGRAVITY_PROFILE:-}"
  antigravity_resume="${ANTIGRAVITY_RESUME:-}"
  fork_session="${AI_FORK_SESSION:-}"
  unset AI_AUTO_LAUNCH CLAUDE_AUTO_START CLAUDE_PROFILE CLAUDE_RESUME CLAUDE_TELEPORT CLAUDE_MODEL CLAUDE_REUSE_LOGIN CODEX_AUTO_START CODEX_PROFILE CODEX_RESUME AI_FORK_SESSION
  unset ANTIGRAVITY_AUTO_START ANTIGRAVITY_PROFILE ANTIGRAVITY_RESUME

  if [[ -n "$antigravity_auto_start" || -n "$antigravity_profile" || -n "$antigravity_resume" ]]; then
    start.sh || true
    antigravity_args=()
    [[ -n "$antigravity_profile" ]] && antigravity_args+=(--profile "$antigravity_profile")
    [[ -n "$antigravity_resume" ]] && antigravity_args+=(--conversation "$antigravity_resume")
    g "${antigravity_args[@]}"
  elif [[ -n "$codex_auto_start" || -n "$codex_resume" ]]; then
    start.sh || true
    cx_args=()
    [[ -n "$codex_profile" ]] && cx_args+=("$codex_profile")
    [[ -n "$codex_resume" ]] && cx_args+=(--resume "$codex_resume")
    [[ "$fork_session" == 1 ]] && cx_args+=(--fork)
    cx "${cx_args[@]}"
  else
    c_args=()
    [[ -n "$profile" ]] && c_args+=("$profile")
    [[ -n "$resume" ]] && c_args+=(--resume "$resume")
    [[ "$fork_session" == 1 ]] && c_args+=(--fork)
    if [[ "$teleport" == 1 ]]; then
      c_args+=(--teleport)
    elif [[ -n "$teleport" ]]; then
      c_args+=("--teleport=$teleport")
    fi
    [[ -n "$model" ]] && c_args+=(--model "$model")
    [[ "$reuse_login" == 1 ]] && c_args+=(--reuse-login)
    c "${c_args[@]}"
  fi
fi
