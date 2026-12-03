#!/usr/bin/env bash
# Behaviour tests for ANIX (scripts/core/anix.sh).
#
# Run by scripts/check-scripts.py, one suite per Bash tool. These tests
# exercise Bash code directly (running it in sandboxes, or sourcing
# functions out of it), so they stay Bash until anix.sh itself
# is ported, then move to its new language with it.
set -euo pipefail
# shellcheck source=../../release/bash-testlib.sh
source "$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../release" && pwd)/bash-testlib.sh"

# ── anix.sh end-to-end behavior tests ──────────────────────────────────────────
# Each block below runs the real scripts/anix.sh against a throwaway
# ANIX_SYSTEM_CONFIG directory (ANIX_NO_SUDO/ANIX_ASSUME_YES bypass root and
# prompts — see anix.sh's confirm()/run_as_root()), then asserts on the
# actual file/git state it produced, not just its printed output.
tmp_anix="$tmp_ok/anix.nix"

printf '%s\n' \
  '{ ... }:' \
  '{' \
  '  anix.enable = true;' \
  '  anix.hostname = "testbox";' \
  '  anix.timezone = "UTC";' \
  '  anix.keyboard.console = "us";' \
  '  anix.keyboard.xkb = "us";' \
  '  anix.desktop = "gnome";' \
  '  anix.wallpaper = "titlis-alps.jpg";' \
  '}' > "$tmp_anix"

anix_output="$(
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  ANIX_CONFIG_FILE="$tmp_anix" \
  ANIX_SYSTEM_CONFIG="$tmp_ok" \
  scripts/anix.sh show 2>&1
)"

if printf '%s' "$anix_output" | grep -q "testbox" \
  && printf '%s' "$anix_output" | grep -q "titlis-alps.jpg"; then
  pass "runtime: anix fallback UI show"
else
  fail "runtime: anix fallback UI show"
fi

tmp_anix_config_dir="$tmp_ok/anix-config"

mkdir -p "$tmp_anix_config_dir"

if ANIX_NO_SUDO=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_config_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh config set snapshots.push true >/dev/null \
  && grep -q "snapshots.push=true" "$tmp_anix_config_dir/.anix/config"; then
  pass "runtime: anix tool config set"
else
  fail "runtime: anix tool config set"
fi

tmp_anix_quickstart_dir="$tmp_ok/anix-quickstart"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_quickstart_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh quickstart >/dev/null \
  && [[ -f "$tmp_anix_quickstart_dir/anix.nix" ]] \
  && git -C "$tmp_anix_quickstart_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  pass "runtime: anix quickstart"
else
  fail "runtime: anix quickstart"
fi

anix_docs_output="$(
  ANIX_NO_SUDO=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_quickstart_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh docs 2>&1
)"

if printf '%s' "$anix_docs_output" | grep -q "ANIX-V1"; then
  pass "runtime: anix docs"
else
  fail "runtime: anix docs"
fi

# Found on a 4.2 VM: `anix set timezone Mars/Olympus_Mons` built and switched. Names are checked against
# zoneinfo now (TZDIR points at a fake one here).
mkdir -p "$tmp_ok/zoneinfo/Europe" && : >"$tmp_ok/zoneinfo/Europe/Paris"
anix_set_tz() {
  TZDIR="$tmp_ok/zoneinfo" ANIX_NO_SUDO=1 ANIX_ASSUME_YES=1 ANIX_SYSTEM_CONFIG="$tmp_anix_quickstart_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" ABORA_NO_ABT=1 scripts/anix.sh set timezone "$1" >/dev/null 2>&1
}
if anix_set_tz Europe/Paris && grep -q 'anix.timezone = "Europe/Paris";' "$tmp_anix_quickstart_dir/anix.nix" \
  && ! anix_set_tz Mars/Olympus_Mons && ! anix_set_tz 'not a zone' && anix_set_tz UTC \
  && grep -q 'anix.timezone = "UTC";' "$tmp_anix_quickstart_dir/anix.nix"; then
  pass "runtime: anix set timezone rejects names that aren't in zoneinfo"
else
  fail "runtime: anix set timezone rejects names that aren't in zoneinfo"
fi

# Abora's own files under abora/ are not the user's secrets. Found on a v4.1 -> 4.2 upgrade test: installer.sh's
# `local password="$1"` made the pre-update snapshot warn and, with nobody to answer, cancel.
tmp_anix_secret_dir="$tmp_ok/anix-secret"
mkdir -p "$tmp_anix_secret_dir/abora"
printf '%s\n' '{ ... }: { networking.hostName = "box"; }' > "$tmp_anix_secret_dir/configuration.nix"
printf '%s\n' 'hash_password() { local password="$1"; }' > "$tmp_anix_secret_dir/abora/installer.sh"
anix_secret_save() {
  ANIX_NO_SUDO=1 ANIX_ASSUME_YES=1 ANIX_SYSTEM_CONFIG="$tmp_anix_secret_dir" ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh save "test" 2>&1
}
abora_only_out="$(anix_secret_save)"
printf '%s\n' 'services.foo.password = "hunter2";' >> "$tmp_anix_secret_dir/configuration.nix"
user_secret_out="$(anix_secret_save)"
# A user's own directory that happens to be called abora is still scanned.
sed -i '/hunter2/d' "$tmp_anix_secret_dir/configuration.nix"
mkdir -p "$tmp_anix_secret_dir/hosts/laptop/abora"
printf '%s\n' 'services.foo.password = "hunter3";' > "$tmp_anix_secret_dir/hosts/laptop/abora/secret.nix"
nested_secret_out="$(anix_secret_save)"
if ! grep -q "Possible secret" <<<"$abora_only_out" && grep -q "Possible secret" <<<"$user_secret_out" \
  && grep -q "hunter3" <<<"$nested_secret_out"; then
  pass "runtime: anix's secret scan skips Abora's own files and still catches the user's"
else
  fail "runtime: anix's secret scan skips Abora's own files and still catches the user's"
fi

# A root-owned /etc/nixos repo is invisible to an ordinary user's git ("dubious ownership"); status must still
# see it by asking as root without a prompt (sudo -n), and must not exit on a machine without sudo.
tmp_rootrepo_bin="$tmp_ok/rootrepo-bin"; tmp_rootrepo_cfg="$tmp_ok/rootrepo-cfg"
mkdir -p "$tmp_rootrepo_bin" "$tmp_rootrepo_cfg"
printf '#!/usr/bin/env bash\n[[ -n "${FAKE_AS_ROOT:-}" ]] && [[ " $* " == *" rev-parse "* ]] && { echo true; exit 0; }\nexit 128\n' > "$tmp_rootrepo_bin/git"
# anix puts system directories first in PATH, so the fake sudo runs the fake git by its full path.
printf '#!/usr/bin/env bash\necho "sudo $*" >> "%s/sudo.log"\n[[ "$1" == -n ]] && shift\n[[ "$1" == git ]] && { shift; FAKE_AS_ROOT=1 exec "%s/git" "$@"; }\nexec "$@"\n' "$tmp_ok" "$tmp_rootrepo_bin" > "$tmp_rootrepo_bin/sudo"
chmod +x "$tmp_rootrepo_bin/git" "$tmp_rootrepo_bin/sudo"
rootrepo_status="$(ANIX_SUDO_BIN="$tmp_rootrepo_bin/sudo" ANIX_SYSTEM_CONFIG="$tmp_rootrepo_cfg" ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh status 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
if grep -qE 'git_repo[[:space:]]+yes' <<<"$rootrepo_status" && grep -q '^sudo -n git' "$tmp_ok/sudo.log"; then
  pass "runtime: anix status sees a root-owned config repo via sudo -n"
else
  fail "runtime: anix status sees a root-owned config repo via sudo -n"
fi

tmp_anix_save_dir="$tmp_ok/anix-save"

mkdir -p "$tmp_anix_save_dir"

printf '%s\n' '{ ... }: { networking.hostName = "testbox"; }' > "$tmp_anix_save_dir/configuration.nix"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_save_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh save "anix: test snapshot" >/dev/null \
  && git -C "$tmp_anix_save_dir" log --oneline -1 | grep -q "anix: test snapshot"; then
  pass "runtime: anix local snapshot"
