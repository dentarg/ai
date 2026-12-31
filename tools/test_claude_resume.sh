#!/bin/bash

set -euo pipefail
# BASH_ENV startup files reset HOME and install a DEBUG trap that
# rewrites PATH, defeating fake homes and stubbed commands.
[[ -z "${BASH_ENV:-}" ]] || exec env -u BASH_ENV bash "$0" "$@"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tools/claude.sh
source "${SCRIPT_DIR}/claude.sh"

assert_equal () {
  local expected=$1
  local actual=$2
  local message=$3

  if [[ "$actual" != "$expected" ]]; then
    echo "at=fatal msg=\"${message}\" expected=\"${expected}\" actual=\"${actual}\"" >&2
    exit 1
  fi
}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

session_id=11111111-2222-4333-8444-555555555555
subagent_id=agent-a1111111111111111
run_dir="${tmpdir}/example_claude"
workspace_dir="${run_dir}/projects/example-workspace"
session_dir="${workspace_dir}/${session_id}"
other_workspace_dir="${tmpdir}/example_gemini/projects/example-workspace"
expected="${workspace_dir}/${session_id}.jsonl"

mkdir -p "$other_workspace_dir"
printf '{}\n' > "${other_workspace_dir}/${session_id}.jsonl"

mkdir -p "${session_dir}/subagents"
printf '{}\n' > "${session_dir}/subagents/${subagent_id}.jsonl"
printf '{}\n' > "$expected"

actual=$(find_resume_jsonl "$tmpdir" "$session_id")
assert_equal "$expected" "$actual" "resume lookup selected wrong transcript"

actual=$(find_resume_jsonl "$tmpdir" "${session_id:0:8}")
assert_equal "$expected" "$actual" "resume prefix lookup selected wrong transcript"

ln -s "$tmpdir" "$tmpdir/history-link"
actual=$(find_resume_jsonl "$tmpdir/history-link" "$session_id" || true)
assert_equal "$tmpdir/history-link/${expected#"$tmpdir/"}" "$actual" \
  "resume lookup did not follow the macOS history root symlink"

actual=$(find_resume_jsonl "$tmpdir" "$subagent_id" || true)
assert_equal "" "$actual" "resume lookup should ignore subagent transcripts"

base_settings="${tmpdir}/base-settings.json"
profile_settings="${tmpdir}/profile-settings.json"
merged_settings="${tmpdir}/merged-settings.json"
printf '%s\n' \
  '{"model":"opus","effortLevel":"xhigh","env":{"base":"yes"}}' \
  > "$base_settings"
printf '%s\n' '{"model":"sonnet","env":{"profile":"yes"}}' \
  > "$profile_settings"

install_claude_settings \
  "$base_settings" "$profile_settings" "$merged_settings"
assert_equal sonnet "$(jq -r .model "$merged_settings")" \
  "Claude profile did not override the base model"
assert_equal xhigh "$(jq -r .effortLevel "$merged_settings")" \
  "Claude profile discarded the base effort"
jq -e '.env == {"base":"yes","profile":"yes"}' \
  "$merged_settings" >/dev/null

printf '%s\n' '{invalid' > "$profile_settings"
if install_claude_settings \
  "$base_settings" "$profile_settings" "$merged_settings" 2>/dev/null; then
  echo 'at=fatal msg="invalid Claude profile settings were merged"' >&2
  exit 1
fi
assert_equal sonnet "$(jq -r .model "$merged_settings")" \
  "invalid Claude profile settings replaced the previous settings"

fake_bin="${tmpdir}/bin"
home_dir="${tmpdir}/home"
settings_root="${tmpdir}/settings"
captured_settings="${tmpdir}/captured-settings.json"
captured_args="${tmpdir}/captured-args"
mkdir -p "$fake_bin" "$home_dir" "${settings_root}/claude_alpha"
printf '%s\n' '{"model":"sonnet"}' > \
  "${settings_root}/claude_alpha/settings.json"
cat > "${fake_bin}/start.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "${fake_bin}/refresh-tokens" <<'EOF'
#!/bin/sh
[ "$*" = --login ] || exit 1
[ -z "$FAIL_LOGIN" ] || exit 1
echo private > "$CREDENTIALS_DIR/.credentials.json"
EOF
echo shared > "$settings_root/.credentials.alpha.json"
cat > "${fake_bin}/claude" <<'EOF'
#!/bin/sh
cp "$HOME/.claude/settings.json" "$CLAUDE_TEST_SETTINGS"
printf '%s\n' "$@" > "$CLAUDE_TEST_ARGS"
EOF
chmod +x "${fake_bin}/refresh-tokens" "${fake_bin}/start.sh" "${fake_bin}/claude"

