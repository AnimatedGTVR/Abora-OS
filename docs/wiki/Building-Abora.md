# Building Abora

This page covers local builds for Abora OS.

## Requirements

- Nix with `nix-command` and `flakes`
- QEMU for local VM tests

Not sure your machine has all of that, or want it checked automatically
instead of guessing? Run:

```sh
make doctor
```

It checks git, Nix (installed, flakes/nix-command enabled, daemon actually
reachable), QEMU, free disk space, and OS/architecture, and tells you what
to do about anything missing.

`check-desktops` and the full release preflight also need an importable
nixpkgs source. If Nix is installed but the daemon/store is unavailable, the
desktop matrix will stop before evaluating profiles instead of hanging or
printing a long Nix stack trace. Fix the daemon/store first, or point the
check at a known nixpkgs checkout/source path:

```sh
ABORA_NIXPKGS_PATH=/nix/store/...-source ./scripts/check-desktops.py
```

## Build The Default ISO

```sh
make iso
```

`make iso` builds the default Cosmic edition ISO and copies it into `out/iso/`.

## Build Abora From Source

If you want to compile Abora yourself from a fresh checkout:

```sh
git clone https://github.com/Abora-OS/Abora-OS.git
cd Abora-OS
nix build .#nixosConfigurations.abora.config.system.build.toplevel
```

On older checkouts that do not have the short `abora` flake alias yet, use:

```sh
nix build .#nixosConfigurations.abora-live-cosmic.config.system.build.toplevel
```

The friendly wrapper does the same thing and can clone the checkout for you
when you are not already inside one. It also falls back to the older
`abora-live-cosmic` target automatically if needed:

```sh
./abora build --from-source
```

On an installed Abora system, the same helper is available without `./`:

```sh
abora build --from-source
```

## Adopt Abora On Existing NixOS

To add Abora to a normal NixOS install without reinstalling or wiping `/home`:

```sh
git clone https://github.com/Abora-OS/Abora-OS.git
cd Abora-OS
./abora adopt-nixos
sudo ./abora adopt-nixos --apply
sudo nixos-rebuild test
sudo nixos-rebuild switch
```

The adoption path backs up `/etc/nixos`, imports Abora with
`abora.user.name = null`, and defaults to `abora.desktop = "none"` so existing
users, applications, and desktop settings stay in charge.

## Build The ISO

```sh
make iso
```

`make iso` builds the one universal installer ISO. There are no per-desktop
editions: the installer asks which desktop to install.

When the ISO is built through `sudo`, the builder returns its output
directories to the invoking user. If `ABORA_OUT_DIR` is on a `tmpfs` (such as
`/tmp`), QEMU puts its growing VM disk and logs in persistent user storage
under `~/.local/share/abora/qemu` instead, so the VM image cannot fill `/tmp`.

To test the CaliDE (beta) desktop against a local CaliDE checkout before its
changes are published, override the `calide` input for one build. This does not
change the repository's pinned input:

```sh
ABORA_CALIDE_FLAKE=path:/path/to/CaliDE/DE make iso
```

## Boot The ISO In QEMU

```sh
make qemu
```

For clean install testing, use a fresh disk:

```sh
make qemu-fresh
```

After installing, boot the virtual hard drive without attaching the ISO:

```sh
make qemu-disk
```

For terminal-only QEMU output:

```sh
make qemu-serial
```

If the ISO output directory is not writable, QEMU automatically stores its
VM disk and logs under `~/.local/share/abora/qemu`.

## Build The Full Release Bundle

```sh
make release
```

`make release` builds:

- the universal installer ISO
- the ANIX standalone tarball
- checksums
- release manifest
- generated release notes

## Refresh Only Metadata

```sh
make metadata
```

## Useful Checks

```sh
./scripts/check-scripts.py
./scripts/check-all-files.py
./scripts/check-desktops.py
```

Run `make doctor` first if `check-desktops` cannot find nixpkgs or reports
that the Nix daemon/store is unavailable.