else
  fail "runtime: anix local snapshot"
fi

tmp_anix_switch_dir="$tmp_ok/anix-switch"

tmp_anix_bin="$tmp_ok/anix-bin"

tmp_anix_log="$tmp_ok/anix-rebuild.log"

mkdir -p "$tmp_anix_switch_dir" "$tmp_anix_bin"

printf '%s\n' \
  '{' \
  '  outputs = { nixpkgs, ... }: {' \
  '    nixosConfigurations = {' \
  '      gaming = nixpkgs.lib.nixosSystem { system = "x86_64-linux"; modules = [ ]; };' \
  '    };' \
  '  };' \
  '}' > "$tmp_anix_switch_dir/flake.nix"

git -C "$tmp_anix_switch_dir" -c init.defaultBranch=main init >/dev/null

git -C "$tmp_anix_switch_dir" -c user.name=ANIX -c user.email=anix@localhost add -A

git -C "$tmp_anix_switch_dir" -c user.name=ANIX -c user.email=anix@localhost commit -m "initial" >/dev/null

printf '%s\n' \
  '#!/usr/bin/env bash' \
  'printf "%s\n" "$*" >> "$ANIX_REBUILD_LOG"' > "$tmp_anix_bin/nixos-rebuild"

chmod +x "$tmp_anix_bin/nixos-rebuild"

if PATH="$tmp_anix_bin:$PATH" \
  ANIX_REBUILD_LOG="$tmp_anix_log" \
  ANIX_NO_SUDO=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh switch nix gaming --now >/dev/null \
  && grep -q "switch --flake ${tmp_anix_switch_dir}#gaming" "$tmp_anix_log"; then
  pass "runtime: anix switch maps flake profile"
else
  fail "runtime: anix switch maps flake profile"
fi

# `anix switch nix` (family only, no profile) must fall through to the
# "Usage: anix switch nix <profile> [--now]" message rather than misreading
# the leftover "nix" positional as an unrecognized --flag.
anix_switch_family_only_output="$(
  PATH="$tmp_anix_bin:$PATH" \
    ANIX_NO_SUDO=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh switch nix 2>&1 || true
)"

if printf '%s' "$anix_switch_family_only_output" | grep -q "Usage: anix switch nix <profile>" \
  && ! printf '%s' "$anix_switch_family_only_output" | grep -q "Unknown switch option"; then
  pass "runtime: anix switch with family only shows usage"
else
  fail "runtime: anix switch with family only shows usage"
fi

# Simulates the "git needs root" case (a repo owned by a different UID —
# git calls this "dubious ownership" and refuses to operate as the invoking
# user): the fake `git` here fails for the calling user but succeeds via
# ANIX_ROOT_PATH's copy, exercising stage_config_for_flake()'s run_as_root
# fallback rather than just the happy path where a single git works for both.
tmp_anix_untracked_dir="$tmp_ok/anix-untracked-flake"

tmp_anix_untracked_bin="$tmp_ok/anix-untracked-bin"

tmp_anix_untracked_rootbin="$tmp_ok/anix-untracked-rootbin"

mkdir -p "$tmp_anix_untracked_dir" "$tmp_anix_untracked_bin" "$tmp_anix_untracked_rootbin"

git -C "$tmp_anix_untracked_dir" -c init.defaultBranch=main init >/dev/null

printf '%s\n' \
  '{' \
  '  outputs = { nixpkgs, ... }: {' \
  '    nixosConfigurations.abora = nixpkgs.lib.nixosSystem { system = "x86_64-linux"; modules = [ ]; };' \
  '  };' \
  '}' > "$tmp_anix_untracked_dir/flake.nix"

printf '%s\n' '{ ... }: { anix.hostname = "tracked"; }' > "$tmp_anix_untracked_dir/anix.nix"

printf '%s\n' \
  '#!/usr/bin/env bash' \
  'set -euo pipefail' \
  'if [[ "${ANIX_FAKE_GIT_NEEDS_ROOT:-0}" == 1 ]]; then' \
  '  printf "dubious ownership\n" >&2' \
  '  exit 128' \
  'fi' \
  "exec $(command -v git) \"\$@\"" > "$tmp_anix_untracked_bin/git"

chmod +x "$tmp_anix_untracked_bin/git"

printf '%s\n' \
  '#!/usr/bin/env bash' \
  'set -euo pipefail' \
  "exec $(command -v git) \"\$@\"" > "$tmp_anix_untracked_rootbin/git"

chmod +x "$tmp_anix_untracked_rootbin/git"

printf '%s\n' \
  '#!/usr/bin/env bash' \
  'set -euo pipefail' \
  'target=""' \
  'while [[ $# -gt 0 ]]; do' \
  '  case "$1" in --flake) shift; target="${1%%#*}" ;; esac' \
  '  shift || true' \
  'done' \
  'git -C "$target" ls-files --error-unmatch flake.nix >/dev/null' > "$tmp_anix_untracked_bin/nixos-rebuild"

chmod +x "$tmp_anix_untracked_bin/nixos-rebuild"

cp "$tmp_anix_untracked_bin/nixos-rebuild" "$tmp_anix_untracked_rootbin/nixos-rebuild"

if PATH="$tmp_anix_untracked_bin:$PATH" \
  ANIX_FAKE_GIT_NEEDS_ROOT=1 \
  ANIX_ROOT_PATH="$tmp_anix_untracked_rootbin:$PATH" \
  ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_untracked_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply >/dev/null 2>&1; then
  pass "runtime: anix stages untracked flake before apply"
else
  fail "runtime: anix stages untracked flake before apply"
fi

tmp_anix_pkgs_dir="$tmp_ok/anix-pkgs-header"

tmp_anix_pkgs_bin="$tmp_ok/anix-pkgs-bin"

mkdir -p "$tmp_anix_pkgs_dir" "$tmp_anix_pkgs_bin"

printf '%s\n' \
  '{' \
  '  outputs = { nixpkgs, ... }: {' \
  '    nixosConfigurations.abora = nixpkgs.lib.nixosSystem { system = "x86_64-linux"; modules = [ ]; };' \
  '  };' \
  '}' > "$tmp_anix_pkgs_dir/flake.nix"

printf '%s\n' \
  '{ ... }:' \
  '{' \
  '  anix.enable = true;' \
  '  anix.packages = with pkgs; [ git ];' \
  '}' > "$tmp_anix_pkgs_dir/anix.nix"

git -C "$tmp_anix_pkgs_dir" -c init.defaultBranch=main init >/dev/null

git -C "$tmp_anix_pkgs_dir" -c user.name=ANIX -c user.email=anix@localhost add -A

git -C "$tmp_anix_pkgs_dir" -c user.name=ANIX -c user.email=anix@localhost commit -m "initial" >/dev/null

printf '%s\n' \
  '#!/usr/bin/env bash' \
  'set -euo pipefail' \
  'target=""' \
  'while [[ $# -gt 0 ]]; do' \
  '  case "$1" in --flake) shift; target="${1%%#*}" ;; esac' \
  '  shift || true' \
  'done' \
  'grep -Eq "^[[:space:]]*\\{[[:space:]]*pkgs,[[:space:]]*\\.\\.\\.[[:space:]]*\\}:" "$target/anix.nix"' > "$tmp_anix_pkgs_bin/nixos-rebuild"

chmod +x "$tmp_anix_pkgs_bin/nixos-rebuild"

if PATH="$tmp_anix_pkgs_bin:$PATH" \
  ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_pkgs_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply >/dev/null 2>&1; then
  pass "runtime: anix repairs pkgs module argument before apply"
else
  fail "runtime: anix repairs pkgs module argument before apply"
fi

anix_profiles_output="$(
  PATH="$tmp_anix_bin:$PATH" \
    ANIX_NO_SUDO=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh profiles 2>&1
)"

if PATH="$tmp_anix_bin:$PATH" \
  ANIX_NO_SUDO=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh status >/dev/null \
  && printf '%s' "$anix_profiles_output" | grep -q "gaming"; then
  pass "runtime: anix status and profiles"
else
  fail "runtime: anix status and profiles"
fi

