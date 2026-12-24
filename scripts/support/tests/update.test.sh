#!/usr/bin/env bash
# Behaviour tests for the updater (resolver, sync, diagnostics, routing) (scripts/support/abora-update.sh).
#
# Run by scripts/check-scripts.py, one suite per Bash tool. These tests
# exercise Bash code directly (running it in sandboxes, or sourcing
# functions out of it), so they stay Bash until abora-update.sh itself
# is ported, then move to its new language with it.
set -euo pipefail
# shellcheck source=../../release/bash-testlib.sh
source "$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../release" && pwd)/bash-testlib.sh"

# The public updater command is a shell wrapper. Its internal Vanta resolver
# must have a different executable name or resolve_resolver_bin() discovers
# the wrapper itself and recursively invokes it with `resolve-ref` arguments.
if grep -q 'writeShellScriptBin "abora-update"' nix/modules/installed-base.nix \
  && grep -q 'makeBinaryWrapper .*"$out/bin/abora-update-core"' nix/pkgs/abora-update.nix \
  && grep -q 'command -v abora-update-core' scripts/support/abora-update.sh \
  && sed -n '/^resolve_resolver_bin()/,/^}/p' scripts/support/abora-update.sh | grep -q "grep -qs 'ABORA_UPDATE_COMMAND'"; then
  pass "runtime: public updater and internal resolver have distinct command names"
else
  fail "runtime: updater command-name collision would recurse into the shell wrapper"
fi

# The updater stages only what the flake reads, so a freshly initialized /etc/nixos can't push private files
# into the Nix store (CodeRabbit on #54).
tmp_stage="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_stage")
git -C "$tmp_stage" init -q
mkdir -p "$tmp_stage/abora" "$tmp_stage/hosts"
: > "$tmp_stage/flake.nix"; : > "$tmp_stage/configuration.nix"; : > "$tmp_stage/hosts/laptop.nix"
: > "$tmp_stage/abora/installed-base.nix"; : > "$tmp_stage/abora/theme.conf"; : > "$tmp_stage/wifi-password.key"
eval "$(sed -n '/^stage_flake_inputs() {/,/^}/p' scripts/support/abora-update.sh)"
config_dir="$tmp_stage" stage_flake_inputs
_staged="$(git -C "$tmp_stage" diff --cached --name-only | sort | tr '\n' ' ')"
if [[ "$_staged" == "abora/installed-base.nix abora/theme.conf configuration.nix flake.nix hosts/laptop.nix " ]]; then
  pass "runtime: the updater stages the flake's files, not private ones"
else
  fail "runtime: the updater stages the flake's files, not private ones (staged: $_staged)"
fi
# Regression for #60: public update sources must never prompt for GitHub
# credentials, including ref discovery and failed clone fallback.
tmp_update_git="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_update_git")
if (
    updater="scripts/support/abora-update.sh"
    unset ABORA_REPO_GIT_URL ABORA_REPO_GIT_URLS ABORA_RELEASE_TAGS ABORA_REMOTE_REFS
    eval "$(sed -n '/^repo_git_url=/,/^repo_ref=/{ /^repo_ref=/d; p; }' "$updater")"
    [[ "$repo_git_url" == https://github.com/AnimatedGTVR/Abora-OS.git ]] || exit 1
    [[ "$repo_git_fallbacks" == "$repo_git_url https://github.com/XenoTechWorks/Abora-OS.git" ]] || exit 1
    ABORA_REPO_GIT_URL=https://example.invalid/mirror.git
    eval "$(sed -n '/^repo_git_url=/,/^repo_ref=/{ /^repo_ref=/d; p; }' "$updater")"
    [[ "$repo_git_fallbacks" == "https://example.invalid/mirror.git https://github.com/AnimatedGTVR/Abora-OS.git https://github.com/XenoTechWorks/Abora-OS.git" ]] || exit 1
    # A primary that is one of the defaults is not probed twice.
    ABORA_REPO_GIT_URL=https://github.com/XenoTechWorks/Abora-OS.git
    eval "$(sed -n '/^repo_git_url=/,/^repo_ref=/{ /^repo_ref=/d; p; }' "$updater")"
    [[ "$repo_git_fallbacks" == "https://github.com/XenoTechWorks/Abora-OS.git https://github.com/AnimatedGTVR/Abora-OS.git" ]] || exit 1
    ABORA_REPO_GIT_URLS=https://example.invalid/only.git
    eval "$(sed -n '/^repo_git_url=/,/^repo_ref=/{ /^repo_ref=/d; p; }' "$updater")"
    [[ "$repo_git_fallbacks" == "$ABORA_REPO_GIT_URLS" ]] || exit 1
    unset ABORA_REPO_GIT_URL ABORA_REPO_GIT_URLS
    eval "$(sed -n '/^repo_git_url=/,/^repo_ref=/{ /^repo_ref=/d; p; }' "$updater")"

    # Source the real functions, not a separate implementation.
    for fn in prune_unusable_repo_sources list_release_tags remote_ref_exists ref_fallback_candidates prepare_verified_upstream; do
        eval "$(awk -v fn="$fn" '$0 == fn "() {" {p=1} p {print} p && /^}$/ {exit}' "$updater")"
    done
    abora_info() { :; }
    abora_warn() { :; }
    abora_error() { :; }
    validate_upstream_checkout() { [[ -f "$1/VERSION" ]]; }
    update_tmp_dirs=()
    upstream_dir="$tmp_update_git/upstream"
    git_fetch_timeout=5
    mkdir -p "$tmp_update_git/bin" "$upstream_dir"
    printf 'previous\n' > "$upstream_dir/VERSION"
    export PATH="$tmp_update_git/bin:$PATH"
    export UPDATE_GIT_LOG="$tmp_update_git/git.log"
    # Deliberately start with interactive values; only updater Git calls
    # should override them, not the calling user's environment.
    export GIT_TERMINAL_PROMPT=1 GIT_ASKPASS=unexpected SSH_ASKPASS=unexpected
    cat > "$tmp_update_git/bin/git" <<'GIT'
#!/usr/bin/env bash
set -euo pipefail
[[ "$GIT_TERMINAL_PROMPT" == 0 && "$GIT_ASKPASS" == false && "$SSH_ASKPASS" == false ]] || exit 91
[[ "$1" == -c && "$2" == credential.helper= ]] || exit 92
shift 2
printf '%s\n' "$*" >> "$UPDATE_GIT_LOG"
[[ "$*" == *https://github.com/AnimatedGTVR/Abora-OS.git* ]] || exit 128
case "$1" in
    ls-remote)
        case "$*" in
            *'--tags'*'refs/tags/*') printf 'abc\trefs/tags/v4.2\n' ;;
            *'--heads'*'edge') printf 'abc\trefs/heads/edge\n' ;;
            *) exit 2 ;;
        esac ;;
    clone)
        dest="${!#}"
        mkdir -p "$dest/.git"
        printf '4.2\n' > "$dest/VERSION" ;;
    *) exit 93 ;;
