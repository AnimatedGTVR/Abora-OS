#!/usr/bin/env bash
# Behaviour tests for the installer's disk, boot and flake logic (scripts/install/abora-installer.sh).
#
# Run by scripts/check-scripts.py, one suite per Bash tool. These tests
# exercise Bash code directly (running it in sandboxes, or sourcing
# functions out of it), so they stay Bash until abora-installer.sh itself
# is ported, then move to its new language with it.
set -euo pipefail
# shellcheck source=../../release/bash-testlib.sh
source "$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../release" && pwd)/bash-testlib.sh"

# Regression test for the "use an existing partition" install mode
# (list_disk_partitions/find_existing_esp/_partitions_with_children):
# extracts the real functions from abora-installer.sh (it can't be
# sourced wholesale -- it unconditionally runs `main "$@"` at the bottom)
# and exercises them against a fake `lsblk` on PATH, no root or real
# block devices required. Covers two real bug classes this code went
# through several rounds of real fixes for:
#   1. lsblk's default columnar output is space-padded/aligned, not a
#      fixed delimiter, so any value containing a space (a Windows
#      "System Reserved" LABEL being the most common real example)
#      silently shifted every field after it out of position under
#      naive `awk` field splitting -- switched to `lsblk -P`
#      (KEY="value" pairs) parsed with a portable match() loop instead.
#   2. list_disk_partitions() tagged ESP-typed partitions with "[ESP]"
#      but didn't exclude them from the candidate *root* list -- an
#      operator could select the very ESP find_existing_esp() found to
#      reuse unformatted as their new root partition instead, and
#      partition_disk_existing() would then mkfs.ext4 over it. sda5
#      below is an unmounted, unused ESP (plausible real state: left
#      over after a previous install was wiped) that must never appear
#      in list_disk_partitions()'s output even though it would pass
#      every other filter (not mounted, no busy children).
tmp_partfuncs="$(mktemp)"

tmp_lsblk_bin="$(mktemp -d)"

sed -n '/^readonly ESP_PARTTYPE_GUID=/,/^check_install_environment()/p' scripts/abora-installer.sh \
  | sed '$d' > "$tmp_partfuncs"

if [[ -s "$tmp_partfuncs" ]] && bash -n "$tmp_partfuncs" 2>/dev/null; then
  cat > "$tmp_lsblk_bin/lsblk" <<'LSBLK_SHIM'
#!/usr/bin/env bash
if [[ "$*" == *"NAME,PKNAME"* ]]; then
  printf 'NAME="sda" PKNAME=""\n'
  printf 'NAME="sda1" PKNAME="sda"\n'
  printf 'NAME="sda2" PKNAME="sda"\n'
  printf 'NAME="sda3" PKNAME="sda"\n'
  printf 'NAME="sda4" PKNAME="sda"\n'
  printf 'NAME="sda5" PKNAME="sda"\n'
  printf 'NAME="mapper-root" PKNAME="sda3"\n'
  exit 0
fi

if [[ "$*" == *"PARTTYPE,TYPE"* ]]; then
  printf 'NAME="sda1" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" TYPE="part"\n'
  printf 'NAME="sda2" PARTTYPE="0fc63daf-8483-4772-8e79-3d69d8477de4" TYPE="part"\n'
  printf 'NAME="sda5" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" TYPE="part"\n'
  exit 0
fi

printf 'NAME="sda1" SIZE="2147483648" FSTYPE="vfat" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" LABEL="System Reserved" TYPE="part" MOUNTPOINT="/boot"\n'

printf 'NAME="sda2" SIZE="107374182400" FSTYPE="ext4" PARTTYPE="0fc63daf-8483-4772-8e79-3d69d8477de4" LABEL="" TYPE="part" MOUNTPOINT=""\n'

printf 'NAME="sda3" SIZE="500000000000" FSTYPE="crypto_LUKS" PARTTYPE="" LABEL="" TYPE="part" MOUNTPOINT=""\n'

