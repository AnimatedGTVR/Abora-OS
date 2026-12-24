# Abora OS v4.2.5 is out, and Abora 5 Equinox is on the way

Two pieces of news today: an update you can install now, and the plan for what comes next.

> **On Abora 4.1, 4.1.1 or 4.2? Read this first.** Plain `sudo abora update` stops with a GitHub login prompt or
> "Could not resolve an Abora update ref" on these versions. Run these two lines once instead:
>
> ```
> r=$(ls -d /nix/store/*-abora-update-0.1.0/bin/abora-update | head -n 1); echo "$r"
> sudo ABORA_REPO_GIT_URL=https://github.com/AnimatedGTVR/Abora-OS.git ABORA_UPDATE_RESOLVER_BIN="$r" abora update
> ```
>
> The first line should print a path ending in `-abora-update-0.1.0/bin/abora-update`; if it prints nothing,
> [open an issue](https://github.com/AnimatedGTVR/Abora-OS/issues) instead. After this one update, plain
> `sudo abora update` works again. On 4.0, run `sudo abora update` twice.

## Available now: Abora OS v4.2.5

A small update to Solstice:

- **`abora update` works again**: it no longer asks for a GitHub login or fails to find its release resolver,
  and it can fall back to a second update source.
- **The installer has a Back button** on every question, so a wrong pick no longer means starting over.
- **CaliDE (BETA)** is a new optional desktop in the installer. It's a preview, so pick another desktop for a
  system you depend on.
- **Pairo**, a local diagnostics tool, is available as an opt-in testing preview.

Run `sudo abora update` to get it. The full list is in the
[release notes](https://github.com/AnimatedGTVR/Abora-OS/blob/stable/RELEASE_NOTES.md).

## Coming next: Abora 5 Equinox

**Abora 5 Equinox** is our next long-term release. It's a safe, clean NixOS foundation that future releases can
build on without another broad rewrite. Abora 5 gets the longest development cycle of any Abora release so far,
and it ships only when it passes its release gate.

- **Target window:** May–June 2027
- **Release candidates:** 5
- **Release gate checks:** 14

## "Stable" has a definition

It doesn't mean no bug can ever exist. It means Abora 5 ships with no known bug that stops a supported use:
installing, booting, logging in, updating, installing apps, recovering from a failed change, or playing
supported games. The previous LTS must update to Abora 5 without manual repair, and a failed update must roll back
to a system that boots.

## What's in Abora 5

- **grab, with two sources.** grab manages apps from Nixpkgs and Flatpak/Flathub only: no private catalog, no
  silent swaps between providers. When both have a match, it asks. ANIX focuses on configuration, updates,
  generations and recovery.
- **Failures that don't strand you.** The installer, updater, rollback, recovery and diagnostics are tuned
  against what blocks people in practice: lost network, full disks, damaged downloads and interrupted updates.
- **Desktops, including yours.** Official desktops, with MangoWM and River staying, plus a supported way to
  install a community desktop without changing the installer. PancakeDM is in scope; its exact role is still
  being designed.
- **Tested on real workloads.** Steam, Doom through Steam, Zen Browser and packages from both grab sources are
  part of release testing.

## Shell as glue, not as the application

Each part of Abora moves to the language that fits its job, one piece at a time. A new version replaces an old
one only after both run against the same normal and hostile inputs and give the same results.

| Language | Job |
|---|---|
| Rust | Anything privileged or destructive: disks, boot, generations, config writes |
| Zig | Small low-level probes, starting with a shared hardware and system probe (proposed) |
| Go | Networking, diagnostics, CLI and TUI tools |
| Nix | System configuration |
| Shell | Compatibility wrappers, launchers and short glue only |

## The road to Abora 5

1. **RC1, feature complete.** Feature freeze. Installer, updater, ANIX, grab, desktops, PancakeDM, rollback and
   the custom-desktop path.
2. **RC2, hardware and compatibility.** AMD, Intel, NVIDIA, UEFI, BIOS, laptops, networking, audio, suspend,
   gaming and upgrades from the previous LTS.
3. **RC3, stress and recovery.** Interrupted updates, damaged downloads, full disks, lost networking, failed
   services, repeated rebuilds and long-running workloads.
4. **RC4, release rehearsal.** The exact public ISO, checksums, signatures, metadata, clean installs, upgrades
   and documentation through the real pipeline.
5. **RC5, final candidate.** Release-blocking fixes only, then a quiet testing period.

## The release gate

May–June 2027 is a target window. If a use-case-blocking bug remains, the date moves. Abora 5 ships after two
release candidates in a row have no known critical regression and all of these pass:

1. Clean install and boot on UEFI and Legacy BIOS
2. Real hardware on AMD, Intel and NVIDIA
3. The previous LTS updates to Abora 5 without manual repair
4. A failed update rolls back to a bootable generation
5. Every official desktop installs and reaches a usable session during the RC cycle
6. At least half the supported desktops pass on each RC
7. A third-party desktop installs through the custom-desktop path
8. grab installs, updates and removes from Nixpkgs and Flatpak
9. Steam installs and Doom runs
10. Zen Browser installs and runs
11. Network loss, full disks, damaged downloads and interruptions fail safely with useful diagnostics
12. Installer, updater, ANIX, recovery and packages pass stress testing
13. Public ISOs, checksums and signatures verify
14. No known critical or use-case-blocking defect remains

## After Abora 5

One LTS foundation a year, a mid-cycle feature release such as 5.5 around November, and patch releases whenever
security or serious reliability fixes are needed.

**Abora Server** is a separate project built on the Abora 5 LTS foundation, with GNOME, KDE Plasma, XFCE and COSMIC
profiles, Summit, its own new desktop, plus headless and custom-desktop installs. It gets its own release and LTS validation.

## Still being decided

Open questions for Abora 5:

- The built-in desktop list and support tiers
- PancakeDM's role, supported desktops and fallback
- Whether release channels stay `stable` / `edge`
- Minimum CPU, RAM, storage, GPU and firmware requirements
- The migration period for `anix package` commands
- The first Zig component and its interface
- Which features move to 5.5

## Thank you

Thank you to everyone who installed Abora, filed a bug or sent feedback. You're the reason Abora 5 is worth
building carefully. Until it's ready, `sudo abora update` gets you v4.2.5, and you can follow along at
[github.com/AnimatedGTVR/Abora-OS](https://github.com/AnimatedGTVR/Abora-OS).

---

*Plans as of December 2026, from the Abora 5 planning draft. Details may change as they're tested.*