if PATH="$tmp_anix_bin:$PATH" \
  ANIX_REBUILD_LOG="$tmp_anix_log" \
  ANIX_NO_SUDO=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh test nix gaming >/dev/null \
  && grep -q "test --flake ${tmp_anix_switch_dir}#gaming" "$tmp_anix_log"; then
  pass "runtime: anix test activation"
else
  fail "runtime: anix test activation"
fi

if PATH="$tmp_anix_bin:$PATH" \
  ANIX_REBUILD_LOG="$tmp_anix_log" \
  ANIX_NO_SUDO=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh boot nix gaming >/dev/null \
  && grep -q "boot --flake ${tmp_anix_switch_dir}#gaming" "$tmp_anix_log"; then
  pass "runtime: anix boot activation"
else
  fail "runtime: anix boot activation"
fi

if PATH="$tmp_anix_bin:$PATH" \
  ANIX_REBUILD_LOG="$tmp_anix_log" \
  ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_switch_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh rollback nix --now >/dev/null \
  && grep -q "switch --rollback" "$tmp_anix_log"; then
  pass "runtime: anix generation rollback"
else
  fail "runtime: anix generation rollback"
fi

if [[ -n "$plan_tool_bin" ]]; then
export ABORA_PLAN_TOOL_BIN="$plan_tool_bin"
tmp_anix_plan_dir="$tmp_ok/anix-plan"
mkdir -p "$tmp_anix_plan_dir"

anix_plan_json='{"planVersion":1,"language":"test","operations":[{"op":"set","key":"hostname","value":"planhost"},{"op":"enable","feature":"bluetooth"},{"op":"enable","feature":"gaming"},{"op":"enable","feature":"gaming.steam"},{"op":"enable","feature":"gaming.big-picture"},{"op":"enable","feature":"gaming.controllers"},{"op":"enable","feature":"gaming.mangohud"},{"op":"enable","feature":"gaming.gamemode"},{"op":"enable","feature":"gaming.vulkan"},{"op":"enable","feature":"gaming.launchers"},{"op":"package.add","name":"firefox"}]}'
printf '%s' "$anix_plan_json" > "$tmp_anix_plan_dir/plan.json"
if ANIX_SYSTEM_CONFIG="$tmp_anix_plan_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh validate-plan "$tmp_anix_plan_dir/plan.json" >/dev/null; then
  pass "runtime: anix validate-plan accepts a well-formed plan"
else
  fail "runtime: anix validate-plan accepts a well-formed plan"
fi

anix_bad_plan_json='{"planVersion":1,"language":"test","operations":[{"op":"set","key":"not-a-real-key","value":"x"}]}'

printf '%s' "$anix_bad_plan_json" > "$tmp_anix_plan_dir/bad-plan.json"

if ANIX_SYSTEM_CONFIG="$tmp_anix_plan_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh validate-plan "$tmp_anix_plan_dir/bad-plan.json" >/dev/null 2>&1; then
  fail "runtime: anix validate-plan rejects an unknown set key"
else
  pass "runtime: anix validate-plan rejects an unknown set key"
fi

tmp_anix_apply_plan_dir="$tmp_ok/anix-apply-plan"

mkdir -p "$tmp_anix_apply_plan_dir"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_apply_plan_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply-plan "$tmp_anix_plan_dir/plan.json" --yes >/dev/null 2>&1; then
  :
fi

if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"planhost"' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.services\.bluetooth[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.steam[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.controllerSupport[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.vulkanTools[[:space:]]*=[[:space:]]*true' "$tmp_anix_apply_plan_dir/anix.nix" 2>/dev/null; then
  pass "runtime: anix apply-plan writes every operation as one transaction"
else
  fail "runtime: anix apply-plan writes every operation as one transaction"
fi

tmp_anix_gaming_deps_dir="$tmp_ok/anix-gaming-deps"

mkdir -p "$tmp_anix_gaming_deps_dir"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_gaming_deps_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh enable gaming.big-picture >/dev/null 2>&1 \
  && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.steam[[:space:]]*=[[:space:]]*true' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*true' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_gaming_deps_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh enable gaming.autostart >/dev/null 2>&1 \
  && grep -Eq 'anix\.gaming\.bigPictureAutostart[[:space:]]*=[[:space:]]*true' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_gaming_deps_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh enable gaming.gamescope >/dev/null 2>&1 \
  && grep -Eq 'anix\.gaming\.gamescopeSession[[:space:]]*=[[:space:]]*true' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_gaming_deps_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh disable gaming.steam >/dev/null 2>&1 \
  && grep -Eq 'anix\.gaming\.steam[[:space:]]*=[[:space:]]*false' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*false' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureAutostart[[:space:]]*=[[:space:]]*false' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.gamescopeSession[[:space:]]*=[[:space:]]*false' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.controllerSupport[[:space:]]*=[[:space:]]*false' "$tmp_anix_gaming_deps_dir/anix.nix" 2>/dev/null; then
  pass "runtime: anix gaming toggles enable and disable required parent options"
else
  fail "runtime: anix gaming toggles enable and disable required parent options"
fi

tmp_anix_native_dir="$tmp_ok/anix-native-plan"

mkdir -p "$tmp_anix_native_dir"

printf '%s\n' \
  'set hostname nativehost' \
  'enable bluetooth' \
  'package add git' > "$tmp_anix_native_dir/plan.anix"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_native_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh run "$tmp_anix_native_dir/plan.anix" --yes >/dev/null 2>&1; then
  :
fi

if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"nativehost"' "$tmp_anix_native_dir/anix.nix" 2>/dev/null \
  && grep -q "git" "$tmp_anix_native_dir/anix.nix" 2>/dev/null; then
  pass "runtime: anix run applies a .anix Native file as one plan"
else
  fail "runtime: anix run applies a .anix Native file as one plan"
fi

# `anix run <file> --language` with no value after --language must print the
# usage message, not crash silently: the old `shift 2` failed under `set -e`
# when only one positional remained, exiting with no output at all.
anix_run_missing_lang_value_out="$(
  ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$tmp_anix_native_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh run "$tmp_anix_native_dir/plan.anix" --language 2>&1 || true
)"

if printf '%s' "$anix_run_missing_lang_value_out" | grep -q "Usage: anix run <file>"; then
  pass "runtime: anix run with a valueless --language shows usage instead of crashing silently"
else
  fail "runtime: anix run with a valueless --language shows usage instead of crashing silently"
fi

tmp_anix_diff_plan_dir="$tmp_ok/anix-diff-plan"

mkdir -p "$tmp_anix_diff_plan_dir"

anix_diff_plan_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_diff_plan_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh diff-plan "$tmp_anix_plan_dir/plan.json" 2>&1
)"

if printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*set hostname" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*enable bluetooth" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*enable gaming.steam" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*enable gaming.big-picture" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "also ADD enable gaming.enable" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*enable gaming.controllers" \
  && printf '%s' "$anix_diff_plan_output" | grep -q "ADD.*enable gaming.launchers"; then
  pass "runtime: anix diff-plan labels new settings as ADD"
else
  fail "runtime: anix diff-plan labels new settings as ADD"
fi

# Regression check: enable/disable ops must compare against the real current
# boolean in anix.nix, not report ADD/REMOVE unconditionally regardless of
# state (a real bug caught by hand-testing — read_anix_bool_option originally
# used '|' as its sed delimiter while also using '|' for alternation in the
# pattern, which silently broke the read and made every feature look unset).
if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_diff_plan_dir" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply-plan "$tmp_anix_plan_dir/plan.json" --yes >/dev/null 2>&1; then
  :
fi

anix_diff_plan_same_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_diff_plan_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh diff-plan "$tmp_anix_plan_dir/plan.json" 2>&1
)"

if printf '%s' "$anix_diff_plan_same_output" | grep -q "SAME.*set hostname" \
  && printf '%s' "$anix_diff_plan_same_output" | grep -q "SAME.*enable bluetooth" \
  && printf '%s' "$anix_diff_plan_same_output" | grep -q "SAME.*enable gaming.big-picture"; then
  pass "runtime: anix diff-plan labels already-applied settings as SAME"
else
  fail "runtime: anix diff-plan labels already-applied settings as SAME"
fi

printf 'disable bluetooth\n' > "$tmp_anix_diff_plan_dir/disable.anix"