esac
GIT
    chmod +x "$tmp_update_git/bin/git"
    [[ "$(list_release_tags)" == v4.2 ]] || exit 1
    remote_ref_exists edge || exit 1
    # Explicit fallback sources still work even if the first is inaccessible.
    repo_git_fallbacks="https://example.invalid/unavailable.git $repo_git_url"
    [[ "$(list_release_tags)" == v4.2 ]] || exit 1
    remote_ref_exists edge || exit 1
    prepare_verified_upstream edge || exit 1
    [[ "$(cat "$upstream_dir/VERSION")" == 4.2 && ! -e "$upstream_dir/.git" ]] || exit 1
    grep -q 'clone .*https://example.invalid/unavailable.git' "$UPDATE_GIT_LOG" || exit 1
    grep -q 'clone .*https://github.com/AnimatedGTVR/Abora-OS.git' "$UPDATE_GIT_LOG" || exit 1
    # The XenoTechWorks fallback is probed non-interactively, and while that
    # repository does not exist the updater falls through to the next source.
    : > "$UPDATE_GIT_LOG"
    repo_git_fallbacks="https://example.invalid/unavailable.git https://github.com/XenoTechWorks/Abora-OS.git $repo_git_url"
    [[ "$(list_release_tags)" == v4.2 ]] || exit 1
    grep -q 'ls-remote .*https://github.com/XenoTechWorks/Abora-OS.git' "$UPDATE_GIT_LOG" || exit 1
    # An optional default with no usable repository is probed once and then
    # skipped; the primary and explicit sources are never pruned.
    : > "$UPDATE_GIT_LOG"
    repo_git_sources_checked=0
    repo_git_fallbacks="$repo_git_url https://github.com/XenoTechWorks/Abora-OS.git"
    prune_unusable_repo_sources
    [[ "$repo_git_fallbacks" == "$repo_git_url" ]] || exit 1
    [[ "$(grep -c 'XenoTechWorks' "$UPDATE_GIT_LOG")" == 1 ]] || exit 1
    repo_git_fallbacks="$repo_git_url https://github.com/XenoTechWorks/Abora-OS.git"
    prune_unusable_repo_sources
    [[ "$repo_git_fallbacks" == *XenoTechWorks* ]] || exit 1
    repo_git_sources_checked=0
    ABORA_REPO_GIT_URLS="$repo_git_fallbacks" prune_unusable_repo_sources
    [[ "$repo_git_fallbacks" == *XenoTechWorks* ]] || exit 1
    repo_git_fallbacks="https://example.invalid/unavailable.git"
    if prepare_verified_upstream edge; then exit 1; fi
    [[ "$(cat "$upstream_dir/VERSION")" == 4.2 && "$GIT_TERMINAL_PROMPT" == 1 ]] || exit 1
); then
    pass "runtime: updater uses the public remote, never prompts, and preserves checkout on failed fetch"
else
    fail "runtime: updater public remote and non-interactive Git fallback (#60)"
fi


# The flake writer test below creates this and later updater tests reuse it.
tmp_update_flake="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_update_flake")

# Every path installed-base.nix requires unconditionally (also computed by the
# adopt-nixos suite, which checks its own copy list against the same set).
if command -v python3 >/dev/null 2>&1; then
  _required_dests="$(python3 -c "
import re
text = open('nix/modules/installed-base.nix').read()
let_block = text.split('\nin\n')[0]
lines = let_block.splitlines()
required = []
i = 0
while i < len(lines):
    m = re.match(r'\s*(\w+)\s*=\s*(.*)', lines[i])
    if m:
        name, rhs = m.groups()
        chunk = rhs
        j = i
        while ';' not in chunk and j < len(lines) - 1:
            j += 1
            chunk += ' ' + lines[j]
        if 'pathExists' not in chunk:
            paths = re.findall(r'\./([A-Za-z0-9_./-]+)', chunk)
            required += paths
    i += 1
print('\n'.join(sorted(set(required))))
")"
fi

