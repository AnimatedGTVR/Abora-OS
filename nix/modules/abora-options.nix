{ lib, pkgs, config, ... }:
# ── Abora OS options module ───────────────────────────────────────────────────
# Provides the abora.* option namespace so abora-local.nix can be written
# as simple key-value pairs rather than raw NixOS expressions.
#
# This module is safe to import on older installs: it does nothing unless
# abora.user.name is set.
let
  cfg = config.abora;
  active = cfg.user.name != null;
  cachyKernel = cfg.gaming.enable && cfg.gaming.kernel == "cachyos";
  # The Abora Gaming Kernel, pinned to a revision upstream has already built, so it comes from
  # the binary cache instead of compiling here. Its own nixpkgs is used on purpose: overriding
  # it misses the cache and can mismatch the patches. nix/modules/anix.nix carries the same pin
  # for ANIX-only systems; make check keeps the two equal.
  gamingKernelPackages =
    (builtins.getFlake "github:XenoTechWorks/abora-gaming-kernel/c456a529bb2c3af6540257dbb1e56228dd5bdaeb")
      .legacyPackages.x86_64-linux.linuxPackages-cachyos-latest;
  wallpaperDir =
    if builtins.pathExists ./wallpapers then ./wallpapers
    else if builtins.pathExists ../../assets/wallpapers/collection then ../../assets/wallpapers/collection
    else throw "Abora wallpaper assets are missing; expected ./wallpapers or ../../assets/wallpapers/collection";
  bundledWallpaperNames = [
    "alpine-glacier.jpg"
    "tannheimer-mountains.jpg"
    "titlis-alps.jpg"
    "aurora-lofoten.jpg"
  ];
  discoveredWallpaperNames =
    builtins.attrNames (builtins.readDir wallpaperDir);
  wallpaperNames =
    lib.unique (bundledWallpaperNames ++ discoveredWallpaperNames);
  defaultWallpaperPath = "/run/current-system/sw/share/backgrounds/abora/${cfg.wallpaper}";

  desktopLabel = {
    none         = "No desktop";
    gnome        = "GNOME";
    plasma       = "Plasma";
    hyprland     = "Hyprland";
    sway         = "Sway";
    xfce         = "XFCE";
    cinnamon     = "Cinnamon";
    mate         = "MATE";
    budgie       = "Budgie";
    lxqt         = "LXQt";
    pantheon     = "Pantheon";
    i3           = "i3";
    awesome      = "AwesomeWM";
    openbox      = "Openbox";
    niri         = "Niri";
    river        = "River";
    qtile        = "Qtile";
    bspwm        = "BSPWM";
    fluxbox      = "Fluxbox";
    icewm        = "IceWM";
    herbstluftwm = "Herbstluftwm";
    lumina       = "Lumina";
    cosmic       = "COSMIC";
    mangowm      = "MangoWM";
  }.${cfg.desktop} or "Abora";

