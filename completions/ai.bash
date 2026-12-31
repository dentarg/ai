_ai_github_profile_options() {
  local base=${XDG_CONFIG_HOME:-}
  case "$base" in /*) ;; *) base="$HOME/.config" ;; esac
  jq -r '.profiles | keys[] | select(test("^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$")) | "--github=" + .' \
    "$base/ai/github-bridge.json" 2>/dev/null || true
}

_ai_browser_profile_options() {
  local path
  printf '%s\n' --host-browser=default
  for path in "${AI_DIR:-${HOME}/ai}/host-browser/profiles"/*; do
    [[ -d "$path" ]] || continue
    printf '%s\n' "--host-browser=${path##*/}"
  done
}

_ai_antigravity_profiles() {
  local path
  for path in "${AI_DIR:-${HOME}/ai}/settings"/antigravity_*; do
    [[ -d "$path" ]] || continue
    printf '%s\n' "${path##*/antigravity_}"
  done
}

_ai_complete() {
  local command=${COMP_WORDS[0]}
  local current=${COMP_WORDS[COMP_CWORD]}
  local first=${COMP_WORDS[1]:-}
  local action=${COMP_WORDS[2]:-}
  local agent=${COMP_WORDS[4]:-}
  local values=

  case "$COMP_CWORD" in
    1)
      values="profile models session completion c claude cx codex g antigravity --resume --fork --fork-session --teleport --model --ports --udp-ports --vm
        --keep-vm --gpu --nested-virt --cpus --memory --github --1password
        --host-browser --remote --reuse-login --fast --help
        $(_ai_browser_profile_options) $(_ai_github_profile_options)"
      ;;
    2)
      case "$first" in
        profile) values='list create remove set-model login --help' ;;
        models) values='list refresh --help' ;;
        session) values='start attach list stop logs replay ports invite invitations revoke join --help' ;;
        completion) values='bash zsh' ;;
        c|claude|cx|codex)
          values="$("$command" profile list 2>/dev/null | awk 'NR > 1 {print $1}')
            --resume --fork --vm --keep-vm --gpu --nested-virt --cpus --memory
            --ports --udp-ports --github --1password --host-browser --help"
          case "$first" in c|claude) values="$values --remote --reuse-login --fast --fork-session --teleport --model" ;; esac
          values="$values $(_ai_browser_profile_options) $(_ai_github_profile_options)"
          ;;
        g|antigravity)
          values="$(_ai_antigravity_profiles) --resume --vm --macos --keep-vm
            --gpu --nested-virt --cpus --memory --ports --udp-ports --github
            --1password --host-browser --help
            $(_ai_browser_profile_options) $(_ai_github_profile_options)"
          ;;
      esac
      ;;
    3)
      case "$first:$action" in
        c:*|claude:*) values="--reuse-login" ;;
        profile:create) values= ;;
        profile:remove|profile:set-model|profile:login)
          values=$("$command" profile list 2>/dev/null | awk 'NR > 1 {print $1}') ;;
        models:list) values='codex claude' ;;
      esac
      ;;
    4)
      case "$first:$action" in
        profile:set-model|profile:login) values='codex claude' ;;
      esac
      ;;
    5)
      if [[ "$first" == profile && "$action" == set-model ]]; then
        values=$("$command" models list "$agent" 2>/dev/null)
      fi
      ;;
  esac

  # Model and profile names cannot contain whitespace.
  # shellcheck disable=SC2207
  COMPREPLY=($(compgen -W "$values" -- "$current"))
}

complete -F _ai_complete ai bin/ai ./bin/ai