cat > "$tmp_update_flake/flake.nix" <<'EOF'
{
  broken =
EOF

if ABORA_SYSTEM_CONFIG="$tmp_update_flake" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-write-flake >/dev/null; then
  _update_flake_backup="$(compgen -G "$tmp_update_flake/flake.nix.backup-*" | head -n1 || true)"
  if [[ -n "$_update_flake_backup" ]] \
    && bash -c 'nix-instantiate --parse "$1" >/dev/null' _ "$tmp_update_flake/flake.nix" 2>/dev/null; then
    pass "runtime: updater writes flake.nix atomically with backup"
  elif [[ -n "$_update_flake_backup" ]] \
    && grep -q 'nixosConfigurations' "$tmp_update_flake/flake.nix"; then
    pass "runtime: updater writes flake.nix atomically with backup"
  else
    fail "runtime: updater flake writer did not produce valid flake and backup"
  fi
else
  fail "runtime: updater flake writer self-test"
fi

# path:/etc/abora/nixpkgs and path:/mnt/etc/nixos/abora/nixpkgs look
# tempting because they point at a local nixpkgs tree, but they are both
# bad installed-system flake inputs: /etc resolves through /etc/static in
# pure eval, and /mnt-local copied paths can lock with stale nar hashes
# across install retries. The installer must write a GitHub nixpkgs ref
# and copy the release-pinned target lock instead of regenerating it on the
# half-installed target.
if grep -q 'inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";' "$tmp_update_flake/flake.nix" \
  && ! grep -q 'calide' "$tmp_update_flake/flake.nix" \
  && grep -q 'flake_engine write-installed --branch "$branch" --desktop "$desktop_profile"' scripts/abora-installer.sh \
  && grep -q '/etc/abora/target-flake.lock' scripts/abora-installer.sh \
  && grep -q 'cp /etc/abora/target-flake.lock "${cfgdir}/flake.lock"' scripts/abora-installer.sh \
  && grep -q 'write_installed_flake "$root"' scripts/abora-installer.sh \
  && grep -q '^lock_target_flake()' scripts/abora-installer.sh \
  && grep -q '^build_target_system()' scripts/abora-installer.sh \
  && grep -q -- '--no-write-lock-file' scripts/abora-installer.sh \
  && grep -q 'lock_target_flake "/mnt"' scripts/abora-installer.sh \
  && grep -q 'mktemp -d /tmp/abora-target-flake' scripts/abora-installer.sh \
  && grep -q 'mktemp -d /tmp/abora-validate-flake' scripts/abora-installer.sh \
  && grep -q 'build_target_system "/mnt" "$system_path_file"' scripts/abora-installer.sh \
  && grep -q -- '--no-channel-copy' scripts/abora-installer.sh \
  && ! grep -q 'path:/etc/abora/nixpkgs' "$tmp_update_flake/flake.nix" \
  && ! grep -q 'path:/etc/abora/nixpkgs' scripts/abora-installer.sh \
  && ! grep -q 'path:/mnt/etc/nixos/abora/nixpkgs' scripts/abora-installer.sh \
  && ! grep -q 'rm -f "${cfgdir}/flake.lock"' scripts/abora-installer.sh \
  && ! grep -q 'flake lock "${cfgdir}"' scripts/abora-installer.sh \
  && ! grep -q 'flake metadata.*"${cfgdir}"' scripts/abora-installer.sh \
  && ! grep -q '"${cfgdir}#nixosConfigurations' scripts/abora-installer.sh; then
  pass "runtime: installed flake uses a release-pinned pure nixos-unstable input"
else
  fail "runtime: installed flake uses a release-pinned pure nixos-unstable input"
fi

# CaliDE (beta) is its own flake input: the updater keeps it only on systems
# that chose CaliDE, so no other system fetches it or fails along with it.
tmp_update_calide="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_update_calide")
printf '{ ... }: {\n  abora.desktop = "calide";\n}\n' > "$tmp_update_calide/abora-local.nix"
if ABORA_SYSTEM_CONFIG="$tmp_update_calide" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-write-flake >/dev/null \
  && grep -q 'inputs.calide.url = "github:CaliDE-Foundation/DE?ref=codex/calide-abora-install-20261220";' "$tmp_update_calide/flake.nix" \
  && grep -q 'inputs.calide.inputs.nixpkgs.follows = "nixpkgs";' "$tmp_update_calide/flake.nix" \
  && grep -q 'outputs = { nixpkgs, calide, ... }: {' "$tmp_update_calide/flake.nix" \
  && grep -q 'specialArgs.calidePackage = calide.packages.x86_64-linux.calide;' "$tmp_update_calide/flake.nix"; then
  pass "runtime: updater keeps the CaliDE input only on systems that chose CaliDE"
else
  fail "runtime: updater keeps the CaliDE input only on systems that chose CaliDE"
fi

# The release a user chose (installer, `anix nixos`) is saved beside the config
# and the updater regenerates the same flake; anything unusable means unstable.
tmp_nixos_rel="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_nixos_rel")
mkdir -p "$tmp_nixos_rel/abora"
_nixos_rel_flake() {
  rm -f "$tmp_nixos_rel/flake.nix"
  ABORA_SYSTEM_CONFIG="$tmp_nixos_rel" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-write-flake >/dev/null 2>&1
  sed -n 's|.*inputs.nixpkgs.url = "github:NixOS/nixpkgs/\([^"]*\)";.*|\1|p' "$tmp_nixos_rel/flake.nix"
}
_nixos_rel_none="$(_nixos_rel_flake)"
printf 'nixos-26.05\n' > "$tmp_nixos_rel/abora/nixos-release"
_nixos_rel_stable="$(_nixos_rel_flake)"
printf 'nixos-26.05"; evil = true; #\n' > "$tmp_nixos_rel/abora/nixos-release"
_nixos_rel_bad="$(_nixos_rel_flake)"
if [[ "$_nixos_rel_none" == nixos-unstable && "$_nixos_rel_stable" == nixos-26.05 && "$_nixos_rel_bad" == nixos-unstable ]]; then
  pass "runtime: updater keeps the chosen NixOS release when it regenerates flake.nix"
else
  fail "runtime: updater keeps the chosen NixOS release when it regenerates flake.nix (none=$_nixos_rel_none stable=$_nixos_rel_stable bad=$_nixos_rel_bad)"
fi