anix_diff_plan_change_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_diff_plan_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh diff-plan "$tmp_anix_diff_plan_dir/disable.anix" 2>&1
)"

if printf '%s' "$anix_diff_plan_change_output" | grep -q "CHANGE.*disable bluetooth"; then
  pass "runtime: anix diff-plan labels a real flip as CHANGE"
else
  fail "runtime: anix diff-plan labels a real flip as CHANGE"
fi

tmp_anix_diff_deps_dir="$tmp_ok/anix-diff-deps"

mkdir -p "$tmp_anix_diff_deps_dir"

cat > "$tmp_anix_diff_deps_dir/anix.nix" <<'EOF'
{ pkgs, ... }:
{
  anix.gaming.enable = true;
  anix.gaming.steam = true;
  anix.gaming.bigPictureShortcut = true;
  anix.gaming.bigPictureAutostart = true;
  anix.gaming.gamescopeSession = true;
  anix.gaming.controllerSupport = true;
}
EOF

printf '%s\n' 'disable gaming.steam' > "$tmp_anix_diff_deps_dir/disable-steam.anix"

anix_diff_deps_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_diff_deps_dir" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh diff-plan "$tmp_anix_diff_deps_dir/disable-steam.anix" 2>&1
)"

if printf '%s' "$anix_diff_deps_output" | grep -q "CHANGE.*disable gaming.steam" \
  && printf '%s' "$anix_diff_deps_output" | grep -q "also CHANGE disable gaming.bigPictureShortcut" \
  && printf '%s' "$anix_diff_deps_output" | grep -q "also CHANGE disable gaming.bigPictureAutostart" \
  && printf '%s' "$anix_diff_deps_output" | grep -q "also CHANGE disable gaming.gamescopeSession" \
  && printf '%s' "$anix_diff_deps_output" | grep -q "also CHANGE disable gaming.controllerSupport"; then
  pass "runtime: anix diff-plan previews implied gaming dependency changes"
else
  fail "runtime: anix diff-plan previews implied gaming dependency changes"
fi

unset ABORA_PLAN_TOOL_BIN

else

  pass "runtime: anix plan-JSON tests skipped (cargo unavailable)"

fi

tmp_anix_lang_dir="$tmp_ok/anix-language"

tmp_anix_lang_adapters="$tmp_ok/anix-language-adapters"

mkdir -p "$tmp_anix_lang_dir" "$tmp_anix_lang_adapters"

printf '%s\n' \
  '{' \
  '  "id": "stub",' \
  '  "name": "Stub",' \
  '  "extensions": [".stub"],' \
  '  "command": ["cat"],' \
  '  "planVersion": 1' \
  '}' > "$tmp_anix_lang_adapters/stub.json"

anix_language_list_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_lang_dir" \
    ANIX_SYSTEM_LANGUAGE_DIR="$tmp_anix_lang_adapters" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh language list 2>&1
)"

if printf '%s' "$anix_language_list_output" | grep -q "Stub"; then
  pass "runtime: anix language list shows an installed adapter manifest"
else
  fail "runtime: anix language list shows an installed adapter manifest"
fi

if ANIX_SYSTEM_CONFIG="$tmp_anix_lang_dir" \
  ANIX_SYSTEM_LANGUAGE_DIR="$tmp_anix_lang_adapters" \
  ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
  ANIX_NO_SUDO=1 \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh language use stub >/dev/null 2>&1 \
  && grep -q "language=stub" "$tmp_anix_lang_dir/.anix/config" 2>/dev/null; then
  pass "runtime: anix language use persists the default frontend"
else
  fail "runtime: anix language use persists the default frontend"
fi

tmp_installed_anix_lang="$tmp_ok/installed-anix-languages"

mkdir -p "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages" \
         "$tmp_installed_anix_lang/etc/anix"

# Abora ships no adapter manifests (ModuCPP and MAKO were removed in 4.2): copy whatever the directory holds.
find assets/anix-languages -name '*.json' -exec cp {} "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages/" \;

ln -s "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages" \
      "$tmp_installed_anix_lang/etc/anix/languages"

installed_anix_language_list_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_installed_anix_lang/etc/nixos" \
    ANIX_SYSTEM_LANGUAGE_DIR="$tmp_installed_anix_lang/etc/anix/languages" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh language list 2>&1
)"

if ! printf '%s' "$installed_anix_language_list_output" | grep -q "MAKO" \
  && ! printf '%s' "$installed_anix_language_list_output" | grep -q "ModuCPP" \
  && printf '%s' "$installed_anix_language_list_output" | grep -q "ANIX Native" \
  && grep -q 'builtins.pathExists ./anix-languages' nix/modules/installed-base.nix \
  && grep -q '"anix/languages".source = anixLanguagesDir' nix/modules/installed-base.nix; then
  pass "runtime: installed systems expose ANIX Native and no removed adapters"
else
  fail "runtime: installed systems expose ANIX Native and no removed adapters"
fi

# ── ANIX v2 end-to-end: real example files through real adapters ───────────
# Each example is run through the actual `anix run`, with the real adapter
# manifests in assets/anix-languages, against an isolated config dir. This
# exercises the whole path (language resolution -> plan validation ->
# transactional write), not just the plan
# engine in isolation like the tests above. Skips per-frontend when the
# frontend's own tool isn't installed, matching the existing `command -v
# nix` skip pattern, rather than failing the whole suite on a missing dev
# tool that isn't part of this repo.


anix_e2e_run() {
  local example="$1" config_dir="$2"
  ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$config_dir" \
    ANIX_SYSTEM_LANGUAGE_DIR="$repo_dir/assets/anix-languages" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh run "$example" --yes >/dev/null 2>&1
}

if [[ -n "$plan_tool_bin" ]]; then
export ABORA_PLAN_TOOL_BIN="$plan_tool_bin"
tmp_anix_e2e_anix="$tmp_ok/anix-e2e-anix"
mkdir -p "$tmp_anix_e2e_anix"
anix_e2e_run "examples/anix-v2/simple.anix" "$tmp_anix_e2e_anix" || true
if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest"' "$tmp_anix_e2e_anix/anix.nix" 2>/dev/null; then
  pass "runtime: e2e .anix simple example applies through anix run"
else
  fail "runtime: e2e .anix simple example applies through anix run"
fi

# do_set only bans '"', '\', and '${' for timezone/keyboard.xkb/gc.days/
# gc.dates -- a systemd OnCalendar-style gc.dates value like "Sun 03:00:00"
# is legal there and via a JSON Plan's "value" field, but
# NativePlanBuilder's `set` used to require exactly 3 whitespace-split
# tokens, silently truncating/rejecting any value containing a space.
tmp_anix_e2e_spaced_value="$tmp_ok/anix-e2e-spaced-value"

mkdir -p "$tmp_anix_e2e_spaced_value"

printf 'set gc.dates Sun 03:00:00\n' > "$tmp_anix_e2e_spaced_value/plan.anix"

anix_e2e_run "$tmp_anix_e2e_spaced_value/plan.anix" "$tmp_anix_e2e_spaced_value" || true

if grep -Eq 'anix\.garbageCollect\.dates[[:space:]]*=[[:space:]]*"Sun 03:00:00"' "$tmp_anix_e2e_spaced_value/anix.nix" 2>/dev/null; then
  pass "runtime: native .anix 'set' preserves a space-containing value"
else
  fail "runtime: native .anix 'set' preserves a space-containing value"
fi

tmp_anix_e2e_anix_ws="$tmp_ok/anix-e2e-anix-workstation"

mkdir -p "$tmp_anix_e2e_anix_ws"

anix_e2e_run "examples/anix-v2/workstation.anix" "$tmp_anix_e2e_anix_ws" || true

if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest-workstation"' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.services\.bluetooth[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -q "firefox" "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -q "git" "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null; then
  pass "runtime: e2e .anix workstation example applies through anix run"
else
  fail "runtime: e2e .anix workstation example applies through anix run"
fi

