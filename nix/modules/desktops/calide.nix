{ lib, pkgs, config, ... }:
let
  common = import ./common.nix { inherit config; };
in
{
  config = lib.mkIf (common.enabled "calide") {
    assertions = [{
      assertion = pkgs ? calide;
      message = "CaliDE preview package sources are missing; update Abora before selecting CaliDE.";
    }];
    services.xserver = common.xserver;
    services.displayManager.gdm.enable = true;
    services.displayManager = {
      sessionPackages = [ pkgs.calide ];
      defaultSession = "cali";
      # Avoid a login loop if the preview compositor fails on this hardware.
      autoLogin.enable = false;
    };
    security.polkit.enable = true;
    security.pam.services.cali-lock = {};
    services.gnome.gnome-keyring.enable = true;
    programs.xwayland.enable = true;
    systemd.packages = [ pkgs.calide ];
    environment.systemPackages = with pkgs; [ calide foot nautilus adwaita-icon-theme ];
    xdg.portal = {
      enable = true;
      extraPortals = with pkgs; [ xdg-desktop-portal-gnome xdg-desktop-portal-gtk ];
      config.cali.default = [ "gnome" "gtk" ];
    };
  };
}