if [[ -n "$resolver_bin" ]]; then
  export ABORA_UPDATE_RESOLVER_BIN="$resolver_bin"

  _resolver_tags="v2.5.0 v3.14"
  if ABORA_RELEASE_TAGS="$_resolver_tags" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-ref 3.14 stable | grep -q '^v3\.14[[:space:]]'; then
    pass "runtime: resolver keeps 3.14 on v3.14"
  else
    fail "runtime: resolver keeps 3.14 on v3.14"
  fi

  # Regression test: this used to be a byte-for-byte copy of the "keeps
  # 3.14 on v3.14" test above (same tag list, same expectation), which
  # meant "prefers final over demo" was never actually exercised -- both
  # a demo tag and the final tag exist for the same version here, and the
  # final one must win (see UpdateResolver.cs's ResolveStableChannel).
  _resolver_tags="v2.5.0 v3.14-DEMO v3.14"
  if ABORA_RELEASE_TAGS="$_resolver_tags" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-ref 3.14 stable | grep -q '^v3\.14[[:space:]]'; then
    pass "runtime: resolver prefers final v3.14 when present"
  else
    fail "runtime: resolver prefers final v3.14 when present"
  fi

  _resolver_tags="v2.5.0"
  if ABORA_RELEASE_TAGS="$_resolver_tags" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-ref 3.14 stable | grep -q '^edge[[:space:]]'; then
    pass "runtime: resolver avoids stable-channel downgrade"
  else
    fail "runtime: resolver avoids stable-channel downgrade"
  fi

  if ABORA_RELEASE_TAGS="" ABORA_REMOTE_REFS="edge" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-ref 4.0 stable | grep -q '^edge[[:space:]]'; then
    pass "runtime: resolver falls back to edge when stable tags are unavailable"
  else
    fail "runtime: resolver falls back to edge when stable tags are unavailable"
  fi

  if ABORA_RELEASE_TAGS="v4.0-EVEREST-ALPHA v3.14" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-ref 4.0 demo | grep -q '^v4\.0-EVEREST-ALPHA[[:space:]]'; then
    pass "runtime: resolver recognizes Everest alpha tags as development releases"
  else
    fail "runtime: resolver recognizes Everest alpha tags as development releases"
  fi

  if ABORA_RELEASE_TAGS="v2.5.0" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-resolve-fallback 3.14 v2.5.0 | grep -q '^v2\.5\.0[[:space:]]'; then
    pass "runtime: resolver allows explicit fallback downgrade"
  else
    fail "runtime: resolver allows explicit fallback downgrade"
  fi

  # Regression test: installed_version() used to return the literal path
  # string "$config_dir/abora/VERSION" (unparsed, un-fed-to-version_lt-safe)
  # whenever that specific candidate file didn't exist, instead of falling
  # through to /etc/abora/VERSION and finally the repo's own VERSION file.
  # Point config_dir somewhere with no abora/VERSION and confirm the real
  # repo VERSION ("4.0") is still found via the final fallback candidate.
  _tmp_no_config_dir="$(mktemp -d)"
  _installed_version_check="$(ABORA_SYSTEM_CONFIG="$_tmp_no_config_dir" ABORA_RELEASE_TAGS="v99.0" \
    ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh --check 2>/dev/null | \
    awk -F'\t' '/^ABORA_UPDATE_AVAILABLE/ {print $2}' || true)"
  rm -rf "$_tmp_no_config_dir"
  if [[ "$_installed_version_check" == "$(tr -d '[:space:]' < "$repo_dir/VERSION")" ]]; then
    pass "runtime: installed_version() falls through to repo VERSION when installed paths are missing"
  else
    fail "runtime: installed_version() returned '${_installed_version_check}' instead of the repo VERSION"
  fi

  unset ABORA_UPDATE_RESOLVER_BIN
else
  pass "runtime: update resolver tests skipped (Vanta unavailable)"
fi

if [[ -n "$resolver_bin" ]]; then
  prealpha_dry_run_output="$(
    ABORA_PRE_ALPHA_ACCEPT="I ACCEPT THE RISK" \
    ABORA_INSTALLED_VERSION="4.0" \
    ABORA_SYSTEM_CONFIG="$tmp_update_flake" \
    ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" \
    ABORA_UPDATE_RESOLVER_BIN="$resolver_bin" \
    bash scripts/abora-update.sh install pre-alpha --dry-run --ref test-prealpha 2>&1
  )"
  if printf '%s' "$prealpha_dry_run_output" | grep -q 'Selected update ref.*test-prealpha' \
    && printf '%s' "$prealpha_dry_run_output" | grep -q 'Dry run complete'; then
    pass "runtime: pre-alpha dry-run previews selected ref"
  else
    fail "runtime: pre-alpha dry-run previews selected ref"
  fi
else
  pass "runtime: pre-alpha dry-run test skipped (Vanta unavailable)"
fi

if ABORA_PRE_ALPHA_ACCEPT="I ACCEPT THE RISK" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-pre-alpha-confirm >/dev/null; then
  pass "runtime: pre-alpha warning accepts exact phrase"
else
  fail "runtime: pre-alpha warning accepts exact phrase"
fi

if ABORA_PRE_ALPHA_ACCEPT="I accept the risk" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-pre-alpha-confirm >/dev/null 2>&1; then
  fail "runtime: pre-alpha warning rejects non-exact phrase"
else
  pass "runtime: pre-alpha warning rejects non-exact phrase"
fi

# Exercise manifest ownership directly, including directory entries from older
# manifests. Shared text prefixes must not count as shared path components.
tmp_manifest_overlap="$(mktemp -d)"
testlib_cleanup_paths+=("$tmp_manifest_overlap")
sed -n '/^apply_installed_manifest() {/,/^}$/p' scripts/support/abora-update.sh > "$tmp_manifest_overlap/functions.sh"
check_manifest_overlap() {
  local old_path="$1" new_path="$2" expected="$3"
  local config_dir="$tmp_manifest_overlap/config"
  rm -rf "$config_dir"
  mkdir -p "$config_dir/abora/$(dirname -- "$old_path")"
  printf 'installed\n' > "$config_dir/abora/$old_path"
  printf '%s\n' "$old_path" > "$config_dir/abora/.abora-installed-files"
  if ! (
    source "$tmp_manifest_overlap/functions.sh"
    installed_manifest_name=".abora-installed-files"
    installed_paths=("$new_path")
    abora_info() { :; }
    apply_installed_manifest
  ); then
    fail "runtime: manifest cleanup failed for $old_path -> $new_path"
  elif [[ "$expected" == retained && -f "$config_dir/abora/$old_path" ]] \
    || [[ "$expected" == removed && ! -e "$config_dir/abora/$old_path" ]]; then
    pass "runtime: manifest $old_path -> $new_path is $expected"
  else
    fail "runtime: manifest $old_path -> $new_path should be $expected"
  fi
  if [[ "$(cat "$config_dir/abora/.abora-installed-files")" != "$new_path" ]]; then
    fail "runtime: manifest cleanup did not record the new ownership list"
  fi
}
check_manifest_overlap exact exact retained
check_manifest_overlap bundle/old.txt bundle retained
check_manifest_overlap old-parent old-parent/new.txt retained
check_manifest_overlap 'space [*]/old.txt' 'space [*]' retained
check_manifest_overlap bundle-old/old.txt bundle removed
check_manifest_overlap bundle bundle-new/new.txt removed
check_manifest_overlap obsolete.txt '' removed