# ANIX YAML (experimental) must produce the same anix.nix as the .anix workstation example.
tmp_anix_e2e_yaml_ws="$tmp_ok/anix-e2e-yaml-workstation"
mkdir -p "$tmp_anix_e2e_yaml_ws"
anix_e2e_run "examples/anix-v2/workstation.yaml" "$tmp_anix_e2e_yaml_ws" || true
if [[ -f "$tmp_anix_e2e_yaml_ws/anix.nix" ]] && diff -q "$tmp_anix_e2e_anix_ws/anix.nix" "$tmp_anix_e2e_yaml_ws/anix.nix" >/dev/null; then
  pass "runtime: e2e ANIX YAML workstation example matches the .anix one"
else
  fail "runtime: e2e ANIX YAML workstation example matches the .anix one"
fi

# `set kernel` writes the Gaming Kernel choice plus the gaming layer it needs; enable/disable are shortcuts.
tmp_anix_kernel="$tmp_ok/anix-kernel"
mkdir -p "$tmp_anix_kernel"
printf 'set:\n  kernel: cachyos\n' > "$tmp_anix_kernel/plan.yaml"
anix_e2e_run "$tmp_anix_kernel/plan.yaml" "$tmp_anix_kernel" || true
if grep -Eq 'anix\.gaming\.kernel[[:space:]]*=[[:space:]]*"cachyos";' "$tmp_anix_kernel/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true;' "$tmp_anix_kernel/anix.nix" 2>/dev/null; then
  pass "runtime: set kernel cachyos writes anix.gaming.kernel and turns on gaming"
else
  fail "runtime: set kernel cachyos writes anix.gaming.kernel and turns on gaming"
fi
printf 'disable gaming.kernel\n' > "$tmp_anix_kernel/off.anix"
anix_e2e_run "$tmp_anix_kernel/off.anix" "$tmp_anix_kernel" || true
if grep -Eq 'anix\.gaming\.kernel[[:space:]]*=[[:space:]]*"default";' "$tmp_anix_kernel/anix.nix" 2>/dev/null; then
  pass "runtime: disable gaming.kernel switches back to the default kernel"
else
  fail "runtime: disable gaming.kernel switches back to the default kernel"
fi
printf 'set kernel linux-zen\n' > "$tmp_anix_kernel/bad.anix"
if ! anix_e2e_run "$tmp_anix_kernel/bad.anix" "$tmp_anix_kernel" \
  && grep -Eq 'anix\.gaming\.kernel[[:space:]]*=[[:space:]]*"default";' "$tmp_anix_kernel/anix.nix"; then
  pass "runtime: set kernel refuses values other than default and cachyos"
else
  fail "runtime: set kernel refuses values other than default and cachyos"
fi

unset ABORA_PLAN_TOOL_BIN

else

  pass "runtime: anix plan-JSON tests skipped (cargo unavailable)"

fi

tmp_anix_lang_dir="$tmp_ok/anix-language"

tmp_anix_lang_adapters="$tmp_ok/anix-language-adapters"

mkdir -p "$tmp_anix_lang_dir" "$tmp_anix_lang_adapters"

printf '%s\n' \
  '{' \
  '  "id": "stub",' \
  '  "name": "Stub",' \
  '  "extensions": [".stub"],' \
  '  "command": ["cat"],' \
  '  "planVersion": 1' \
  '}' > "$tmp_anix_lang_adapters/stub.json"

anix_language_list_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_anix_lang_dir" \
    ANIX_SYSTEM_LANGUAGE_DIR="$tmp_anix_lang_adapters" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh language list 2>&1
)"

if printf '%s' "$anix_language_list_output" | grep -q "Stub"; then
  pass "runtime: anix language list shows an installed adapter manifest"
else
  fail "runtime: anix language list shows an installed adapter manifest"
fi

if ANIX_SYSTEM_CONFIG="$tmp_anix_lang_dir" \
  ANIX_SYSTEM_LANGUAGE_DIR="$tmp_anix_lang_adapters" \
  ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
  ANIX_NO_SUDO=1 \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh language use stub >/dev/null 2>&1 \
  && grep -q "language=stub" "$tmp_anix_lang_dir/.anix/config" 2>/dev/null; then
  pass "runtime: anix language use persists the default frontend"
else
  fail "runtime: anix language use persists the default frontend"
fi

tmp_installed_anix_lang="$tmp_ok/installed-anix-languages"

mkdir -p "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages" \
         "$tmp_installed_anix_lang/etc/anix"

# Abora ships no adapter manifests (ModuCPP and MAKO were removed in 4.2): copy whatever the directory holds.
find assets/anix-languages -name '*.json' -exec cp {} "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages/" \;

ln -s "$tmp_installed_anix_lang/etc/nixos/abora/anix-languages" \
      "$tmp_installed_anix_lang/etc/anix/languages"

installed_anix_language_list_output="$(
  ANIX_SYSTEM_CONFIG="$tmp_installed_anix_lang/etc/nixos" \
    ANIX_SYSTEM_LANGUAGE_DIR="$tmp_installed_anix_lang/etc/anix/languages" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh language list 2>&1
)"

if ! printf '%s' "$installed_anix_language_list_output" | grep -q "MAKO" \
  && ! printf '%s' "$installed_anix_language_list_output" | grep -q "ModuCPP" \
  && printf '%s' "$installed_anix_language_list_output" | grep -q "ANIX Native" \
  && grep -q 'builtins.pathExists ./anix-languages' nix/modules/installed-base.nix \
  && grep -q '"anix/languages".source = anixLanguagesDir' nix/modules/installed-base.nix; then
  pass "runtime: installed systems expose ANIX Native and no removed adapters"
else
  fail "runtime: installed systems expose ANIX Native and no removed adapters"
fi

# ── ANIX v2 end-to-end: real example files through real adapters ───────────
# Each example is run through the actual `anix run`, with the real adapter
# manifests in assets/anix-languages, against an isolated config dir. This
# exercises the whole path (language resolution -> plan validation ->
# transactional write), not just the plan
# engine in isolation like the tests above. Skips per-frontend when the
# frontend's own tool isn't installed, matching the existing `command -v
# nix` skip pattern, rather than failing the whole suite on a missing dev
# tool that isn't part of this repo.


anix_e2e_run() {
  local example="$1" config_dir="$2"
  ANIX_NO_SUDO=1 \
    ANIX_ASSUME_YES=1 \
    ANIX_SYSTEM_CONFIG="$config_dir" \
    ANIX_SYSTEM_LANGUAGE_DIR="$repo_dir/assets/anix-languages" \
    ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
    ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
    scripts/anix.sh run "$example" --yes >/dev/null 2>&1
}

if [[ -n "$plan_tool_bin" ]]; then
export ABORA_PLAN_TOOL_BIN="$plan_tool_bin"
tmp_anix_e2e_anix="$tmp_ok/anix-e2e-anix"
mkdir -p "$tmp_anix_e2e_anix"
anix_e2e_run "examples/anix-v2/simple.anix" "$tmp_anix_e2e_anix" || true
if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest"' "$tmp_anix_e2e_anix/anix.nix" 2>/dev/null; then
  pass "runtime: e2e .anix simple example applies through anix run"
else
  fail "runtime: e2e .anix simple example applies through anix run"
fi

# do_set only bans '"', '\', and '${' for timezone/keyboard.xkb/gc.days/
# gc.dates -- a systemd OnCalendar-style gc.dates value like "Sun 03:00:00"
# is legal there and via a JSON Plan's "value" field, but
# NativePlanBuilder's `set` used to require exactly 3 whitespace-split
# tokens, silently truncating/rejecting any value containing a space.
tmp_anix_e2e_spaced_value="$tmp_ok/anix-e2e-spaced-value"

mkdir -p "$tmp_anix_e2e_spaced_value"

printf 'set gc.dates Sun 03:00:00\n' > "$tmp_anix_e2e_spaced_value/plan.anix"

anix_e2e_run "$tmp_anix_e2e_spaced_value/plan.anix" "$tmp_anix_e2e_spaced_value" || true

if grep -Eq 'anix\.garbageCollect\.dates[[:space:]]*=[[:space:]]*"Sun 03:00:00"' "$tmp_anix_e2e_spaced_value/anix.nix" 2>/dev/null; then
  pass "runtime: native .anix 'set' preserves a space-containing value"
else
  fail "runtime: native .anix 'set' preserves a space-containing value"