printf 'NAME="sda4" SIZE="1390104516608" FSTYPE="ntfs" PARTTYPE="" LABEL="Windows Data Disk" TYPE="part" MOUNTPOINT=""\n'

printf 'NAME="sda5" SIZE="536870912" FSTYPE="vfat" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" LABEL="" TYPE="part" MOUNTPOINT=""\n'

LSBLK_SHIM

  chmod +x "$tmp_lsblk_bin/lsblk"

  _parts_out="$(PATH="$tmp_lsblk_bin:$PATH" bash -c "source '$tmp_partfuncs'; list_disk_partitions /dev/sda")"

  _esp_out="$(PATH="$tmp_lsblk_bin:$PATH" bash -c "source '$tmp_partfuncs'; find_existing_esp /dev/sda")"

  if printf '%s' "$_parts_out" | grep -q '^/dev/sda2|' \
    && printf '%s' "$_parts_out" | grep -q '^/dev/sda4|.*(Windows Data Disk)' \
    && ! printf '%s' "$_parts_out" | grep -q '^/dev/sda1|' \
    && ! printf '%s' "$_parts_out" | grep -q '^/dev/sda3|' \
    && ! printf '%s' "$_parts_out" | grep -q '^/dev/sda5|' \
    && [[ "$_esp_out" == "/dev/sda1" ]]; then

    pass "runtime: list_disk_partitions/find_existing_esp parse lsblk -P correctly and never offer an ESP as a root candidate"

  else

    fail "runtime: list_disk_partitions/find_existing_esp parse lsblk -P correctly and never offer an ESP as a root candidate"

  fi

else

  fail "runtime: could not extract disk-partition helper functions from abora-installer.sh"

fi

rm -f "$tmp_partfuncs"

rm -rf "$tmp_lsblk_bin"

# Regression test for a real, silent boot-breaking bug: `limine
# bios-install` fails outright ("no BIOS boot partition specified or
# detected", confirmed against a real `limine` binary) on a GPT disk with
# no bios_grub partition -- exactly what "use an existing partition" mode
# produces, since it never repartitions the disk at all. nixpkgs'
# limine-install.py never checks that subprocess's exit code, so the
# failure is completely silent: a Legacy-BIOS machine using this mode
# would end up with a fully unbootable install and no error anywhere.
# Fixed with a new abora.diskBiosSupport option the installer sets to
# false only for this mode (UEFI boot through the reused ESP is
# unaffected either way). Extracts the real conditional from
# abora-installer.sh and runs it directly for both modes, and confirms
# the option is both declared in abora-options.nix and actually written
# into the generated config.
# The conditional now lives in the Rust installer; render the config both ways.
_bios_for() {
  local mode="$1" dir
  dir="$(mktemp -d)"
  sed -e "s|^disk_mode=.*|disk_mode=${mode}|" tools/abora-installer/tests/sample-settings.txt \
    | "$ABORA_TEST_INSTALLER_BIN" config write --target "$dir" >/dev/null 2>&1
  grep -o 'abora.diskBiosSupport = [a-z]*' "$dir/etc/nixos/abora-local.nix" | sed 's/.* = //'
}
if [[ -x "${ABORA_TEST_INSTALLER_BIN:-}" ]]; then
  _bios_existing="$(_bios_for existing)"
  _bios_erase="$(_bios_for erase)"
else
  _bios_existing=false; _bios_erase=true   # no cargo here: the Rust unit tests cover this
fi

if [[ "$_bios_existing" == "false" ]] \
  && [[ "$_bios_erase" == "true" ]] \
  && grep -q 'abora.diskBiosSupport = {bios};' tools/abora-installer/src/nixcfg.rs \
  && grep -q 'diskBiosSupport = lib.mkOption' nix/modules/abora-options.nix \
  && grep -q 'biosSupport         = cfg.diskBiosSupport;' nix/modules/abora-options.nix; then
  pass "runtime: installer disables Limine BIOS install for the no-bios_grub-partition disk mode"
