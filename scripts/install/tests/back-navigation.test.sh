#!/usr/bin/env bash
# Tests the release installer's Back button (offer_back/menu/step_back and the
# step runner run_release_steps in abora-installer.sh). Before it, a wrong pick
# in the release flow could only be undone by rebooting the live ISO.
set -euo pipefail
# shellcheck source=../../release/bash-testlib.sh
source "$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../release" && pwd)/bash-testlib.sh"

installer="$repo_dir/scripts/install/abora-installer.sh"
eval "$(sed -n '/^MENU_RESULT=0$/,/^STEP_OFFERED=0$/p' "$installer")"
eval "$(grep -E '^RELEASE_BACK_(TARGETS|STOPS)=' "$installer")"
for fn in offer_back step_back menu run_release_steps release_source_branch release_style release_labs release_flake_flow release_review; do
  body="$(sed -n "/^${fn}()[[:space:]]*{/,/^}/p" "$installer")"
  if [[ -z "$body" ]]; then
    fail "runtime: installer defines ${fn}"
    testlib_finish
  fi
  eval "$body"
done

# The real picker draws a TUI; this one answers from a script. "back" picks the
# last item, which is where menu() puts Back.
picks=()
counts=()
_menu_pick() {
  shift
  local next="${picks[0]}"
  picks=("${picks[@]:1}")
  counts+=("$#")
  if [[ "$next" == back ]]; then MENU_RESULT=$(( $# - 1 )); else MENU_RESULT="$next"; fi
}
release_header() { :; }
msg() { :; }
trail=()
release_welcome() { trail+=(welcome); menu "Start" "Install|" "Exit|"; }
release_network() { trail+=(network); }
release_nixos() { trail+=(nixos); }   # no stable branch named: asks nothing
release_preflight() { trail+=(preflight); }
real_release_review="$(declare -f release_review)"
release_review() { trail+=(review); offer_back; menu "Install now?" "Install|" "Cancel|"; step_back && return 0; return 0; }
config_source="abora"

steps=(release_welcome release_network release_style release_nixos release_labs release_preflight release_review)

# Back from the review returns to the last real question (Labs), skipping the
# preflight screen, and the new answer replaces the old one.
trail=(); counts=(); picks=(0 0 1 back 0 0)
run_release_steps "${steps[@]}"
if [[ "${trail[*]}" == "welcome network nixos preflight review preflight review" && "$labs_enabled" == no && "$BACK_NAV" == 0 ]]; then
  pass "runtime: Back on the install review returns to the last question and keeps the new answer"
else
  fail "runtime: Back on the install review returns to the last question (trail: ${trail[*]}, labs: $labs_enabled)"
fi

# Back passes through a step that asked nothing this time (no stable NixOS
# branch) to the question before it.
trail=(); picks=(0 1 back 0 0 0)
run_release_steps "${steps[@]}"
if [[ "${trail[*]}" == "welcome network nixos nixos nixos preflight review" && "$install_minimal" == no && "$labs_enabled" == no ]]; then
  pass "runtime: Back skips steps that asked nothing and reaches the previous question"
else
  fail "runtime: Back skips steps that asked nothing (trail: ${trail[*]}, minimal: $install_minimal)"
fi

# Outside the release step runner (the --reconfig wizard), menus get no Back.
counts=(); picks=(0)
BACK_NAV=0
offer_back
menu "GPU" "A|" "B|"
if [[ "${counts[0]}" == 2 && "$MENU_BACK" == 0 && "$MENU_OFFER_BACK" == 0 ]]; then
  pass "runtime: menus outside the release install flow show no Back entry"
else
  fail "runtime: menus outside the release install flow show no Back entry (items: ${counts[0]:-})"
fi

# Own-flake install: its review must not offer Back. Back there used to return
# from the review and fall straight into run_install, erasing the disk.
eval "$real_release_review"
_print_summary() { :; }
warn() { :; }
release_disk() { :; }
release_flake_judge() { :; }
release_flake_password() { :; }
run_install() { echo INSTALLED; }
page_done() { :; }
config_source="flake"
flake_host="test"
install_disk_mode="disk"
disk="/dev/vda"
# Picks the review's last item: Back if it were offered, else Cancel (exit).
_flake_out="$( picks=(0 1); counts=(); BACK_NAV=0
  trap 'echo "items=${counts[1]:-}"' EXIT
  run_release_steps release_welcome release_source_branch )" || true
if [[ "$_flake_out" == *"items=2"* && "$_flake_out" != *INSTALLED* ]]; then
  pass "runtime: the own-flake review shows no Back, and its last choice does not install"
else
  fail "runtime: the own-flake review shows no Back, and its last choice does not install (got: ${_flake_out//$'\n'/ })"
fi
_flake_out="$( picks=(0 0); counts=(); BACK_NAV=0
  run_release_steps release_welcome release_source_branch )" || true
if [[ "$_flake_out" == *INSTALLED* ]]; then
  pass "runtime: the own-flake review still installs on an explicit Install"
else
  fail "runtime: the own-flake review still installs on an explicit Install"
fi

testlib_finish