fi

tmp_anix_e2e_anix_ws="$tmp_ok/anix-e2e-anix-workstation"

mkdir -p "$tmp_anix_e2e_anix_ws"

anix_e2e_run "examples/anix-v2/workstation.anix" "$tmp_anix_e2e_anix_ws" || true

if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest-workstation"' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.services\.bluetooth[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -q "firefox" "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null \
  && grep -q "git" "$tmp_anix_e2e_anix_ws/anix.nix" 2>/dev/null; then
  pass "runtime: e2e .anix workstation example applies through anix run"
else
  fail "runtime: e2e .anix workstation example applies through anix run"
fi

if command -v moducpp-anix >/dev/null 2>&1; then
  tmp_anix_e2e_moducpp="$tmp_ok/anix-e2e-moducpp"
  mkdir -p "$tmp_anix_e2e_moducpp"
  anix_e2e_run "examples/anix-v2/simple.moducpp" "$tmp_anix_e2e_moducpp" || true
  if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest"' "$tmp_anix_e2e_moducpp/anix.nix" 2>/dev/null; then
    pass "runtime: e2e .moducpp simple example applies through anix run"
  else
    fail "runtime: e2e .moducpp simple example applies through anix run"
  fi

  tmp_anix_e2e_moducpp_ws="$tmp_ok/anix-e2e-moducpp-workstation"
  mkdir -p "$tmp_anix_e2e_moducpp_ws"
  anix_e2e_run "examples/anix-v2/workstation.moducpp" "$tmp_anix_e2e_moducpp_ws" || true
  if grep -Eq 'anix\.hostname[[:space:]]*=[[:space:]]*"everest-workstation"' "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null \
    && grep -Eq 'anix\.services\.bluetooth[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null \
    && grep -Eq 'anix\.gaming\.enable[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null \
    && grep -Eq 'anix\.gaming\.bigPictureShortcut[[:space:]]*=[[:space:]]*true' "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null \
    && grep -q "firefox" "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null \
    && grep -q "git" "$tmp_anix_e2e_moducpp_ws/anix.nix" 2>/dev/null; then
    pass "runtime: e2e .moducpp workstation example applies through anix run"
  else
    fail "runtime: e2e .moducpp workstation example applies through anix run"
  fi
else
  pass "moducpp-anix unavailable (ModuCPP e2e tests skipped)"
fi

unset ABORA_PLAN_TOOL_BIN

else

  pass "runtime: anix e2e run tests skipped (cargo unavailable)"

fi

# ── ANIX v2 failure paths: invalid input must never mutate state ───────────


if [[ -n "$plan_tool_bin" ]]; then
export ABORA_PLAN_TOOL_BIN="$plan_tool_bin"
tmp_anix_fail_bad_plan="$tmp_ok/anix-fail-bad-plan"
mkdir -p "$tmp_anix_fail_bad_plan"
printf '%s' '{"planVersion":1,"language":"test","operations":[{"op":"set","key":"totally-not-a-key","value":"x"}]}' \
  > "$tmp_anix_fail_bad_plan/bad.json"
if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_fail_bad_plan" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply-plan "$tmp_anix_fail_bad_plan/bad.json" --yes >/dev/null 2>&1; then
  fail "runtime: apply-plan rejects an invalid plan without writing anix.nix"
elif [[ -f "$tmp_anix_fail_bad_plan/anix.nix" ]]; then
  fail "runtime: apply-plan rejects an invalid plan without writing anix.nix"
else
  pass "runtime: apply-plan rejects an invalid plan without writing anix.nix"
fi

tmp_anix_fail_malformed_json="$tmp_ok/anix-fail-malformed-json"

mkdir -p "$tmp_anix_fail_malformed_json"

printf '{ this is not json' > "$tmp_anix_fail_malformed_json/malformed.json"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_fail_malformed_json" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh apply-plan "$tmp_anix_fail_malformed_json/malformed.json" --yes >/dev/null 2>&1; then
  fail "runtime: apply-plan rejects malformed JSON without writing anix.nix"
elif [[ -f "$tmp_anix_fail_malformed_json/anix.nix" ]]; then
  fail "runtime: apply-plan rejects malformed JSON without writing anix.nix"
else
  pass "runtime: apply-plan rejects malformed JSON without writing anix.nix"
fi

tmp_anix_fail_unknown_adapter="$tmp_ok/anix-fail-unknown-adapter"

mkdir -p "$tmp_anix_fail_unknown_adapter"

printf 'not real source content\n' > "$tmp_anix_fail_unknown_adapter/script.nosuchlang"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_fail_unknown_adapter" \
  ANIX_SYSTEM_LANGUAGE_DIR="$tmp_empty/no-system-languages" \
  ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh run "$tmp_anix_fail_unknown_adapter/script.nosuchlang" --yes >/dev/null 2>&1; then
  fail "runtime: run rejects an unresolvable language without writing anix.nix"
elif [[ -f "$tmp_anix_fail_unknown_adapter/anix.nix" ]]; then
  fail "runtime: run rejects an unresolvable language without writing anix.nix"
else
  pass "runtime: run rejects an unresolvable language without writing anix.nix"
fi

tmp_anix_fail_adapter_error="$tmp_ok/anix-fail-adapter-error"

tmp_anix_fail_adapter_dir="$tmp_ok/anix-fail-adapter-manifests"

mkdir -p "$tmp_anix_fail_adapter_error" "$tmp_anix_fail_adapter_dir"

printf '%s\n' \
  '{' \
  '  "id": "always-fails",' \
  '  "name": "Always Fails",' \
  '  "extensions": [".fails"],' \
  '  "command": ["false"],' \
  '  "planVersion": 1' \
  '}' > "$tmp_anix_fail_adapter_dir/always-fails.json"

printf 'anything\n' > "$tmp_anix_fail_adapter_error/script.fails"

if ANIX_NO_SUDO=1 \
  ANIX_ASSUME_YES=1 \
  ANIX_SYSTEM_CONFIG="$tmp_anix_fail_adapter_error" \
  ANIX_SYSTEM_LANGUAGE_DIR="$tmp_anix_fail_adapter_dir" \
  ANIX_USER_LANGUAGE_DIR="$tmp_empty/no-user-languages" \
  ABORA_UI_LIB="$tmp_empty/missing-ui.sh" \
  scripts/anix.sh run "$tmp_anix_fail_adapter_error/script.fails" --yes >/dev/null 2>&1; then
  fail "runtime: run surfaces an adapter's own failure without writing anix.nix"
elif [[ -f "$tmp_anix_fail_adapter_error/anix.nix" ]]; then
  fail "runtime: run surfaces an adapter's own failure without writing anix.nix"
else
  pass "runtime: run surfaces an adapter's own failure without writing anix.nix"
fi

unset ABORA_PLAN_TOOL_BIN

else

  pass "runtime: anix plan failure-path tests skipped (cargo unavailable)"

fi

# Regression test: anix.sh's "ANIX Control Center" terminal menus had the
# same bug, but worse -- do_set/do_toggle/do_switch/do_rollback/do_save/
# do_tool_config/do_package/do_doctor/do_apply all call `exit`
# (not `return`) on failure, so even a subshell-less `|| true` at the call
# site couldn't have caught it; each call needed wrapping in its own `(
# ... )` subshell so the exit only ends that subshell. Reproduced directly:
# typing a hostname containing a space into "Settings > Hostname" killed
# the entire `anix --gui` session before it ever returned to the settings
# menu or the control center. Runs the real terminal UI end-to-end (no
# DISPLAY, so it goes to do_gui_terminal) against a sandboxed
# ANIX_SYSTEM_CONFIG, entering Settings (2) -> Hostname (2) -> an invalid
# value, and checks the control center/settings banners rendered more than
# once and the whole process exited cleanly.
tmp_anix_menu_cfg="$(mktemp -d)"

printf '{ ... }: { imports = [ ./anix.nix ]; }\n' > "$tmp_anix_menu_cfg/configuration.nix"

set +e

_anix_menu_out="$(
  printf '2\n2\nbad hostname\nq\n0\nq\n' | \
    DISPLAY= WAYLAND_DISPLAY= \
    ANIX_SYSTEM_CONFIG="$tmp_anix_menu_cfg" ANIX_NO_SUDO=1 ANIX_ASSUME_YES=1 \
    ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/anix.sh --gui 2>&1
)"

