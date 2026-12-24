#!/usr/bin/env python3
"""Boot the newest Abora ISO, or the installed test disk, in QEMU.

Environment overrides (empty counts as unset):
  ABORA_QEMU_BOOT          iso (default; also live/install) or disk (also installed/hard-drive/harddrive)
  ABORA_QEMU_FRESH=1       delete the test disk first, for a clean install
  ABORA_QEMU_NOGRAPHIC=1   headless: serial console and QEMU monitor in this terminal
  ABORA_QEMU_SERIAL_STDIO=1  keep the window, mirror guest serial output here
  ABORA_QEMU_POINTER       tablet (default; follows the host cursor) or mouse (relative, for games'
                           mouse-look: click the window to capture it, Ctrl+Alt+G releases it)
  ABORA_QEMU_AUDIO         pipewire, pa or none (default: pipewire or pa when the host runs it; graphical only)
  ABORA_QEMU_SSH_PORT      host port forwarded to the VM's SSH server, on 127.0.0.1 only (default 2222;
                           none turns it off; skipped when the port is busy). In the VM run
                           `sudo anix enable openssh && sudo anix apply`, then from the host:
                           ssh -p 2222 <user>@localhost
  ABORA_QEMU_CLIPBOARD     on (default) or off: share the clipboard with the window through QEMU's
                           vdagent. Needs spice-vdagent in the VM (the live ISO has it) and an X11 session.
  ABORA_ISO_PATH           ISO to boot (default: newest *.iso in out/iso or out/)
  ABORA_QEMU_DISK          qcow2 test disk (default out/qemu/abora-qemu.qcow2)
  ABORA_QEMU_DISK_SIZE     size when creating the disk (default 64G)
  ABORA_QEMU_MEMORY_MB     default 4096
  ABORA_QEMU_CPUS          default 4
  ABORA_OUT_DIR, ABORA_ISO_DIR, ABORA_QEMU_DIR, ABORA_LOG_DIR
"""

from __future__ import annotations

import os
import shutil
import signal
import socket
import subprocess
import sys
from pathlib import Path

from abora_release import env, repo_root

INSTALLED_DISK_BYTES = 200 * 1024 * 1024  # an empty qcow2 is ~200 KiB; a real install is far larger
FIRMWARE_DIRS = (
    "/usr/share/OVMF",
    "/usr/share/edk2/x64",
    "/run/current-system/sw/share/OVMF",
    "/nix/var/nix/profiles/system/sw/share/OVMF",
)
BOOT_MODES = {
    **dict.fromkeys(("iso", "live", "install"), "iso"),
    **dict.fromkeys(("disk", "installed", "hard-drive", "harddrive"), "disk"),
}


def note(*lines: str) -> None:
    for line in lines:
        print(line, file=sys.stderr, flush=True)


def newest_iso(*directories: Path) -> Path | None:
    candidates = []
    for directory in directories:
        try:
            entries = list(directory.iterdir())
        except OSError:
            continue
        for path in entries:
            if path.name.endswith(".iso") and path.is_file() and not path.is_symlink():
                candidates.append((path.stat().st_mtime_ns, str(path)))
    return Path(max(candidates)[1]) if candidates else None