# Regression test: abora-update.sh's sync_abora_files() used to never copy
# check-full.sh, installer.sh, setup-launcher.sh, or setup.desktop into
# $abora_dir, even though it also copies installed-base.nix, which
# references all four as unconditional, non-pathExists-guarded path
# literals. `sudo abora update` on any system missing one of these (an
# install predating a feature, or a fresh checkout mirroring the update
# path) would drop in the new installed-base.nix but leave these paths
# missing, and the next nixos-rebuild would fail Nix evaluation outright --
# the same failure class the abora-adopt-nixos.sh copy-list gap above
# shipped. required_upstream_paths() (check-full.sh, setup-launcher.sh,
# setup.desktop) and check-release-files' manifest (same three) had the
# same gap. Runs the real sync_abora_files() (not a copy of it) against
# this real repo checkout as its "upstream", with
# prepare_verified_upstream/drop_upstream_git_metadata stubbed out (both do
# real git/network work unrelated to the copy list itself), and checks
# every required destination path installed-base.nix's own source actually
# demands.
if command -v python3 >/dev/null 2>&1; then
  tmp_update_funcs="$(mktemp)"
  testlib_cleanup_paths+=("$tmp_update_funcs")
  {
    grep -E '^(installed_paths|installed_manifest_name)=' scripts/abora-update.sh
    sed -n '/^record_installed() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^copy_upstream_dir() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^apply_installed_manifest() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^copy_upstream_file() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^copy_first_existing_upstream_file() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^install_mango_config_asset() {/,/^}$/p' scripts/abora-update.sh
    sed -n '/^rewrite_installed_mango_config_paths() {/,/^}$/p' scripts/abora-update.sh
    awk '/^sync_abora_files\(\) \{/{p=1} p{print} p && /drop_upstream_git_metadata/{print "}"; exit}' scripts/abora-update.sh
  } > "$tmp_update_funcs"
  tmp_update_target="$(mktemp -d)"
  if bash -n "$tmp_update_funcs" 2>/dev/null \
    && ( \
      prepare_verified_upstream() { return 0; }; \
      drop_upstream_git_metadata() { :; }; \
      config_dir="$tmp_update_target"; \
      upstream_dir="$repo_dir"; \
      mkdir -p "$config_dir/abora"; \
      source "$tmp_update_funcs"; \
      sync_abora_files "edge" \
    ) >/dev/null 2>&1; then
    update_copy_ok=1
    while IFS= read -r required_path; do
      [[ -n "$required_path" ]] || continue
      if [[ ! -e "$tmp_update_target/abora/$required_path" ]]; then
        update_copy_ok=0
        printf '              missing after copy: abora/%s\n' "$required_path"
      fi
    done <<<"$_required_dests"
  else
    update_copy_ok=0
    printf '              copy logic itself failed to run\n'
  fi
  rm -rf "$tmp_update_target"

  if [[ "$update_copy_ok" -eq 1 ]]; then
    pass "runtime: abora-update.sh copies every file installed-base.nix requires"
  else
    fail "runtime: abora-update.sh copies every file installed-base.nix requires"
  fi

  # Runs install_abora_files from the same extracted functions against
  # $1 (the config dir), using this repo checkout as the fetched release.
  # Fetching is stubbed to fail, so a pass also proves installing never
  # downloads anything.
  run_update_install() {
    ( \
      prepare_verified_upstream() { return 1; }; \
      drop_upstream_git_metadata() { :; }; \
      abora_info() { printf '%s\n' "$1"; }; \
      config_dir="$1"; \
      upstream_dir="$repo_dir"; \
      mkdir -p "$config_dir/abora"; \
      source "$tmp_update_funcs"; \
      install_abora_files "edge" \
    )
  }

  # Bridge (4.1.1): an older updater copies only the files on its own list,
  # then restarts into the synced one. The restarted updater installs again
  # from the checkout already fetched, so files the old list missed (here:
  # removed after the first copy) are in place before the rebuild.
  tmp_topup_target="$(mktemp -d)"
  testlib_cleanup_paths+=("$tmp_topup_target")
  topup_ok=0
  if run_update_install "$tmp_topup_target" >/dev/null 2>&1; then
    first_required="$(head -n1 <<<"$_required_dests")"
    rm -rf "$tmp_topup_target/abora/$first_required" "$tmp_topup_target/abora/.abora-installed-files"
    if run_update_install "$tmp_topup_target" >/dev/null 2>&1 \
      && [[ -e "$tmp_topup_target/abora/$first_required" ]]; then
      topup_ok=1
    fi
  fi
  if [[ "$topup_ok" -eq 1 ]]; then
    pass "runtime: restarted updater installs files the old updater missed, without fetching again"
  else
    fail "runtime: restarted updater installs files the old updater missed, without fetching again"
  fi

  if grep -A8 'if \[\[ "${ABORA_UPDATE_REEXECED:-0}" == 1 \]\]; then' scripts/abora-update.sh \
    | grep -q 'install_abora_files "\$effective_ref"'; then
    pass "static: restarted updater installs the fetched release's files before rebuilding"
  else
    fail "static: restarted updater installs the fetched release's files before rebuilding"
  fi

  # Removals: the first install only writes the list. A later install
  # removes what the previous one installed that this release no longer
  # has (a dropped or renamed file, a dropped folder), and nothing else:
  # not user files, not apps.nix/apps.list, not paths outside abora/.
  tmp_manifest_target="$(mktemp -d)"
  testlib_cleanup_paths+=("$tmp_manifest_target")
  manifest_dir="$tmp_manifest_target/abora"
  mkdir -p "$manifest_dir"
  printf 'my notes\n' > "$manifest_dir/my-notes.txt"
  printf 'user apps\n' > "$manifest_dir/apps.list"
  printf '{ ... }: { }\n' > "$manifest_dir/apps.nix"
  printf 'outside\n' > "$tmp_manifest_target/outside.txt"
  manifest_ok=1
  if ! run_update_install "$tmp_manifest_target" >/dev/null 2>&1; then
    manifest_ok=0
    printf '              first install failed\n'
  elif [[ ! -s "$manifest_dir/.abora-installed-files" ]]; then
    manifest_ok=0
    printf '              first install wrote no installed-files list\n'
  elif grep -qxE 'apps\.(nix|list)' "$manifest_dir/.abora-installed-files"; then
    manifest_ok=0
    printf '              user-owned apps.nix/apps.list were recorded as installed\n'
  fi
  # Pretend the previous release also shipped these (since renamed or
  # removed). old-folder also holds a file the updater never installed;
  # linked/ is a symlink to a folder outside abora/; docs (now a folder)
  # was once recorded as a single file.
  mkdir -p "$manifest_dir/tools/old-folder" "$manifest_dir/tools/gone-folder/deeper" "$tmp_manifest_target/outside-dir"
  printf 'old\n' > "$manifest_dir/tools/old-name.sh"
  printf 'old\n' > "$manifest_dir/tools/old-folder/inside.sh"
  printf 'mine\n' > "$manifest_dir/tools/old-folder/mine.txt"
  printf 'old\n' > "$manifest_dir/tools/gone-folder/deeper/a.sh"
  printf 'victim\n' > "$tmp_manifest_target/outside-dir/victim.txt"
  ln -s "$tmp_manifest_target/outside-dir" "$manifest_dir/linked"
  printf '%s\n' tools/old-name.sh tools/old-folder/inside.sh tools/gone-folder/deeper/a.sh linked/victim.txt \
    docs apps.nix apps.list ../outside.txt /etc/passwd \
    >> "$manifest_dir/.abora-installed-files"
  if [[ "$manifest_ok" -eq 1 ]] && run_update_install "$tmp_manifest_target" >/dev/null 2>&1; then
    for gone in tools/old-name.sh tools/old-folder/inside.sh tools/gone-folder; do
      if [[ -e "$manifest_dir/$gone" ]]; then
        manifest_ok=0
        printf '              not removed: abora/%s\n' "$gone"
      fi
    done
    [[ "$(cat "$manifest_dir/tools/old-folder/mine.txt" 2>/dev/null)" == "mine" ]] \
      || { manifest_ok=0; printf '              unlisted file inside a dropped folder was removed\n'; }
    [[ -f "$tmp_manifest_target/outside-dir/victim.txt" ]] \
      || { manifest_ok=0; printf '              removal followed a symlinked folder out of abora/\n'; }
    [[ -n "$(ls -A "$manifest_dir/docs" 2>/dev/null)" ]] \
      || { manifest_ok=0; printf '              docs folder was emptied\n'; }
    [[ "$(cat "$manifest_dir/my-notes.txt" 2>/dev/null)" == "my notes" ]] \
      || { manifest_ok=0; printf '              user file my-notes.txt was touched\n'; }
    [[ "$(cat "$manifest_dir/apps.list" 2>/dev/null)" == "user apps" ]] \
      || { manifest_ok=0; printf '              apps.list was touched\n'; }
    [[ "$(cat "$manifest_dir/apps.nix" 2>/dev/null)" == "{ ... }: { }" ]] \
      || { manifest_ok=0; printf '              apps.nix was touched\n'; }
    [[ -f "$tmp_manifest_target/outside.txt" ]] \
      || { manifest_ok=0; printf '              a path outside abora/ was removed\n'; }
    if grep -qxE 'tools/old-name\.sh|tools/old-folder/inside\.sh|docs' "$manifest_dir/.abora-installed-files"; then
      manifest_ok=0
      printf '              removed paths are still in the installed-files list\n'
    fi
    while IFS= read -r required_path; do
      [[ -n "$required_path" ]] || continue
      if [[ ! -e "$manifest_dir/$required_path" ]]; then
        manifest_ok=0
        printf '              required file removed: abora/%s\n' "$required_path"
      fi
    done <<<"$_required_dests"
  else
    manifest_ok=0
    printf '              second install failed\n'
  fi
  if [[ "$manifest_ok" -eq 1 ]]; then
    pass "runtime: updater removes only files a previous update installed that the release dropped"
  else
    fail "runtime: updater removes only files a previous update installed that the release dropped"
  fi