_anix_menu_status=$?

set -e

rm -rf "$tmp_anix_menu_cfg"

_anix_menu_renders="$(grep -c 'ANIX Control Center\|ANIX Settings' <<<"$_anix_menu_out")"

if [[ "$_anix_menu_status" -eq 0 && "$_anix_menu_renders" -ge 3 ]] \
  && grep -q '( do_toggle "\$wanted" "\$feature" ) || true' scripts/anix.sh \
  && grep -q '( do_switch nix "\$profile" ) || true' scripts/anix.sh \
  && grep -q '( do_rollback ) || true' scripts/anix.sh \
  && grep -q '( do_save "\${message:-anix: local config snapshot}" ) || true' scripts/anix.sh \
  && grep -q '( do_tool_config show ) || true' scripts/anix.sh \
  && grep -q '( do_package install "\$pkg" ) || true' scripts/anix.sh \
  && grep -q '( do_package add "\$pkg" ) || true' scripts/anix.sh \
  && grep -q '( do_doctor ) || true' scripts/anix.sh \
  && grep -q '( do_apply ) || true' scripts/anix.sh; then
  pass "runtime: ANIX terminal menus survive a failing action and return to the menu"
else
  fail "runtime: ANIX terminal menus survive a failing action and return to the menu"
  printf '              exit status: %s, menu renders: %s (need 0 and >=3)\n' \
    "$_anix_menu_status" "$_anix_menu_renders"
fi

# Regression test: anix.power.thermald defaulted to true in both the
# nixosOption (nix/modules/anix.nix) and the anix.nix template render_template()
# writes on `anix init`/`anix quickstart` -- but thermald is Intel's
# laptop-specific thermal daemon, and it exits nonzero on non-mobile
# hardware instead of no-op'ing. Since `nixos-rebuild switch` treats any
# failed unit as a hard activation error, every desktop-class Abora
# install had a perpetually-failing thermald.service, and every
# nixos-rebuild -- including `abora update`'s -- failed because of it.
# Reproduced on real desktop hardware: thermald logged "Non mobile ...
# THD engine" errors and the whole update aborted. Checks both defaults
# are false now: the nixosOption's static default, and a real render_template()
# run (not a copy of it).
if sed -n '/thermald = lib.mkOption {/,/description = "Enable thermald when available.";/p' nix/modules/anix.nix \
  | grep -q 'default = false;'; then
  pass "runtime: anix.power.thermald nixosOption defaults to false"
else
  fail "runtime: anix.power.thermald nixosOption defaults to false"
fi

tmp_thermald_render="$(mktemp -d)"

ANIX_SYSTEM_CONFIG="$tmp_thermald_render" ANIX_NO_SUDO=1 ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" \
  bash scripts/anix.sh init >/dev/null 2>&1 || true

if grep -qx '  anix.power.thermald = false;' "$tmp_thermald_render/anix.nix" 2>/dev/null; then
  pass "runtime: anix init's generated anix.nix defaults power.thermald to false"
else
  fail "runtime: anix init's generated anix.nix defaults power.thermald to false"
fi

rm -rf "$tmp_thermald_render"

# anix package install/uninstall/try (4.2, replacing TinyPM): a fake nix
# records every call and keeps a one-line-per-package "profile", so these
# check the real commands ANIX hands to nix, not just what it prints.
tmp_pkg_cfg="$(mktemp -d)"
tmp_pkg_bin="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_pkg_cfg" "$tmp_pkg_bin")
printf '{}\n' > "$tmp_pkg_cfg/flake.lock"
printf '{ ... }:\n{\n  anix.allowUnfree = true;\n  anix.packages = with pkgs; [ git ];\n}\n' > "$tmp_pkg_cfg/anix.nix"
cat > "$tmp_pkg_bin/nix" <<'FAKENIX'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_NIX_LOG"
profile="$FAKE_NIX_PROFILE"
touch "$profile"
case "$1 $2" in
  "profile add") exit 0 ;;
  "profile install")
    for a in "$@"; do
      [[ "$a" == nixpkgs#* ]] && printf '%s\n' "${a#nixpkgs#}" >> "$profile"
      [[ "$a" == github:* ]] && { r="${a#github:}"; r="${r%%#*}"; printf '%s\n' "$(echo "$r" | cut -d/ -f2)" >> "$profile"; }
    done
    [[ "$*" == *nixpkgs#nosuchpkg* ]] && { echo "error: flake 'flake:nixpkgs' does not provide attribute 'nosuchpkg'" >&2; exit 1; }
    exit 0 ;;
  "profile remove") grep -vFx -- "$3" "$profile" > "$profile.new" || true; mv "$profile.new" "$profile"; exit 0 ;;
  "profile list")
    printf '{"version":3,"elements":{'; sep=""
    while read -r n; do printf '%s"%s":{}' "$sep" "$n"; sep=","; done < "$profile"
    printf '}}\n'; exit 0 ;;
esac
exit 0
FAKENIX
chmod +x "$tmp_pkg_bin/nix"
# `profile add --help` must fail so this fake looks like an older nix that
# only knows `profile install`.
sed -i 's/^  "profile add") exit 0 ;;/  "profile add") exit 1 ;;/' "$tmp_pkg_bin/nix"

pkg_env=(env ANIX_SYSTEM_CONFIG="$tmp_pkg_cfg" ANIX_NO_SUDO=1 ANIX_ASSUME_YES=1
  ANIX_NIX_BIN="$tmp_pkg_bin/nix" FAKE_NIX_LOG="$tmp_pkg_bin/log" FAKE_NIX_PROFILE="$tmp_pkg_bin/profile"
  PATH="$tmp_pkg_bin:$PATH" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh")

"${pkg_env[@]}" bash scripts/anix.sh package install htop >/dev/null 2>&1 || true
if grep -qx 'profile install --inputs-from '"$tmp_pkg_cfg"' --impure nixpkgs#htop' "$tmp_pkg_bin/log" \
  && grep -qx htop "$tmp_pkg_bin/profile" \
  && ! grep -q htop "$tmp_pkg_cfg/anix.nix"; then
  pass "runtime: anix package install uses the system's pinned nixpkgs and leaves anix.nix alone"
else
  fail "runtime: anix package install uses the system's pinned nixpkgs and leaves anix.nix alone"
  cat "$tmp_pkg_bin/log" 2>/dev/null | sed 's/^/              /'
fi

_pkg_list="$("${pkg_env[@]}" bash scripts/anix.sh package list 2>&1 || true)"
if grep -q 'git' <<<"$_pkg_list" && grep -q 'htop' <<<"$_pkg_list"; then
  pass "runtime: anix package list shows declared and installed packages"
else
  fail "runtime: anix package list shows declared and installed packages"
fi

_pkg_missing_rc=0
_pkg_missing="$("${pkg_env[@]}" bash scripts/anix.sh package install nosuchpkg 2>&1)" || _pkg_missing_rc=$?
if [[ "$_pkg_missing_rc" -ne 0 ]] && grep -q 'nixpkgs has no package by that name' <<<"$_pkg_missing"; then
  pass "runtime: anix package install explains a missing package"
else
  fail "runtime: anix package install explains a missing package"
fi

_pkg_bad_rc=0
"${pkg_env[@]}" bash scripts/anix.sh package install -- --impure >/dev/null 2>&1 || _pkg_bad_rc=$?
"${pkg_env[@]}" bash scripts/anix.sh package install '../x' >/dev/null 2>&1 || _pkg_bad_rc=$((_pkg_bad_rc + $?))
if [[ "$_pkg_bad_rc" -ne 0 ]] && ! grep -q -- 'nixpkgs#--impure\|nixpkgs#\.\./x' "$tmp_pkg_bin/log"; then
  pass "runtime: anix package install rejects option-like and path-like names"
else
  fail "runtime: anix package install rejects option-like and path-like names"
fi

# A program that lives in a GitHub flake installs as itself, not through nixpkgs; anything that isn't a plain
# flake ref (options, other schemes, path tricks) is refused before nix sees it.
"${pkg_env[@]}" bash scripts/anix.sh package install github:Some-Org/modularity-flake >/dev/null 2>&1 || true
_flake_bad=0
for bad in 'github:x/y --impure' 'file:///etc/passwd' 'github:../etc' 'path:/etc'; do
  "${pkg_env[@]}" bash scripts/anix.sh package install "$bad" >/dev/null 2>&1 && _flake_bad=1
done
if grep -qx 'profile install --inputs-from '"$tmp_pkg_cfg"' --impure github:Some-Org/modularity-flake' "$tmp_pkg_bin/log" \
  && grep -qx modularity-flake "$tmp_pkg_bin/profile" && [[ "$_flake_bad" -eq 0 ]] \
  && ! grep -qE 'file:|path:|--impure --impure|github:x/y' "$tmp_pkg_bin/log"; then
  pass "runtime: anix package install takes a GitHub flake and refuses anything that isn't a plain flake ref"
else
  fail "runtime: anix package install takes a GitHub flake and refuses anything that isn't a plain flake ref"
  sed 's/^/              /' "$tmp_pkg_bin/log"
fi

_pkg_un="$("${pkg_env[@]}" bash scripts/anix.sh package uninstall git 2>&1 || true)"
"${pkg_env[@]}" bash scripts/anix.sh package uninstall htop >/dev/null 2>&1 || true
if grep -q 'comes from anix.packages' <<<"$_pkg_un" \
  && grep -qx 'profile remove htop' "$tmp_pkg_bin/log" \
  && ! grep -qx htop "$tmp_pkg_bin/profile"; then
  pass "runtime: anix package uninstall removes one-off installs and points declared ones at anix.nix"
else
  fail "runtime: anix package uninstall removes one-off installs and points declared ones at anix.nix"
fi

"${pkg_env[@]}" bash scripts/anix.sh package keep ripgrep >/dev/null 2>&1 || true
if grep -Eq 'anix.packages = with pkgs; \[ git +ripgrep \];' "$tmp_pkg_cfg/anix.nix"; then
  pass "runtime: anix package keep declares the package in anix.nix"
else
  fail "runtime: anix package keep declares the package in anix.nix"
fi

_pkg_tinypm_rc=0
_pkg_tinypm="$("${pkg_env[@]}" bash scripts/anix.sh tinypm status 2>&1)" || _pkg_tinypm_rc=$?
if [[ "$_pkg_tinypm_rc" -ne 0 ]] && grep -q 'TinyPM was removed' <<<"$_pkg_tinypm" \
  && grep -q 'anix package install' <<<"$_pkg_tinypm"; then
  pass "runtime: anix tinypm says TinyPM is gone and where packages come from now"
else
  fail "runtime: anix tinypm says TinyPM is gone and where packages come from now"
fi

# anix nixos: which nixpkgs branch the generated flake follows. A fake nix
# records `flake update`; the config dir is a throwaway copy of an Abora flake.
tmp_nx="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_nx")
mkdir -p "$tmp_nx/cfg/abora" "$tmp_nx/bin"
cat > "$tmp_nx/flake.template" <<'FLAKE'
{
  description = "Abora installed system";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { nixpkgs, ... }: { };
}
FLAKE
printf 'nixos-26.05\n' > "$tmp_nx/stable"
cat > "$tmp_nx/bin/nix" <<'FAKENIX'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_NIX_LOG"
if [[ "$*" == *"flake update"* ]]; then
  [[ "${FAKE_NIX_FAIL_UPDATE:-}" == 1 ]] && { echo "error: unable to download" >&2; exit 1; }
  printf 'relocked %s\n' "$(sed -n 's|.*nixpkgs/\([^"]*\)".*|\1|p' "$ANIX_SYSTEM_CONFIG/flake.nix")" > "$ANIX_SYSTEM_CONFIG/flake.lock"