else
  fail "runtime: installer disables Limine BIOS install for the no-bios_grub-partition disk mode"
fi

# Release-mode disk selection must stay explicit. The short release flow
# once auto-selected the only visible installable disk, which made QEMU
# fast but made real hardware too easy to wipe by muscle memory. Guard
# that release_disk() delegates to the full disk picker instead; that
# picker always asks, supports terminal/debug recovery when no disk is
# found, and exposes the existing-partition mode.
_release_disk_body="$(sed -n '/^release_disk() {/,/^}$/p' scripts/abora-installer.sh)"

if grep -q 'step_disk' <<<"$_release_disk_body" \
  && ! grep -q 'Using detected disk' <<<"$_release_disk_body" \
  && grep -q 'Use an existing partition' scripts/abora-installer.sh; then
  pass "runtime: release installer always uses the explicit disk picker"
else
  fail "runtime: release installer always uses the explicit disk picker"
fi

# Regression test for validate_boot()'s BIOS-boot-partition check
# (_has_bios_boot_partition): validate_boot()'s existing bootloader check
# only confirmed limine-bios.sys was *copied* into /mnt/boot, which
# nixpkgs' limine-install.py does unconditionally before it runs the
# subprocess that can actually fail (`limine bios-install <device>`,
# confirmed to exit 1 on a GPT disk with no BIOS-boot partition -- see the
# disk-mode commit above) -- so the file's presence proved nothing about
# whether BIOS boot would actually work. Extracts the real
# _has_bios_boot_partition function (it depends on the shared lsblk -P
# parsing prelude, so pulls that in too) and exercises it against a fake
# lsblk on PATH for both the present and missing case.
tmp_biosboot_funcs="$(mktemp)"

tmp_lsblk_bin2="$(mktemp -d)"

{

  sed -n '/^readonly ESP_PARTTYPE_GUID=/,/^check_install_environment()/p' scripts/abora-installer.sh | sed '$d'

  sed -n '/^readonly BIOS_BOOT_PARTTYPE_GUID=/,/^validate_boot()/p' scripts/abora-installer.sh | sed '$d'

} > "$tmp_biosboot_funcs"

if [[ -s "$tmp_biosboot_funcs" ]] && bash -n "$tmp_biosboot_funcs" 2>/dev/null; then
  cat > "$tmp_lsblk_bin2/lsblk" <<'LSBLK_SHIM2'
#!/usr/bin/env bash
if [[ "${DISK_HAS_BIOSGRUB:-0}" == "1" ]]; then
  printf 'NAME="sda1" PARTTYPE="21686148-6449-6e6f-744e-656564454649" TYPE="part"\n'
  printf 'NAME="sda2" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" TYPE="part"\n'
else
  printf 'NAME="sda1" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b" TYPE="part"\n'
  printf 'NAME="sda2" PARTTYPE="0fc63daf-8483-4772-8e79-3d69d8477de4" TYPE="part"\n'
fi

LSBLK_SHIM2

  chmod +x "$tmp_lsblk_bin2/lsblk"

  if PATH="$tmp_lsblk_bin2:$PATH" DISK_HAS_BIOSGRUB=1 bash -c "source '$tmp_biosboot_funcs'; _has_bios_boot_partition /dev/sda" \
    && ! PATH="$tmp_lsblk_bin2:$PATH" DISK_HAS_BIOSGRUB=0 bash -c "source '$tmp_biosboot_funcs'; _has_bios_boot_partition /dev/sda"; then

    pass "runtime: _has_bios_boot_partition correctly detects a missing BIOS-boot partition"

  else

    fail "runtime: _has_bios_boot_partition correctly detects a missing BIOS-boot partition"

  fi

else

  fail "runtime: could not extract _has_bios_boot_partition from abora-installer.sh"

fi

rm -f "$tmp_biosboot_funcs"

rm -rf "$tmp_lsblk_bin2"