in
{
  imports = import ./desktops/default.nix;

  options.abora = {
    # ── Identity ────────────────────────────────────────────────────────────

    hostname = lib.mkOption {
      type    = lib.types.str;
      default = "abora";
      description = "The machine hostname.";
    };

    locale = lib.mkOption {
      type    = lib.types.str;
      default = "en_US.UTF-8";
      example = "de_DE.UTF-8";
      description = "System locale (e.g. en_US.UTF-8, de_DE.UTF-8, fr_FR.UTF-8).";
    };

    timezone = lib.mkOption {
      type    = lib.types.str;
      default = "UTC";
      example = "America/New_York";
      description = "System timezone (see /usr/share/zoneinfo for valid values).";
    };

    keyboard = {
      console = lib.mkOption {
        type    = lib.types.str;
        default = "us";
        description = "Console keymap used in TTYs (e.g. us, de, fr).";
      };
      xkb = lib.mkOption {
        type    = lib.types.str;
        default = "us";
        description = "X11/Wayland keyboard layout (e.g. us, de, fr).";
      };
    };

    # ── User ────────────────────────────────────────────────────────────────

    user = {
      name = lib.mkOption {
        type    = lib.types.nullOr lib.types.str;
        default = null;
        description = "Primary user account name. Setting this activates the full Abora config.";
      };
      hashedPassword = lib.mkOption {
        type    = lib.types.str;
        default = "";
        description = "Hashed password for the primary user. Generate with: mkpasswd. Prefer hashedPasswordFile: this ends up in the world-readable Nix store.";
      };
      hashedPasswordFile = lib.mkOption {
        type    = lib.types.nullOr lib.types.str;
        default = null;
        description = "Root-only file outside /etc/nixos holding the primary user's password hash (the installer uses /var/lib/abora/secrets/). Keeps the hash out of the Nix store.";
      };
      fullName = lib.mkOption {
        type    = lib.types.nullOr lib.types.str;
        default = null;
        description = "Display name shown by login screens. Defaults to the account name.";
      };
    };

    # ── Desktop ─────────────────────────────────────────────────────────────

    desktop = lib.mkOption {
      type = lib.types.enum [
        "none" "gnome" "plasma" "hyprland" "sway" "xfce" "cinnamon" "mate"
        "budgie" "lxqt" "pantheon" "i3"
        "awesome" "openbox" "niri" "river" "qtile" "bspwm" "fluxbox"
        "icewm" "herbstluftwm" "cosmic" "mangowm" "lumina" "calide"
      ];
      default     = "cosmic";
      description = "Desktop environment or window manager to enable.";
    };

    calide.package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      example = lib.literalExpression "inputs.calide.packages.x86_64-linux.calide";
      description = "CaliDE package built for this system, supplied by a CaliDE flake input.";
    };

    # ── Hardware ────────────────────────────────────────────────────────────

    disk = lib.mkOption {
      type    = lib.types.nullOr lib.types.str;
      default = null;
      example = "/dev/sda";
      description = "Install disk for the Limine bootloader (e.g. /dev/sda, /dev/nvme0n1).";
    };

    diskBiosSupport = lib.mkOption {
      type    = lib.types.bool;
      default = true;
      description = ''
        Whether to install Limine's legacy-BIOS stage 1 bootloader
        (`limine bios-install`) in addition to the UEFI path. This needs a
        dedicated `bios_grub`-flagged partition to exist on the disk (what
        the installer's "erase entire disk" mode always creates) — on a GPT
        disk with no such partition (the installer's "use an existing
        partition" mode never creates one, since it never repartitions the
        disk at all), `limine bios-install` fails outright with "no BIOS
        boot partition specified or detected". Set to false for a disk that
        has no `bios_grub` partition; the machine still boots fine over
        UEFI through the ESP alone.
      '';
    };

    gpu = lib.mkOption {
      type = lib.types.enum [ "auto" "nouveau" "nvidia" "nvidia-open" "amdgpu" "intel" "none" ];
      default = "none";
      description = ''
        GPU driver selection. Pure Nix evaluation cannot safely probe real
        hardware, so the installer and `abora config set gpu auto` normally
        resolve auto on the target machine before writing this option. The
        module still accepts "auto" as a compatibility-safe no-op so older
        or batch installs do not fail evaluation.

        - auto: let NixOS and the kernel choose.
        - nouveau: open-source NVIDIA driver (the safe default for NVIDIA
          hardware, since it needs no license acceptance).
        - nvidia: proprietary NVIDIA driver.
        - nvidia-open: NVIDIA's open-source kernel modules (Turing and newer GPUs).
        - amdgpu: open-source AMD driver (also the kernel default; setting it
          explicitly just makes the choice visible to `abora config`).
        - intel: open-source Intel driver (also already the kernel default).
        - none: skip Abora's GPU wiring entirely; configure hardware.* yourself.
      '';
    };

    stateVersion = lib.mkOption {
      type    = lib.types.str;
      default = "26.05";
      description = "NixOS state version. Set once at install time — do not change afterwards.";
    };

    wallpaper = lib.mkOption {
      type = lib.types.enum wallpaperNames;
      default = "titlis-alps.jpg";
      description = "Default wallpaper file shipped with Abora.";
    };

    gaming = {
      kernel = lib.mkOption {
        type = lib.types.enum [ "default" "cachyos" ];
        default = "default";
        description = ''
          "cachyos" uses the Abora Gaming Kernel (CachyOS patches) when abora.gaming.enable
          is on. x86_64 only. NVIDIA support is experimental.
        '';
      };
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Abora's optional gaming layer.";
      };
      steam = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Steam with 32-bit graphics support.";
      };
      bigPictureShortcut = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install a Steam Big Picture launcher.";
      };
      bigPictureAutostart = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Start Steam Big Picture automatically after desktop login.";
      };
      gamescopeSession = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install a Steam Big Picture Gamescope session entry.";
      };
      controllerSupport = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install Steam/controller udev support when available.";
      };
      mangohud = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install MangoHud for FPS/performance overlays.";
      };
      gamemode = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable GameMode performance tuning.";
      };
      vulkanTools = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install Vulkan diagnostic tools for gaming readiness checks.";
      };
      launchers = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install common desktop game launchers when present in nixpkgs.";
      };
    };

    browser = lib.mkOption {
      type = lib.types.enum [ "zen" "firefox" "none" ];
      default = if config.abora.minimal || config.abora.desktop == "none" then "none" else "zen";
      defaultText = lib.literalExpression ''if minimal or desktop == "none" then "none" else "zen"'';
      description = ''
        Web browser. "zen" installs Zen from Flathub once, on the first boot with a network
        (it isn't in nixpkgs, and Flathub keeps it updated). "firefox" installs it from nixpkgs.
      '';
    };

    minimal = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Leave out what isn't needed to run the desktop and Abora's commands: Flatpak, the
        welcome/config apps, the wallpaper collection, extra fonts and icons, and the browser.
      '';
    };

    extras = {
      diagnostics = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Install extra hardware/network diagnostic tools such as dmidecode, ethtool, htop, and smartmontools.";
      };
      virtualizationGuests = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable QEMU, SPICE, VMware, VirtualBox, and Hyper-V guest integration.";
      };
      mobileBroadband = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable ModemManager for cellular/mobile broadband devices.";
      };
    };

    labs.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Install the opt-in Abora Labs workspace manager. Labs code is never fetched or executed automatically.";
    };
  };

  # ── Config ─────────────────────────────────────────────────────────────────
  # Nothing below applies unless abora.user.name is set.

  config = lib.mkMerge [

    # Always apply these with mkDefault so they lose to any direct override.
      {
        networking.hostName  = lib.mkDefault cfg.hostname;
        time.timeZone        = lib.mkDefault cfg.timezone;
        i18n.defaultLocale   = lib.mkDefault cfg.locale;
        console.keyMap       = lib.mkDefault cfg.keyboard.console;
        environment.variables.ABORA_DEFAULT_WALLPAPER = lib.mkDefault defaultWallpaperPath;
      }

    # ── Abora Gaming Kernel ────────────────────────────────────────────
    # Outside the abora.user.name gate so it also works on NixOS systems that
    # adopted Abora (their users stay their own).
    (lib.mkIf cachyKernel {
      assertions = [
        {
          assertion = pkgs.stdenv.hostPlatform.system == "x86_64-linux";
          message = "abora.gaming.kernel = \"cachyos\" is only available on x86_64 for now.";
        }
      ];
      # Below anything the user sets, so an existing NixOS kernel choice still wins (warned below).
      boot.kernelPackages = lib.mkOverride 950 gamingKernelPackages;
      warnings = lib.optional (config.boot.kernelPackages.kernel.name != gamingKernelPackages.kernel.name)
        "abora.gaming.kernel is \"cachyos\", but another boot.kernelPackages setting overrides it (${config.boot.kernelPackages.kernel.name}). Remove that setting to use the Abora Gaming Kernel.";
      nix.settings = {
        extra-substituters = [ "https://cache.lantian.pub/lantian" ];
        extra-trusted-public-keys = [ "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ=" ];
      };
    })
    (lib.mkIf (cfg.gaming.kernel != "default" && !cfg.gaming.enable) {
      warnings = [ "abora.gaming.kernel is \"${cfg.gaming.kernel}\" but abora.gaming.enable is off, so the normal kernel is used." ];
    })

    # Everything else requires abora.user.name to be set.
    (lib.mkIf active (lib.mkMerge [

      # ── Common ─────────────────────────────────────────────────────────
      {
        # OS release args (PRETTY_NAME etc.) live in installed-base.nix only.

        system.nixos.variantName = lib.mkOverride 900 "Abora ${desktopLabel} Edition";
        system.nixos.variant_id  = lib.mkOverride 900 cfg.desktop;

        system.stateVersion = cfg.stateVersion;

        security.sudo.wheelNeedsPassword = true;

        users.users.${cfg.user.name} = {
          isNormalUser = true;
          # Greeters show this instead of the account name; a fixed
          # "Abora User" read as a leftover live-media account.
          description  = lib.mkDefault (if cfg.user.fullName != null then cfg.user.fullName else cfg.user.name);
          createHome   = true;
          shell        = pkgs.zsh;
          extraGroups  = [ "wheel" "networkmanager" "audio" "video" ];
          hashedPassword = lib.mkIf (cfg.user.hashedPassword != "") cfg.user.hashedPassword;
          hashedPasswordFile = lib.mkIf (cfg.user.hashedPasswordFile != null) cfg.user.hashedPasswordFile;
        };

        # NixOS treats an empty hashedPassword as "login without password"
        # (see nixos/modules/config/users-groups.nix's allowsLogin), not as
        # "unset" -- so leaving this at its default would silently build a
        # passwordless wheel-group account instead of failing loudly.
        assertions = [
          {
            assertion = cfg.user.hashedPassword != "" || cfg.user.hashedPasswordFile != null;
            message = "abora.user.name is set (\"${cfg.user.name}\") but neither abora.user.hashedPasswordFile nor abora.user.hashedPassword is. Without one, NixOS would allow login without a password.";
          }
        ];
      }

      # ── GPU ────────────────────────────────────────────────────────────
      # amdgpu and intel (i915/xe) are already the kernel's own default
      # drivers, so those two branches exist mainly to make the choice
      # explicit to `abora config get gpu` rather than to change behavior.
      (lib.mkIf (cfg.gpu == "nouveau") {
        services.xserver.videoDrivers = lib.mkDefault [ "nouveau" ];
      })
      (lib.mkIf (cfg.gpu == "nvidia" || cfg.gpu == "nvidia-open") {
        # NVIDIA's driver lags new kernels: 595.71.05 doesn't build against Linux 7.3 (`strncpy` is gone), so
        # an NVIDIA system couldn't install or rebuild (found testing gate row 5). NVIDIA machines follow the
        # long-term kernel instead of linuxPackages_latest. Above installed-base's mkDefault, below anything
        # the user sets.
        # The Gaming Kernel brings its own, newer driver, so it doesn't need the fallback.
        boot.kernelPackages = lib.mkIf (!cachyKernel) (lib.mkOverride 900 pkgs.linuxPackages);
        services.xserver.videoDrivers = lib.mkDefault [ "nvidia" ];
        hardware.nvidia = {
          modesetting.enable = true;
          open = cfg.gpu == "nvidia-open";
          nvidiaSettings = true;
          # With the Gaming Kernel, "latest" is the driver upstream has built and cached.
          package = config.boot.kernelPackages.nvidiaPackages.${if cachyKernel then "latest" else "stable"};
        };
      })
      (lib.mkIf (cfg.gpu == "amdgpu") {
        services.xserver.videoDrivers = lib.mkDefault [ "amdgpu" ];
      })
      (lib.mkIf (cfg.gpu == "intel") {
        services.xserver.videoDrivers = lib.mkDefault [ "modesetting" ];
      })

      # ── Gaming ─────────────────────────────────────────────────────────
      (lib.mkIf cfg.gaming.enable (let
        pkgIf = enabled: name:
          lib.optionals (enabled && builtins.hasAttr name pkgs) [ pkgs.${name} ];
        wineIf = enabled:
          lib.optionals (enabled && builtins.hasAttr "wineWowPackages" pkgs) [ pkgs.wineWowPackages.stable ];
        steamBigPictureCommand = pkgs.writeShellScriptBin "abora-steam-big-picture" ''
          if command -v steam >/dev/null 2>&1; then
            export STEAM_FORCE_DESKTOPUI_SCALING="''${STEAM_FORCE_DESKTOPUI_SCALING:-1}"
            if [ "''${1:-}" = "--session" ]; then
              shift
              steam -gamepadui "$@" || {
                echo "Steam Gamepad UI failed; trying legacy Big Picture mode." >&2
                exec steam -bigpicture "$@"
              }
              exit 0
            fi
            if [ "$#" -eq 0 ]; then
              steam steam://open/bigpicture || steam -gamepadui || {
                echo "Steam URI/Gamepad UI failed; trying legacy Big Picture mode." >&2
                exec steam -bigpicture
              }
            else
              steam -gamepadui "$@" || {
                echo "Steam Gamepad UI failed; trying legacy Big Picture mode." >&2
                exec steam -bigpicture "$@"
              }
            fi
          else
            echo "Steam is not installed. Run: abora gaming install steam" >&2
            exit 1
          fi
        '';
        steamGamescopeSessionCommand = pkgs.writeShellScriptBin "abora-steam-gamescope-session" ''
          if command -v gamescope >/dev/null 2>&1; then
            exec gamescope -e -f -- abora-steam-big-picture --session "$@"
          fi
          echo "Gamescope is not installed; starting Steam Big Picture directly." >&2
          exec abora-steam-big-picture --session "$@"
        '';
        steamBigPictureDesktop = pkgs.writeTextFile {
          name = "abora-steam-big-picture-desktop";
          destination = "/share/applications/abora-steam-big-picture.desktop";
          text = ''
[Desktop Entry]
Type=Application
Name=Steam Big Picture
Comment=Open Steam in controller-friendly Big Picture mode
Exec=abora-steam-big-picture
Icon=steam
Categories=Game;
Terminal=false
          '';
        };
        gamescopeSessionDesktop = pkgs.writeTextFile {
          name = "abora-steam-gamescope-session";
          destination = "/share/wayland-sessions/abora-steam-gamescope.desktop";
          text = ''
[Desktop Entry]
Name=Abora Gaming
Comment=Steam Big Picture through Gamescope
Exec=abora-steam-gamescope-session
Type=Application
          '';
        };
      in lib.mkMerge [
        {
          hardware.graphics.enable = lib.mkDefault true;
          hardware.graphics.enable32Bit = lib.mkDefault true;

          environment.systemPackages =
            [ steamBigPictureCommand steamGamescopeSessionCommand ]
            ++ lib.optionals (cfg.gaming.steam && cfg.gaming.bigPictureShortcut) [ steamBigPictureDesktop ]
            ++ lib.optionals (cfg.gaming.steam && cfg.gaming.gamescopeSession) [ gamescopeSessionDesktop ]
            ++ pkgIf cfg.gaming.gamescopeSession "gamescope"
            ++ pkgIf cfg.gaming.mangohud "mangohud"
            ++ pkgIf cfg.gaming.vulkanTools "vulkan-tools"
            ++ pkgIf cfg.gaming.launchers "heroic"
            ++ pkgIf cfg.gaming.launchers "lutris"
            ++ pkgIf cfg.gaming.launchers "bottles"
            ++ pkgIf cfg.gaming.launchers "protonup-qt"
            ++ pkgIf cfg.gaming.launchers "winetricks"
            ++ wineIf cfg.gaming.launchers;
        }
        (lib.mkIf cfg.gaming.steam {
          programs.steam.enable = lib.mkDefault true;
        })
        (lib.mkIf cfg.gaming.gamemode {
          programs.gamemode.enable = lib.mkDefault true;
        })
        (lib.mkIf cfg.gaming.controllerSupport {
          hardware.steam-hardware.enable = lib.mkDefault true;
        })
        (lib.mkIf (cfg.gaming.steam && cfg.gaming.bigPictureAutostart) {
          environment.etc."xdg/autostart/abora-steam-big-picture.desktop".text = ''
[Desktop Entry]
Type=Application
Name=Steam Big Picture
Comment=Open Steam in controller-friendly Big Picture mode
Exec=abora-steam-big-picture
Icon=steam
Categories=Game;
Terminal=false
X-GNOME-Autostart-enabled=true
          '';
        })
      ]))

      # ── Bootloader ─────────────────────────────────────────────────────
      (lib.mkIf (cfg.disk != null) {
        boot.loader.grub.enable = lib.mkForce false;
        boot.loader.timeout = lib.mkDefault 5;
        boot.loader.limine = {
          enable              = true;
          enableEditor        = false;
          maxGenerations      = lib.mkDefault 8;
          biosSupport         = cfg.diskBiosSupport;
          biosDevice          = cfg.disk;
          efiSupport          = true;
          efiInstallAsRemovable = true;
        };
      })

    ])) # end mkIf active
  ];
}