fi
exit 0
FAKENIX
chmod +x "$tmp_nx/bin/nix"
nx_env=(env ANIX_SYSTEM_CONFIG="$tmp_nx/cfg" ANIX_NO_SUDO=1 ANIX_ASSUME_YES=1 ANIX_NIXOS_STABLE_FILE="$tmp_nx/stable"
  ANIX_NIX_BIN="$tmp_nx/bin/nix" FAKE_NIX_LOG="$tmp_nx/log" PATH="$tmp_nx/bin:$PATH" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh")
nx_branch() { sed -n 's|.*nixpkgs/\([^"]*\)";.*|\1|p' "$tmp_nx/cfg/flake.nix"; }

cp "$tmp_nx/flake.template" "$tmp_nx/cfg/flake.nix"
_nx_status="$("${nx_env[@]}" bash scripts/anix.sh nixos 2>&1 || true)"
if grep -q 'unstable (rolling' <<<"$_nx_status" && grep -q 'nixos-26.05' <<<"$_nx_status"; then
  pass "runtime: anix nixos shows the release the system follows and what stable is"
else
  fail "runtime: anix nixos shows the release the system follows and what stable is"
fi

"${nx_env[@]}" bash scripts/anix.sh nixos stable >/dev/null 2>&1 || true
if [[ "$(nx_branch)" == nixos-26.05 ]] \
  && [[ "$(cat "$tmp_nx/cfg/abora/nixos-release")" == nixos-26.05 ]] \
  && grep -qx "flake update nixpkgs --flake $tmp_nx/cfg" <(sed 's/^--extra-experimental-features nix-command flakes //' "$tmp_nx/log") \
  && grep -q 'relocked nixos-26.05' "$tmp_nx/cfg/flake.lock" \
  && grep -q 'outputs = { nixpkgs' "$tmp_nx/cfg/flake.nix"; then
  pass "runtime: anix nixos stable edits the nixpkgs input, remembers it and relocks"
else
  fail "runtime: anix nixos stable edits the nixpkgs input, remembers it and relocks"
  cat "$tmp_nx/cfg/flake.nix" "$tmp_nx/log" 2>/dev/null | sed 's/^/              /'
fi

"${nx_env[@]}" bash scripts/anix.sh nixos unstable >/dev/null 2>&1 || true
if [[ "$(nx_branch)" == nixos-unstable ]] && [[ "$(cat "$tmp_nx/cfg/abora/nixos-release")" == nixos-unstable ]]; then
  pass "runtime: anix nixos unstable switches back"
else
  fail "runtime: anix nixos unstable switches back"
fi

: > "$tmp_nx/log"
cp "$tmp_nx/cfg/flake.nix" "$tmp_nx/before.nix"
printf 'nixos-unstable\n' > "$tmp_nx/cfg/abora/nixos-release"
printf 'original lock\n' > "$tmp_nx/cfg/flake.lock"
_nx_fail_rc=0
FAKE_NIX_FAIL_UPDATE=1 "${nx_env[@]}" bash scripts/anix.sh nixos stable >/dev/null 2>&1 || _nx_fail_rc=$?
if [[ "$_nx_fail_rc" -ne 0 ]] && cmp -s "$tmp_nx/cfg/flake.nix" "$tmp_nx/before.nix" \
  && [[ "$(cat "$tmp_nx/cfg/abora/nixos-release")" == nixos-unstable ]] \
  && [[ "$(cat "$tmp_nx/cfg/flake.lock")" == "original lock" ]]; then
  pass "runtime: anix nixos puts everything back when the new branch can't be resolved"
else
  fail "runtime: anix nixos puts everything back when the new branch can't be resolved"
fi

printf '{\n  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";\n  outputs = _: { };\n}\n' > "$tmp_nx/cfg/flake.nix"
cp "$tmp_nx/cfg/flake.nix" "$tmp_nx/hand.nix"
_nx_hand_rc=0
_nx_hand="$("${nx_env[@]}" bash scripts/anix.sh nixos stable 2>&1)" || _nx_hand_rc=$?
if [[ "$_nx_hand_rc" -ne 0 ]] && grep -q "wasn't written by Abora" <<<"$_nx_hand" && cmp -s "$tmp_nx/cfg/flake.nix" "$tmp_nx/hand.nix"; then
  pass "runtime: anix nixos leaves a hand-written flake.nix alone"
else
  fail "runtime: anix nixos leaves a hand-written flake.nix alone"
fi

testlib_finish