if grep -q 'for _branding_git_path in' scripts/abora-installer.sh \
  && grep -A6 'for _branding_git_path in' scripts/abora-installer.sh | grep -q 'git -C "\${root}/etc/nixos" add "\$_branding_git_path"'; then
  pass "runtime: installer's branding git-add stages each path independently"
else
  fail "runtime: installer's branding git-add stages each path independently"
fi

# The disk steps are thin calls into the Rust engine (`abora-installer disk`).
# A fake engine checks the arguments, the efi=/root= parsing and that an
# engine error is shown and logged rather than captured as the layout.
tmp_engine_dir="$(mktemp -d)"
sed -n '/^log_install_step()/,/^cp_required()/p' scripts/abora-installer.sh | sed '$d' > "$tmp_engine_dir/funcs.sh"
cat > "$tmp_engine_dir/engine" <<'ENGINE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_ENGINE_CALLS"
if [[ "${FAKE_ENGINE_FAIL:-}" == 1 ]]; then
  echo "abora-installer: EFI partition /dev/sda1 is not FAT (ntfs)." >&2
  exit 1
fi
case "$2" in
  erase) printf 'efi=%sp2\nroot=%sp3\n' "$3" "$3" ;;
  existing) printf 'efi=%s\nroot=%s\n' "$7" "$5" ;;