fi

tmp_bad_upstream="$(mktemp -d)"

mkdir -p "$tmp_bad_upstream"

if ABORA_SYSTEM_CONFIG="$tmp_update_flake" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-validate-upstream "$tmp_bad_upstream" test-ref >/dev/null 2>&1; then
  fail "runtime: updater rejects incomplete upstream checkout"
else
  pass "runtime: updater rejects incomplete upstream checkout"
fi

rm -rf "$tmp_bad_upstream"

if git rev-parse -q --verify refs/tags/v3.14 >/dev/null; then
  tmp_release_upstream="$(mktemp -d)"
  git archive v3.14 | tar -x -C "$tmp_release_upstream"
  if ABORA_SYSTEM_CONFIG="$tmp_update_flake" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh __test-validate-upstream "$tmp_release_upstream" v3.14 >/dev/null 2>&1; then
    pass "runtime: v3.14 manifest matches tagged layout"
  else
    fail "runtime: v3.14 manifest matches tagged layout"
  fi
  rm -rf "$tmp_release_upstream"
else
  pass "runtime: v3.14 tag unavailable (manifest check skipped)"
fi

tmp_update_store_fail="$(mktemp -d)"

tmp_update_store_log="$tmp_update_store_fail/rebuild.log"

tmp_update_store_funcs="$tmp_update_store_fail/funcs.sh"

cat > "$tmp_update_store_log" <<'EOF'
error: Cannot build '/nix/store/1xp6ll0yg3f325f3vnfnqwbq2z70kr10-etc.drv'.
       Reason: 1 dependency failed.