def xorriso_extract(iso: Path, inner: str, target: Path) -> None:
    subprocess.run(
        ["xorriso", "-indev", str(iso), "-osirrox", "on", "-extract", inner, str(target)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def free_local_port(requested: str | None) -> int | None:
    """The SSH forward port, or None when turned off or already taken."""
    value = (requested or "2222").strip().lower()
    if value in ("none", "off", "0", "no"):
        return None
    if not value.isdigit() or not 1 <= int(value) <= 65535:
        raise ValueError(value)
    port = int(value)
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        try:
            probe.bind(("127.0.0.1", port))
        except OSError:
            note(f"  Note: port {port} is in use (another VM?); SSH forwarding is off for this VM.")
            return None
    return port


def host_audio_backend(requested: str | None) -> str | None:
    """The QEMU audio backend for the host's sound server, or None for a silent VM."""
    if requested:
        return None if requested == "none" else requested
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")
    if (runtime / "pipewire-0").exists():
        return "pipewire"
    if (runtime / "pulse" / "native").exists():
        return "pa"
    return None


def serial_boot_entry(cfg: Path) -> tuple[str, str, str]:
    """LINUX/INITRD/APPEND of the `LABEL boot-serial` block in isolinux.cfg."""
    kernel = initrd = append = ""
    if not cfg.is_file():
        return kernel, initrd, append
    in_block = False
    for line in cfg.read_text(encoding="utf-8", errors="replace").splitlines():
        if line == "LABEL boot-serial":
            in_block = True
            continue
        if in_block:
            if line.startswith("LABEL "):
                break
            if line.startswith("LINUX "):
                kernel = line[len("LINUX "):]
            elif line.startswith("INITRD "):
                initrd = line[len("INITRD "):]
            elif line.startswith("APPEND "):
                append = line[len("APPEND "):]
    return kernel, initrd, append


def has_gtk_display() -> bool:
    probe = subprocess.run(["qemu-system-x86_64", "-display", "gtk,help"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if probe.returncode == 0:
        return True
    listing = subprocess.run(["qemu-system-x86_64", "-display", "help"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return any(line.startswith("gtk") for line in listing.stdout.splitlines())


def filesystem_type(path: Path) -> str:
    """Return the filesystem containing path, or an empty string if unknown."""
    if not shutil.which("findmnt"):
        return ""
    result = subprocess.run(
        ["findmnt", "-n", "-o", "FSTYPE", "--target", str(path)],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    return result.stdout.strip() if result.returncode == 0 else ""


def main() -> int:
    repo = repo_root(__file__)
    out_dir = Path(env("ABORA_OUT_DIR") or repo / "out")
    iso_dir = Path(env("ABORA_ISO_DIR") or out_dir / "iso")
    qemu_dir = Path(env("ABORA_QEMU_DIR") or out_dir / "qemu")
    log_dir = Path(env("ABORA_LOG_DIR") or out_dir / "logs")
    iso_path = env("ABORA_ISO_PATH")
    disk_path = Path(env("ABORA_QEMU_DISK") or qemu_dir / "abora-qemu.qcow2")
    memory_mb = env("ABORA_QEMU_MEMORY_MB") or "4096"
    cpu_count = env("ABORA_QEMU_CPUS") or "4"
    disk_size = env("ABORA_QEMU_DISK_SIZE") or "64G"
    requested_boot = env("ABORA_QEMU_BOOT") or "iso"
    nographic = env("ABORA_QEMU_NOGRAPHIC") == "1"
    fresh = env("ABORA_QEMU_FRESH") == "1"
    serial_stdio = env("ABORA_QEMU_SERIAL_STDIO") == "1"

    # A qcow2 disk can grow to tens of GiB during a NixOS installation. Host
    # /tmp is often a much smaller tmpfs; exhausting it can turn guest writes
    # into disk errors and leave the target filesystem read-only. Keep the VM
    # disk and logs in persistent per-user storage when the selected output
    # root is tmpfs, unless the caller explicitly selected QEMU/log directories.
    if (
        not env("ABORA_QEMU_DIR")
        and not env("ABORA_LOG_DIR")
        and filesystem_type(out_dir) == "tmpfs"
    ):
        persistent = Path.home() / ".local" / "share" / "abora" / "qemu"
        qemu_dir, log_dir = persistent / "disks", persistent / "logs"
        if not env("ABORA_QEMU_DISK"):
            disk_path = qemu_dir / "abora-qemu.qcow2"
        note(f"QEMU output is on tmpfs; keeping the VM disk and logs in {persistent}.")

    for tool in ("qemu-system-x86_64", "qemu-img"):
        if not shutil.which(tool):
            note(f"{tool} is required. Install qemu on your host.")
            return 1

    boot_mode = BOOT_MODES.get(requested_boot)
    if boot_mode is None:
        note(f"Invalid ABORA_QEMU_BOOT: {requested_boot} (use iso or disk).")
        return 1

    if boot_mode == "iso" and not iso_path:
        latest = newest_iso(iso_dir, out_dir)
        if latest is None:
            note(f"No ISO found in {out_dir}. Build one first with `make iso` or set ABORA_ISO_PATH.")
            return 1
        iso_path = str(latest)
    if boot_mode == "iso" and not Path(iso_path).is_file():
        note(f"ISO not found: {iso_path}")
        return 1

    try:
        for directory in (out_dir, iso_dir):
            directory.mkdir(parents=True, exist_ok=True)
        qemu_dir.mkdir(parents=True, exist_ok=True)
        log_dir.mkdir(parents=True, exist_ok=True)
    except PermissionError as exc:
        if env("ABORA_QEMU_DIR") or env("ABORA_LOG_DIR"):
            note(f"Cannot create QEMU output directory: {exc}")
            return 1
        # An ISO built with sudo may leave out/ owned by root. Keep the ISO
        # readable there, but put the VM disk and logs in user-owned storage.
        fallback = Path.home() / ".local" / "share" / "abora" / "qemu"
        qemu_dir, log_dir = fallback / "disks", fallback / "logs"
        if not env("ABORA_QEMU_DISK"):
            disk_path = qemu_dir / "abora-qemu.qcow2"
        try:
            qemu_dir.mkdir(parents=True, exist_ok=True)
            log_dir.mkdir(parents=True, exist_ok=True)
        except OSError as fallback_exc:
            note(f"Cannot create fallback QEMU output directories: {fallback_exc}")
            return 1
        note(f"QEMU output directory is not writable; using {fallback}.")

    # Fresh disk: wipe the old image so installation starts clean.
    if fresh and disk_path.is_file():
        print("  Removing old disk image for fresh start…", flush=True)
        disk_path.unlink()
    if not disk_path.is_file():
        created = subprocess.run(["qemu-img", "create", "-f", "qcow2", str(disk_path), disk_size], stdout=subprocess.DEVNULL)
        if created.returncode != 0:
            return created.returncode

    # Auto-switch to disk boot when the qcow2 is large enough to hold a real
    # installation, so "make qemu" works after installing without having to
    # remember "make qemu-disk".
    if boot_mode == "iso" and disk_path.is_file():
        disk_bytes = disk_path.stat().st_size
        if disk_bytes > INSTALLED_DISK_BYTES:
            print(f"  Found existing installation on {disk_path} ({disk_bytes // 1073741824} GiB) — booting disk.")
            print("  Use 'make qemu-fresh' to wipe and reinstall from scratch.", flush=True)
            boot_mode = "disk"

    try:
        ssh_port = free_local_port(env("ABORA_QEMU_SSH_PORT"))
    except ValueError as bad:
        note(f"Invalid ABORA_QEMU_SSH_PORT: {bad} (use a port number or none).")
        return 1
    netdev = "user,id=n1" + (f",hostfwd=tcp:127.0.0.1:{ssh_port}-:22" if ssh_port else "")

    args = [
        "-m", memory_mb,
        "-smp", cpu_count,
        "-drive", f"file={disk_path},format=qcow2,if=virtio",
        "-netdev", netdev,
        "-device", "virtio-net-pci,netdev=n1",
    ]

    kvm = Path("/dev/kvm")
    if kvm.is_char_device() and os.access(kvm, os.R_OK | os.W_OK):
        args += ["-enable-kvm", "-cpu", "host"]
    else:
        note("  Note: /dev/kvm not available — running without hardware acceleration (slow).")
        args += ["-cpu", "qemu64"]

    # UEFI firmware (optional — mirrors real hardware better).
    # Debian/Ubuntu (and Pop!_OS) ship only the 4M variants, so try both suffixes in each directory.
    firmware_code = firmware_vars = None
    for d in FIRMWARE_DIRS:
        for suffix in ("", "_4M"):
            code, vars_ = Path(d) / f"OVMF_CODE{suffix}.fd", Path(d) / f"OVMF_VARS{suffix}.fd"
            if code.is_file() and vars_.is_file():
                firmware_code, firmware_vars = code, vars_
                break
        if firmware_code is not None:
            break
    if firmware_code is not None and firmware_vars is not None:
        # Named after the source so a 2M vars copy never pairs with 4M code.
        vars_copy = qemu_dir / firmware_vars.name
        if not vars_copy.is_file():
            shutil.copyfile(firmware_vars, vars_copy)
        args += [
            "-drive", f"if=pflash,format=raw,readonly=on,file={firmware_code}",
            "-drive", f"if=pflash,format=raw,file={vars_copy}",
        ]

    # When serial output is requested, the ISO's default ISOLINUX label has no
    # console=ttyS0, and its "Serial console" entry can't be picked from the
    # QEMU command line: the guest boots but stays silent, which looks exactly
    # like a hang. Boot that entry's kernel/initrd/append directly instead;
    # root=fstab still resolves against the attached CD-ROM.
    want_serial = boot_mode == "iso" and (nographic or serial_stdio)
    if want_serial and not shutil.which("xorriso"):
        note(
            "  Note: xorriso not found; cannot extract the ISO's serial-console boot entry.",
            "  Falling back to the normal boot menu (guest serial output may be silent).",
        )
        want_serial = False

    if want_serial:
        serial_dir = qemu_dir / "serial-boot"
        serial_dir.mkdir(parents=True, exist_ok=True)
        cfg = serial_dir / "isolinux.cfg"
        cfg.unlink(missing_ok=True)
        xorriso_extract(Path(iso_path), "/isolinux/isolinux.cfg", cfg)
        kernel_rel, initrd_rel, append = serial_boot_entry(cfg)

        kernel, initrd = serial_dir / "vmlinuz", serial_dir / "initrd"
        if kernel_rel and initrd_rel and append:
            xorriso_extract(Path(iso_path), f"/{kernel_rel}", kernel)
            xorriso_extract(Path(iso_path), f"/{initrd_rel}", initrd)
        if kernel_rel and initrd_rel and append and kernel.is_file() and initrd.is_file():
            args += ["-kernel", str(kernel), "-initrd", str(initrd), "-append", append, "-cdrom", iso_path]
        else:
            note(
                "  Note: could not extract the ISO's serial-console boot entry;",
                "  falling back to the normal boot menu (guest serial output may be silent).",
            )
            want_serial = False

    if not want_serial:
        if boot_mode == "iso":
            # order=c: the disk stays the default for warm reboots; once=d: CD-ROM for this cold boot only.
            args += ["-boot", "order=c,once=d", "-cdrom", iso_path]
        else:
            args += ["-boot", "order=c"]

    serial_log = log_dir / "abora-serial.log"
    if nographic:
        args += ["-nographic", "-serial", "mon:stdio"]
    else:
        args += ["-display", "gtk,show-cursor=on,grab-on-hover=off" if has_gtk_display() else "sdl,grab-on-hover=off"]
        # A tablet reports absolute positions, which games can't use for mouse-look.
        pointer = env("ABORA_QEMU_POINTER") or "tablet"
        if pointer not in ("tablet", "mouse"):
            note(f"Invalid ABORA_QEMU_POINTER: {pointer} (use tablet or mouse).")
            return 1
        args += ["-vga", "virtio", "-usb", "-device", "usb-tablet" if pointer == "tablet" else "usb-mouse"]
        audio = host_audio_backend(env("ABORA_QEMU_AUDIO"))
        if audio:
            # An HDA card wired to the host's sound server, so games and media play sound.
            args += ["-audiodev", f"{audio},id=snd0", "-device", "intel-hda", "-device", "hda-duplex,audiodev=snd0"]
        clipboard = (env("ABORA_QEMU_CLIPBOARD") or "on").lower()
        if clipboard not in ("on", "off"):
            note(f"Invalid ABORA_QEMU_CLIPBOARD: {clipboard} (use on or off).")
            return 1
        if clipboard == "on":
            # Copy/paste between the host and the window, through the guest's spice-vdagent.
            args += [
                "-chardev", "qemu-vdagent,id=vdagent,name=vdagent,clipboard=on",
                "-device", "virtio-serial-pci",
                "-device", "virtserialport,chardev=vdagent,name=com.redhat.spice.0",
            ]
        args += ["-serial", "stdio" if serial_stdio else f"file:{serial_log}"]

    if boot_mode == "iso":
        print("Booting Abora installer ISO in QEMU:")
        print(f"  ISO:  {iso_path}")
    else:
        print("Booting installed Abora disk in QEMU:")
    print(f"  Disk: {disk_path}")
    if not nographic and not serial_stdio:
        print(f"  Serial log: {serial_log}")
    if serial_stdio and not nographic:
        print("  Serial: live output mirrored into this terminal")
    if ssh_port:
        print(f"  SSH:  ssh -p {ssh_port} <user>@localhost  (first, in the VM: sudo anix enable openssh && sudo anix apply)")
    if not nographic and (env("ABORA_QEMU_POINTER") or "tablet") == "mouse":
        print("  Mouse: click the window to capture it for games; Ctrl+Alt+G releases it.")
    print("  Close the QEMU window or press Ctrl+C here to stop the VM.")
    print("", flush=True)

    process = subprocess.Popen(["qemu-system-x86_64", *args])
    try:
        status = process.wait()
    except KeyboardInterrupt:
        # QEMU gets the same Ctrl+C from the terminal; wait for it to exit.
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        process.wait()
        print()
        print("QEMU stopped.")
        return 0

    if status in (0, 130, -signal.SIGINT):
        print("QEMU stopped.")
        return 0
    code = status if status >= 0 else 128 - status
    note(f"QEMU exited with status {code}.")
    return code


if __name__ == "__main__":
    sys.exit(main())
