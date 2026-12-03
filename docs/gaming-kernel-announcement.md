# Try the Abora Gaming Kernel (experimental, Edge only)

The **Abora Gaming Kernel** is now available to try on the Edge channel. It is a CachyOS-patched
Linux kernel (7.3.7), from our fork of xddxdd's nix-cachyos-kernel. It is off unless you turn it on.

**Read this first**

- It has been **tested in a VM, not yet on real hardware**. Don't try it on a machine you can't
  afford to fix.
- Edge is our untested branch. Switching to it brings every other Edge change too, not only this kernel.
- 64-bit Intel and AMD PCs only. No ARM (Abora's ARM
  support is planned for v5.0, which is a long way off).
- AMD and Intel graphics are supported, using the same drivers as the normal kernel.
- **NVIDIA is experimental** and needs a GTX 16-series, RTX 20-series or newer card. Prefer
  `abora.gpu = "nvidia-open"`; with `"nvidia"` your PC compiles the driver module itself. The driver
  files also come from the cache described below.
- Prebuilt kernels come from `cache.lantian.pub`, run by the upstream author. Turning this on means
  your system trusts that cache.

**Turn it on**

1. Switch to Edge and update:

   ```sh
   sudo abora channel set edge
   sudo abora update
   ```

2. Turn it on:

   ```sh
   anix set kernel cachyos
   ```

   (Or add `abora.gaming.enable = true;` and `abora.gaming.kernel = "cachyos";` inside the braces
   in `/etc/nixos/abora-local.nix`.)

   This also turns on Abora's gaming layer, which installs Steam, game launchers and related tools.

3. Build it. The extra options fetch the kernel instead of compiling it on your PC:

   ```sh
   sudo nixos-rebuild boot --flake /etc/nixos#abora \
     --option extra-substituters https://cache.lantian.pub/lantian \
     --option extra-trusted-public-keys lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ=
   ```

4. Reboot, then run `uname -r`. The result should mention `cachyos`.

**If something goes wrong**

Pick the previous generation in the boot menu. Then run `anix set kernel default` (or remove the
`abora.gaming.kernel` line) and run `sudo abora update`.

**Tell us how it went**

Open an issue at https://github.com/AnimatedGTVR/Abora-OS/issues with your CPU, **your GPU (NVIDIA, AMD or Intel, and the model)**, whether it
booted, and anything that broke.