error: cannot create '/nix/store/irbl4jlxqfv7ylq2cmlk2424xf885aa7-unit-path'
EOF

sed -n '/^explain_update_failure() {/,/^}$/p' scripts/abora-update.sh > "$tmp_update_store_funcs"

set +e

update_store_diag_out="$(
  bash -c '
    set -euo pipefail
    source "$1"
    ABORA_NC=""; ABORA_CYAN=""; ABORA_DIM=""; ABORA_WHITE=""; ABORA_BLUE=""
    abora_warn() { printf "WARN %s\n" "$1"; }
    abora_dim_line() { printf "%s\n" "$1"; }
    explain_update_failure "$2"
  ' bash "$tmp_update_store_funcs" "$tmp_update_store_log" 2>&1
)"

update_store_diag_status=$?

set -e

rm -rf "$tmp_update_store_fail"

if [[ "$update_store_diag_status" -eq 0 ]] \
  && grep -q 'Nix could not create or finish a store path' <<<"$update_store_diag_out" \
  && grep -q 'df -h /nix/store / /tmp' <<<"$update_store_diag_out" \
  && grep -q 'sudo nix-collect-garbage -d' <<<"$update_store_diag_out" \
  && grep -q 'show_update_space_status /nix/store' scripts/abora-update.sh; then
  pass "runtime: updater explains Nix store create failures"
else
  fail "runtime: updater explains Nix store create failures"
fi

tmp_update_disk_full_fail="$(mktemp -d)"

tmp_update_disk_full_log="$tmp_update_disk_full_fail/sync.log"

tmp_update_disk_full_funcs="$tmp_update_disk_full_fail/funcs.sh"

cat > "$tmp_update_disk_full_log" <<'EOF'
error: copy-fd: write returned: No space left on device
fatal: cannot copy '/nix/store/bcnisk3ydfgv26v2gw321ky24g00yww2-git-2.49.0'
error: committing transaction: database or disk is full, database or disk is full (in '/nix/var/nix/db/db.sqlite')
EOF

sed -n '/^explain_update_failure() {/,/^}$/p' scripts/abora-update.sh > "$tmp_update_disk_full_funcs"

set +e

update_disk_full_diag_out="$(
  bash -c '
    set -euo pipefail
    source "$1"
    ABORA_NC=""; ABORA_CYAN=""; ABORA_DIM=""; ABORA_WHITE=""; ABORA_BLUE=""
    abora_warn() { printf "WARN %s\n" "$1"; }
    abora_dim_line() { printf "%s\n" "$1"; }
    explain_update_failure "$2"
  ' bash "$tmp_update_disk_full_funcs" "$tmp_update_disk_full_log" 2>&1
)"

update_disk_full_diag_status=$?

set -e

rm -rf "$tmp_update_disk_full_fail"

if [[ "$update_disk_full_diag_status" -eq 0 ]] \
  && grep -q 'Disk space or the Nix database appears full' <<<"$update_disk_full_diag_out" \
  && grep -q 'df -h /nix/store / /tmp' <<<"$update_disk_full_diag_out" \
  && grep -q 'Free non-Nix space first' <<<"$update_disk_full_diag_out" \
  && grep -q 'sudo nix-collect-garbage -d' <<<"$update_disk_full_diag_out" \
  && grep -q 'explain_update_failure "/tmp/abora-update-sync.log"' scripts/abora-update.sh \
  && grep -q 'explain_update_failure "/tmp/abora-update-flake.log"' scripts/abora-update.sh; then
  pass "runtime: updater explains disk-full sync and flake failures"
else
  fail "runtime: updater explains disk-full sync and flake failures"
fi

update_help_out="$(ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh --help 2>&1)"

channel_help_out="$(ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh channel --help 2>&1)"

channel_bad_out="$(ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh channel nope 2>&1 || true)"

if printf '%s' "$update_help_out" | grep -q 'abora channel set <stable|edge>' \
  && printf '%s' "$update_help_out" | grep -q 'abora update --check' \
  && printf '%s' "$channel_help_out" | grep -q 'sudo abora channel set <stable|edge>' \
  && ! printf '%s' "$channel_help_out" | grep -q 'Unknown channel subcommand' \
  && printf '%s' "$channel_bad_out" | grep -q 'Unknown channel subcommand: nope' \
  && ! printf '%s' "$channel_bad_out" | grep -q 'Update failed before completion' \
  && ! printf '%s' "$update_help_out" | grep -q 'This command does not take extra arguments' \
  && ! printf '%s' "$update_help_out" | grep -q 'Update failed before completion'; then
  pass "runtime: updater help is clean and Abora-first"
else
  fail "runtime: updater help is clean and Abora-first"
fi

# The demo and dev channels were removed in 4.2. A system whose saved channel is one of them migrates to Edge
# (and says so), `channel set` refuses them, and the list shows only Stable and Edge.
tmp_chan="$(mktemp -d)"
mkdir -p "$tmp_chan/abora"
for old in demo dev unstable; do
  printf '%s\n' "$old" > "$tmp_chan/abora/channel"
  _chan_show="$(ABORA_SYSTEM_CONFIG="$tmp_chan" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh channel 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
  # ...and the new name is saved, so the notice isn't repeated every update.
  if grep -q 'Channel    edge' <<<"$_chan_show" && grep -q "the '$old' update channel is now 'edge'" <<<"$_chan_show" \
    && [[ "$(cat "$tmp_chan/abora/channel")" == edge ]]; then
    pass "runtime: a system saved on the '$old' channel migrates to Edge and is told so"
  else
    fail "runtime: a system saved on the '$old' channel migrates to Edge and is told so"
    printf '%s\n' "$_chan_show" | sed 's/^/              /'
  fi