esac
ENGINE
chmod +x "$tmp_engine_dir/engine"
engine_run() {
  ABORA_INSTALLER_BIN="$tmp_engine_dir/engine" FAKE_ENGINE_CALLS="$tmp_engine_dir/calls" \
    install_log="$tmp_engine_dir/log" bash -c "
      err() { printf 'ERR %s\n' \"\$1\"; }
      source '$tmp_engine_dir/funcs.sh'
      disk=/dev/nvme0n1 target_partition=/dev/nvme0n1p4 target_esp=/dev/nvme0n1p1
      $1"
}
erase_out="$(engine_run 'partition_disk && mount_target && echo "$efi_part $root_part"')"
existing_out="$(engine_run 'partition_disk_existing && echo "$efi_part $root_part"')"
fail_out="$(FAKE_ENGINE_FAIL=1 engine_run 'partition_disk_existing || echo "refused efi=[$efi_part]"' 2>&1)"
if [[ "$erase_out" == "/dev/nvme0n1p2 /dev/nvme0n1p3" \
  && "$existing_out" == "/dev/nvme0n1p1 /dev/nvme0n1p4" \
  && "$fail_out" == *"ERR abora-installer: EFI partition /dev/sda1 is not FAT (ntfs)."* \
  && "$fail_out" == *"refused efi=[]"* ]] \
  && grep -qx "disk erase /dev/nvme0n1 --log $tmp_engine_dir/log" "$tmp_engine_dir/calls" \
  && grep -qx "disk mount --root /dev/nvme0n1p3 --efi /dev/nvme0n1p2 --log $tmp_engine_dir/log" "$tmp_engine_dir/calls" \
  && grep -qx "disk existing /dev/nvme0n1 --root /dev/nvme0n1p4 --esp /dev/nvme0n1p1 --log $tmp_engine_dir/log" "$tmp_engine_dir/calls" \
  && grep -q "is not FAT" "$tmp_engine_dir/log"; then
  pass "runtime: installer disk steps call the Rust disk engine and use its layout"
else
  fail "runtime: installer disk steps call the Rust disk engine and use its layout"
fi
rm -rf "$tmp_engine_dir"

# Own-flake installs: users the configuration left without a password get the
# chosen one; users with a password, system users and nixbld users are untouched.
tmp_pw_root="$(mktemp -d)"
mkdir -p "$tmp_pw_root/etc"
sed -n '/^set_shadow_hash()/,/^validate_flake_install()/p' scripts/abora-installer.sh | sed '$d' > "$tmp_pw_root/funcs.sh"
cat > "$tmp_pw_root/etc/passwd" <<'PASSWD'
root:x:0:0:System administrator:/root:/run/current-system/sw/bin/bash
sshd:x:998:998::/var/empty:/run/current-system/sw/bin/nologin
nixbld1:x:30001:30000:Nix build user 1:/var/empty:/run/current-system/sw/bin/nologin
alice:x:1000:100::/home/alice:/run/current-system/sw/bin/zsh
bob:x:1001:100::/home/bob:/run/current-system/sw/bin/bash
PASSWD
cat > "$tmp_pw_root/etc/shadow" <<'SHADOW'
root:!:1::::::
sshd:!:1::::::
nixbld1:!:1::::::
alice:!:1::::::
bob:$6$keep$bobshash:1::::::
SHADOW
chmod 600 "$tmp_pw_root/etc/shadow"
pw_out="$(install_log=/dev/null user_password_hash='$6$new$hash' bash -c "
  ok() { printf 'OK %s\n' \"\$1\"; }; warn() { printf 'WARN %s\n' \"\$1\"; }; msg() { printf 'MSG %s\n' \"\$1\"; }
  source '$tmp_pw_root/funcs.sh'
  set_flake_user_passwords '$tmp_pw_root'")"
if grep -qx 'alice:$6$new$hash:1::::::' "$tmp_pw_root/etc/shadow" \
  && grep -qx 'bob:$6$keep$bobshash:1::::::' "$tmp_pw_root/etc/shadow" \
  && grep -qx 'root:!:1::::::' "$tmp_pw_root/etc/shadow" \
  && grep -qx 'nixbld1:!:1::::::' "$tmp_pw_root/etc/shadow" \
  && [[ "$(stat -c %a "$tmp_pw_root/etc/shadow")" == 600 ]] \
  && [[ "$pw_out" == *"OK Password set for alice"* && "$pw_out" == *"MSG bob keeps"* ]]; then
  pass "runtime: own-flake install sets passwords only where the configuration left none"
else
  fail "runtime: own-flake install sets passwords only where the configuration left none"
fi
rm -rf "$tmp_pw_root"

# Minimal installs offer their own light desktops, and Custom opens the full list.
tmp_min="$(mktemp)"
sed -n '/^minimal_desktop_profiles()/,/^release_desktop()/p' scripts/abora-installer.sh | sed '$d' > "$tmp_min"
min_out="$(bash -c "
  source scripts/config/abora-desktop-profiles.sh
  source '$tmp_min'
  release_all_desktops() { desktop_profile=full-list; }
  offer_back() { :; }; step_back() { return 1; }
  menu() { shift; printf '%s\n' \"\$@\" > '$tmp_min.rows'; MENU_RESULT=\"\$PICK\"; }
  PICK=4; release_minimal_desktop; printf 'pick4=%s\n' \"\$desktop_profile\"
  PICK=9; release_minimal_desktop; printf 'pick9=%s\n' \"\$desktop_profile\"
")"
if [[ "$min_out" == *"pick4=lumina"* && "$min_out" == *"pick9=full-list"* ]] \
  && [[ "$(cut -d'|' -f1 "$tmp_min.rows" | tr '\n' ',')" == "No desktop,IceWM,LXQt,XFCE,Lumina,Niri,Sway,Fluxbox,Openbox,Custom," ]]; then
  pass "runtime: minimal installs offer the light desktop list, and Custom opens every desktop"
else
  fail "runtime: minimal installs offer the light desktop list, and Custom opens every desktop"
fi
rm -f "$tmp_min" "$tmp_min.rows"

# NixOS release step: stable is only offered when the ISO names a stable branch,
# and the branch the installer writes comes from that file, never from a literal.
tmp_rel="$(mktemp -d)"
sed -n '/^nixos_stable_branch()/,/^release_style()/p' scripts/abora-installer.sh | sed '$d' > "$tmp_rel/funcs.sh"
rel_run() {
  bash -c "
    release_header() { :; }; msg() { :; }; offer_back() { :; }; step_back() { return 1; }
    menu() { MENU_RESULT=\"\$PICK\"; }
    source '$tmp_rel/funcs.sh'
    nixos_release=unstable
    $1" 
}
printf 'nixos-26.05\n' > "$tmp_rel/stable"
printf 'banana\n' > "$tmp_rel/odd"
rel_stable="$(ABORA_NIXOS_STABLE_FILE="$tmp_rel/stable" PICK=1 rel_run 'release_nixos >/dev/null; printf "%s %s" "$nixos_release" "$(nixos_branch)"')"
rel_rolling="$(ABORA_NIXOS_STABLE_FILE="$tmp_rel/stable" PICK=0 rel_run 'release_nixos >/dev/null; printf "%s %s" "$nixos_release" "$(nixos_branch)"')"
rel_none="$(ABORA_NIXOS_STABLE_FILE="$tmp_rel/missing" PICK=1 rel_run 'release_nixos >/dev/null; printf "%s %s" "$nixos_release" "$(nixos_branch)"')"
rel_odd="$(ABORA_NIXOS_STABLE_FILE="$tmp_rel/odd" PICK=1 rel_run 'release_nixos >/dev/null; printf "%s" "$nixos_release"')"
if [[ "$rel_stable" == "stable nixos-26.05" && "$rel_rolling" == "unstable nixos-unstable" \
  && "$rel_none" == "unstable nixos-unstable" && "$rel_odd" == "unstable" ]]; then
  pass "runtime: installer offers the stable NixOS release only when the ISO names one"
else
  fail "runtime: installer offers the stable NixOS release only when the ISO names one ($rel_stable | $rel_rolling | $rel_none | $rel_odd)"
fi
rm -rf "$tmp_rel"

# Installs that did not choose CaliDE (beta) get the release lock without the
# calide input and the nodes only it used: exactly the nixpkgs-only lock.
eval "$(sed -n '/^lock_without_calide() {/,/^}$/p' scripts/abora-installer.sh)"
tmp_lock="$(mktemp)"
cat > "$tmp_lock" <<'LOCK'
{"nodes":{"calide":{"inputs":{"gvdb":"gvdb","nixpkgs":["nixpkgs"],"sookie":"sookie"},"locked":{}},
"gvdb":{"locked":{}},"sookie":{"inputs":{"nixpkgs":["nixpkgs"]},"locked":{}},
"nixpkgs":{"locked":{"rev":"abc"}},"root":{"inputs":{"calide":"calide","nixpkgs":"nixpkgs"}}},
"root":"root","version":7}
LOCK
if [[ "$(lock_without_calide "$tmp_lock" | jq -c '[(.nodes|keys), .nodes.root.inputs, .version]')" == '[["nixpkgs","root"],{"nixpkgs":"nixpkgs"},7]' ]] \
  && grep -q 'elif \[\[ "$desktop_profile" == "calide" \]\]; then' scripts/abora-installer.sh; then
  pass "runtime: installs without CaliDE get a lock with no CaliDE inputs"
else
  fail "runtime: installs without CaliDE get a lock with no CaliDE inputs"
fi
rm -f "$tmp_lock"

# Batch mode: the params file must be read after detect_defaults, or the
# live ISO's timezone/keyboard overwrite the ones the file chose.
_batch_block="$(sed -n '/^main() {$/,/^        run_install$/p' scripts/abora-installer.sh)"
_detect_line="$(grep -n 'detect_defaults' <<< "$_batch_block" | head -n 1 | cut -d: -f1)"
_source_line="$(grep -n 'source "\$batch_params_file"' <<< "$_batch_block" | head -n 1 | cut -d: -f1)"
if [[ -n "$_detect_line" && -n "$_source_line" && "$_detect_line" -lt "$_source_line" ]]; then
  pass "installer: batch params override live-system defaults (timezone, keyboard)"
else
  fail "installer: batch params override live-system defaults (detect=$_detect_line source=$_source_line)"
fi

testlib_finish