launch_claude () {
  HOME="$home_dir" HISTORY_ROOT="${tmpdir}/launch-history" \
  SETTINGS_ROOT="$settings_root" CLAUDE_SETTINGS_FILE="$base_settings" \
  CLAUDE_TEST_SETTINGS="$captured_settings" CLAUDE_TEST_ARGS="$captured_args" \
  PLUGIN_ROOT="${tmpdir}/plugins" PLUGIN_BLOCKLIST="${tmpdir}/plugins.blocklist" \
  PATH="${fake_bin}:$PATH" bash "$SCRIPT_DIR/claude.sh" "$@"
}

launch_claude alpha
assert_equal sonnet "$(jq -r .model "$captured_settings")" \
  "Claude launch did not load profile settings"
assert_equal xhigh "$(jq -r .effortLevel "$captured_settings")" \
  "Claude launch did not retain base settings"
if grep -Eq '^--(model|effort)$' "$captured_args"; then
  echo 'at=fatal msg="Claude launch arguments override profile settings"' >&2
  exit 1
fi

first_home=$(readlink "$home_dir/.claude")
assert_equal private "$(cat "$first_home/.credentials.json")" "expected a fresh login"
test -f "$first_home/.private-oauth"
assert_equal shared "$(cat "$settings_root/.credentials.alpha.json")" "profile token changed"

rm "$captured_args"
if FAIL_LOGIN=1 launch_claude alpha; then
  echo 'at=fatal msg="Claude launched after failed login"' >&2
  exit 1
fi
test ! -e "$captured_args"
FAIL_LOGIN=1 launch_claude alpha --reuse-login
assert_equal shared "$(cat "$home_dir/.claude/.credentials.json")" "expected profile login"
test ! -e "$home_dir/.claude/.private-oauth"
assert_equal private "$(cat "$first_home/.credentials.json")" "previous session token changed"

printf '%s\n' alpha > "$run_dir/.profile"
for fork_flag in '' --fork --fork-session; do
  arguments=(--resume "${session_id:0:8}")
  [[ -n "$fork_flag" ]] && arguments+=("$fork_flag")
  HOME="$home_dir" HISTORY_ROOT="$tmpdir" SETTINGS_ROOT="$settings_root" \
  CLAUDE_SETTINGS_FILE="$base_settings" CLAUDE_TEST_SETTINGS="$captured_settings" \
  CLAUDE_TEST_ARGS="$captured_args" PLUGIN_ROOT="${tmpdir}/plugins" \
  PLUGIN_BLOCKLIST="${tmpdir}/plugins.blocklist" PATH="${fake_bin}:$PATH" \
    bash "$SCRIPT_DIR/claude.sh" "${arguments[@]}"
  expected_args=(--dangerously-skip-permissions --resume "$session_id")
  [[ -n "$fork_flag" ]] && expected_args+=(--fork-session)
  diff -u <(printf '%s\n' "${expected_args[@]}") "$captured_args"
  assert_equal "$run_dir" "$(readlink "$home_dir/.claude")" \
    "resume or fork did not use the original session home"
  assert_equal sonnet "$(jq -r .model "$captured_settings")" \
    "resume or fork did not detect the saved Claude profile"
done
if (main alpha --fork) >"$tmpdir/fork-error" 2>&1; then
  echo 'at=fatal msg="Claude accepted --fork without --resume"' >&2
  exit 1
fi
grep -F -- '--fork requires --resume' "$tmpdir/fork-error" >/dev/null

teleport_link=https://claude.ai/code/session_01Example
for teleport_args in '--teleport' "--teleport ${teleport_link}" \
  '--teleport=session_01Example'; do
  read -r -a arguments <<< "$teleport_args"
  launch_claude "${arguments[@]}" alpha
  teleport_id=${teleport_args#--teleport}
  teleport_id=${teleport_id#[ =]}
  expected_args=(--dangerously-skip-permissions --teleport)
  [[ -n "$teleport_id" ]] && expected_args+=("$teleport_id")
  diff -u <(printf '%s\n' "${expected_args[@]}") "$captured_args"
done
for model_args in '--model sonnet' '--model=sonnet'; do
  read -r -a arguments <<< "$model_args"
  launch_claude alpha "${arguments[@]}"
  diff -u <(printf '%s\n' --dangerously-skip-permissions --model sonnet) \
    "$captured_args"
done
if (main alpha --teleport --resume "$session_id") >"$tmpdir/teleport-error" 2>&1; then
  echo 'at=fatal msg="Claude accepted --teleport with --resume"' >&2
  exit 1
fi
grep -F -- '--teleport cannot be combined with --resume' \
  "$tmpdir/teleport-error" >/dev/null

echo 'at=info msg="claude resume lookup tests passed"'