done
_chan_list="$(ABORA_SYSTEM_CONFIG="$tmp_chan" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh channel list 2>&1)"
_chan_set_rc=0
_chan_set="$(ABORA_SYSTEM_CONFIG="$tmp_chan" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" scripts/abora-update.sh channel set demo 2>&1)" || _chan_set_rc=$?
if grep -q 'stable' <<<"$_chan_list" && grep -q 'edge' <<<"$_chan_list" && ! grep -q 'demo' <<<"$_chan_list" \
  && [[ "$_chan_set_rc" -ne 0 ]] && grep -q "channel was removed in Abora OS 4.2" <<<"$_chan_set"; then
  pass "runtime: the channel list has only Stable and Edge, and 'channel set demo' explains it's gone"
else
  fail "runtime: the channel list has only Stable and Edge, and 'channel set demo' explains it's gone"
fi
rm -rf "$tmp_chan"

# Regression test: a bare `abora update` (no extra arguments) -- the
# primary, documented way to run an update ("Sync the latest Abora files
# and rebuild the system", per this script's own usage text) -- used to
# be grouped into the same case arm as an explicit `--help` request
# (`""|help|-h|--help)`), so it just printed usage and exited 0 instead
# of ever reaching the real update logic. Every `abora update` invocation
# was silently a no-op. Reproduced directly and confirmed: with no
# ABORA_SYSTEM_CONFIG pointing at a real install, the real update path
# fails with "NixOS config directory not found" -- that error, not the
# usage banner, is what a bare invocation should produce.
tmp_update_nonexistent="$(mktemp -u)"

set +e

_update_bare_out="$(ABORA_SYSTEM_CONFIG="$tmp_update_nonexistent" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh 2>&1)"

set -e

if grep -q 'NixOS config directory not found' <<<"$_update_bare_out" \
  && ! grep -q 'Sync the latest Abora files and rebuild the system' <<<"$_update_bare_out"; then
  pass "runtime: bare 'abora update' reaches the real update logic, not just usage"
else
  fail "runtime: bare 'abora update' reaches the real update logic, not just usage"
  printf '%s\n' "$_update_bare_out" | sed 's/^/              /'
fi

# Regression test: `abora rollback` (-> `abora-update.sh rollback`) used
# to have no matching case arm in the command-routing block that handles
# channel/fallback/install, so the literal "rollback" argument was never
# consumed -- it fell straight through to the "$# -gt 0" extra-arguments
# check and failed with "This command does not take extra arguments
# yet." every single time, never reaching the real
# `nixos-rebuild switch --rollback` logic. Reproduced directly: same
# "NixOS config directory not found" check as above proves it now
# reaches the real rollback path instead of the bogus arguments error.
set +e

_update_rollback_out="$(ABORA_SYSTEM_CONFIG="$tmp_update_nonexistent" ABORA_UI_LIB="$repo_dir/scripts/abora-ui.sh" bash scripts/abora-update.sh rollback 2>&1)"

set -e

if grep -q 'NixOS config directory not found' <<<"$_update_rollback_out" \
  && ! grep -q 'does not take extra arguments' <<<"$_update_rollback_out"; then
  pass "runtime: 'abora update rollback' reaches the real rollback logic"
else
  fail "runtime: 'abora update rollback' reaches the real rollback logic"
  printf '%s\n' "$_update_rollback_out" | sed 's/^/              /'
fi

# Real-world case: an already-full /nix/store meant the build and rebuild
# steps each ran for hours -- retrying copies into a store with no room --
# before finally failing with a cascade of confusing "1 dependency failed"
# noise. show_update_space_status only ever warned, never stopped; nothing
# bounded how long the two longest-running steps could run. This is a
# grep-based structural check rather than sourcing abora-update.sh directly,
# because the file executes its update flow top-to-bottom when run/sourced
# (matching the "updater re-execs..." test above it) rather than being a
# safe-to-source function library like abora-ui.sh.
if grep -q '^require_minimum_free_space()' scripts/abora-update.sh \
  && grep -q 'ABORA_UPDATE_CRITICAL_FREE_GIB:-3' scripts/abora-update.sh \
  && grep -q 'too low to safely build' scripts/abora-update.sh \
  && [[ "$(grep -c 'require_minimum_free_space /nix/store || exit 1' scripts/abora-update.sh)" -ge 2 ]]; then
  pass "runtime: updater hard-stops on critically low free space instead of just warning"
else
  fail "runtime: updater hard-stops on critically low free space instead of just warning"
fi

# Regression: on installed systems the shell updater's own `abora-update`
# command shadowed the Vanta core of the same name, so the updater called
# itself as the resolver and every update failed with "Could not resolve an
# Abora update ref". The lookup must prefer abora-update-core and never pick
# the shell updater.
tmp_resolver_path="$(mktemp -d)"
tmp_resolver_fn="$(mktemp)"
sed -n '/^resolve_resolver_bin()/,/^}/p' scripts/abora-update.sh > "$tmp_resolver_fn"
printf '#!/bin/sh\nexec env ABORA_UPDATE_COMMAND=abora-update bash /etc/abora/update.sh "$@"\n' > "$tmp_resolver_path/abora-update"
printf '#!/bin/sh\necho core\n' > "$tmp_resolver_path/abora-update-core"
chmod +x "$tmp_resolver_path/abora-update" "$tmp_resolver_path/abora-update-core"
_rb_both="$(env -u ABORA_UPDATE_RESOLVER_BIN PATH="$tmp_resolver_path:/usr/bin:/bin" bash -c "source '$tmp_resolver_fn'; resolve_resolver_bin")"
rm "$tmp_resolver_path/abora-update-core"
_rb_wrapper_only="$(env -u ABORA_UPDATE_RESOLVER_BIN PATH="$tmp_resolver_path:/usr/bin:/bin" bash -c "source '$tmp_resolver_fn'; resolve_resolver_bin")"
if [[ "$_rb_both" == "$tmp_resolver_path/abora-update-core" && "$_rb_wrapper_only" != "$tmp_resolver_path/abora-update" ]]; then
  pass "runtime: updater finds the Vanta core, never itself, as its resolver"
else
  fail "runtime: updater finds the Vanta core, never itself, as its resolver (both=$_rb_both wrapper-only=$_rb_wrapper_only)"
fi
rm -rf "$tmp_resolver_path" "$tmp_resolver_fn"

testlib_finish
