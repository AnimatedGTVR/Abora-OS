[
  ./none.nix
  ./gnome.nix
  ./plasma.nix
  ./hyprland.nix
  ./sway.nix
  ./xfce.nix
  ./cinnamon.nix
  ./mate.nix
  ./budgie.nix
  ./lxqt.nix
  ./pantheon.nix
  ./awesome.nix
  ./i3.nix
  ./openbox.nix
  ./niri.nix
  ./river.nix
  ./qtile.nix
  ./bspwm.nix
  ./fluxbox.nix
  ./icewm.nix
  ./herbstluftwm.nix
  ./cosmic.nix
  ./mangowm.nix
  ./lumina.nix
  ({ lib, pkgs, config, calidePackage ? null, ... }:
    let
      common = import ./common.nix { inherit config; };
      package = if config.abora.calide.package != null then config.abora.calide.package else calidePackage;
    in
    {
      config = lib.mkIf (common.enabled "calide") {
        assertions = [
          {
            assertion = package != null;
            message = "CaliDE (beta) needs its flake input. On an installed Abora system, run: sudo abora update (it adds CaliDE to /etc/nixos/flake.nix). On your own flake, set abora.calide.package.";
          }
        ];

        services.dbus.enable = true;
        services.dbus.packages = lib.optional (package != null) package;
        services.displayManager = {
          # CaliDE logs in through GDM, as its own live image does. Without a
          # display manager the session is never offered and boot stops at a tty.
          gdm.enable = true;
          sessionPackages = lib.optional (package != null) package;
          defaultSession = "cali";
          autoLogin = common.autologin;
        };
        security.polkit.enable = true;
        security.pam.services.cali-lock = { };
        programs.dconf.enable = true;
        environment.systemPackages = lib.optional (package != null) package
          ++ [ pkgs.foot pkgs.polkit_gnome ];
        environment.sessionVariables.CALI_POLKIT_AGENT =
          "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
        systemd.packages = lib.optional (package != null) package;
        services.udev.packages = lib.optional
          (package != null && package ? sookie) package.sookie;
        xdg.portal = {
          enable = true;
          configPackages = lib.optional (package != null) package;
          extraPortals = [ pkgs.xdg-desktop-portal-gnome pkgs.xdg-desktop-portal-gtk ];
        };
      };
    })
]
