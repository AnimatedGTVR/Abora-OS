#!/usr/bin/env bash
# abora-desktop-profiles.sh — per-desktop config/package block definitions.
# Source this file; do not execute it directly.

abora_default_wallpaper_name() {
    printf 'titlis-alps.jpg\n'
}

abora_default_wallpaper_uri() {
    printf 'file:///run/current-system/sw/share/backgrounds/abora/%s\n' "$(abora_default_wallpaper_name)"
}

abora_supported_wallpapers() {
    cat <<'EOF'
abora-dark.svg
abora-light.svg
alpine-glacier.jpg
tannheimer-mountains.jpg
titlis-alps.jpg
aurora-lofoten.jpg
EOF
}

abora_sync_wallpaper_label() {
    case "$1" in
        abora-dark.svg)
            wallpaper_label="Abora Dark"
            ;;
        abora-light.svg)
            wallpaper_label="Abora Light"
            ;;
        alpine-glacier.jpg)
            wallpaper_label="Alpine Glacier"
            ;;
        tannheimer-mountains.jpg)
            wallpaper_label="Tannheimer Mountains"
            ;;
        titlis-alps.jpg)
            wallpaper_label="Titlis Alps"
            ;;
        aurora-lofoten.jpg)
            wallpaper_label="Aurora, Lofoten"
            ;;
        *)
            wallpaper_label="$1"
            ;;
    esac
}

abora_supported_desktop_profiles() {
    cat <<'EOF'
none
gnome
plasma
hyprland
sway
xfce
cinnamon
mate
budgie
lxqt
pantheon
i3
awesome
openbox
niri
river
qtile
bspwm
fluxbox
icewm
herbstluftwm
cosmic
mangowm
lumina
calide
EOF
}

# Tiling window managers / minimal compositors — no full desktop shell, and
# (with the sole current exception of MangoWM's bundled config.conf) no
# pre-made dotfiles, so they need either a hand-written config or an
# imported one (see abora_dotfiles_import) to be usable day-to-day. This is
# the exact desktop set the "Other Desktops" edition offers.
abora_tiling_wm_profiles() {
    cat <<'EOF'
hyprland
mangowm
sway
i3
niri
river
bspwm
qtile
awesome
herbstluftwm
openbox
fluxbox
icewm
EOF
}

abora_mangowm_config_text() {
    local script_dir="" candidate=""
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    for candidate in \
        "${ABORA_MANGO_CONFIG_FILE:-}" \
        "${script_dir}/mango/config.conf" \
        "/etc/nixos/abora/mango/config.conf" \
        "/etc/nixos/.abora-upstream/assets/mango/config.conf" \
        "/etc/abora/mango/config.conf" \
        "${script_dir}/../assets/mango/config.conf"; do
        [[ -n "$candidate" && -f "$candidate" ]] || continue
        cat "$candidate"
        return 0
    done

    cat <<'EOF'
# Fallback minimal Abora MangoWM config
bind=Alt,space,spawn,wofi --show drun
bind=Alt,Return,spawn,foot
bind=SUPER,space,spawn,wofi --show drun
bind=SUPER,Return,spawn,foot
EOF
}

abora_sync_desktop_label() {
    case "$1" in
        none)
            desktop_label="No desktop"
            desktop_variant_id="none"
            ;;
        gnome)
            desktop_label="GNOME"
            desktop_variant_id="gnome"
            ;;
        plasma)
            desktop_label="Plasma"
            desktop_variant_id="plasma"
            ;;
        hyprland)
            desktop_label="Hyprland"
            desktop_variant_id="hyprland"
            ;;
        xfce)
            desktop_label="XFCE"
            desktop_variant_id="xfce"
            ;;
        cinnamon)
            desktop_label="Cinnamon"
            desktop_variant_id="cinnamon"
            ;;
        mate)
            desktop_label="MATE"
            desktop_variant_id="mate"
            ;;
        budgie)
            desktop_label="Budgie"
            desktop_variant_id="budgie"
            ;;
        lxqt)
            desktop_label="LXQt"
            desktop_variant_id="lxqt"
            ;;
        sway)
            desktop_label="Sway"
            desktop_variant_id="sway"
            ;;
        awesome)
            desktop_label="AwesomeWM"
            desktop_variant_id="awesome"
            ;;
        pantheon)
            desktop_label="Pantheon"
            desktop_variant_id="pantheon"
            ;;
        i3)
            desktop_label="i3"
            desktop_variant_id="i3"
            ;;
        openbox)
            desktop_label="Openbox"
            desktop_variant_id="openbox"
            ;;
        niri)
            desktop_label="Niri"
            desktop_variant_id="niri"
            ;;
        river)
            desktop_label="River"
            desktop_variant_id="river"
            ;;
        qtile)
            desktop_label="Qtile"
            desktop_variant_id="qtile"
            ;;
        bspwm)
            desktop_label="BSPWM"
            desktop_variant_id="bspwm"
            ;;
        fluxbox)
            desktop_label="Fluxbox"
            desktop_variant_id="fluxbox"
            ;;
        icewm)
            desktop_label="IceWM"
            desktop_variant_id="icewm"
            ;;
        herbstluftwm)
            desktop_label="Herbstluftwm"
            desktop_variant_id="herbstluftwm"
            ;;
        cosmic)
            desktop_label="COSMIC"
            desktop_variant_id="cosmic"
            ;;
        mangowm)
            desktop_label="MangoWM"
            desktop_variant_id="mangowm"
            ;;
        calide)
            desktop_label="CaliDE (preview)"
            desktop_variant_id="calide"
            ;;
        lumina)
            desktop_label="Lumina"
            desktop_variant_id="lumina"
            ;;
        *)
            desktop_label="GNOME"
            desktop_variant_id="gnome"
            ;;
    esac
}

# Reverse-engineers which desktop profile is currently active by grepping an
# existing generated Nix config file for that desktop's telltale enable
# line, since there's no single "abora.desktop" value stored anywhere on an
# older/mid-migration system to just read back directly. Order matters: more
# specific checks (e.g. hyprland's defaultSession) must come before generic
# ones so two profiles that both set similar-looking options can't collide.
abora_detect_desktop_profile() {
    local file="$1"

    if grep -q 'services\.getty\.autologinUser = ' "$file" && ! grep -q 'services\.xserver\.enable = true;' "$file"; then
        printf 'none\n'
    elif grep -q 'programs\.hyprland = {' "$file" || grep -q 'defaultSession = "hyprland-uwsm";' "$file"; then
        printf 'hyprland\n'
    elif grep -q 'services\.desktopManager\.plasma6\.enable = true;' "$file"; then
        printf 'plasma\n'
    elif grep -q 'desktopManager\.xfce\.enable = true;' "$file"; then
        printf 'xfce\n'
    elif grep -q 'desktopManager\.cinnamon\.enable = true;' "$file"; then
        printf 'cinnamon\n'
    elif grep -q 'desktopManager\.mate\.enable = true;' "$file"; then
        printf 'mate\n'
    elif grep -q 'desktopManager\.budgie\.enable = true;' "$file"; then
        printf 'budgie\n'
    elif grep -q 'desktopManager\.lxqt\.enable = true;' "$file"; then
        printf 'lxqt\n'
    elif grep -q 'desktopManager\.pantheon\.enable = true;' "$file"; then
        printf 'pantheon\n'
    elif grep -q 'desktopManager\.cosmic\.enable = true;' "$file"; then
        printf 'cosmic\n'
    elif grep -q 'programs\.sway\.enable = true;' "$file"; then
        printf 'sway\n'
    elif grep -q 'desktopManager\.lxde\.enable = true;' "$file"; then
        printf 'lxqt\n'
    elif grep -q 'desktopManager\.enlightenment\.enable = true;' "$file"; then
        printf 'enlightenment\n'
    elif grep -q 'windowManager\.awesome\.enable = true;' "$file"; then
        printf 'awesome\n'
    elif grep -q 'windowManager\.i3\.enable = true;' "$file"; then
        printf 'i3\n'
    elif grep -q 'windowManager\.openbox\.enable = true;' "$file"; then
        printf 'openbox\n'
    elif grep -q 'programs\.niri\.enable = true;' "$file"; then
        printf 'niri\n'
    elif grep -q 'programs\.river\.enable = true;' "$file"; then
        printf 'river\n'
    elif grep -q 'windowManager\.qtile\.enable = true;' "$file"; then
        printf 'qtile\n'
    elif grep -q 'windowManager\.bspwm\.enable = true;' "$file"; then
        printf 'bspwm\n'
    elif grep -q 'windowManager\.fluxbox\.enable = true;' "$file"; then
        printf 'fluxbox\n'
    elif grep -q 'windowManager\.icewm\.enable = true;' "$file"; then
        printf 'icewm\n'
    elif grep -q 'defaultSession = "cali";' "$file"; then
        printf 'calide\n'
    elif grep -q 'pkgs\.lumina\.lumina' "$file"; then
        printf 'lumina\n'
    elif grep -q 'windowManager\.herbstluftwm\.enable = true;' "$file"; then
        printf 'herbstluftwm\n'
    elif grep -q "defaultSession = \"mango\";" "$file"; then
        printf 'mangowm\n'
    else
        printf 'gnome\n'
    fi
}

abora_desktop_config_block() {
    local desktop_profile="$1"
    local xkb_layout_value="$2"
    local username_value="$3"
    local default_wallpaper_uri="${4:-$(abora_default_wallpaper_uri)}"

    # Every "${xkb_layout_value}"/"${username_value}" interpolation below
    # (40+ of them, one set per desktop) writes straight into a Nix
    # double-quoted string with no escaping. Not reachable from the real
    # installer/update paths today -- abora-installer.sh's own
    # generate_nixos_config already escapes these same values via
    # nix_string() before they ever reach installed-base.nix, and this
    # function is currently called only from the test suite with fixed safe
    # values -- but this file is a standalone library meant to be sourced by
    # any future caller, so escaping unconditionally here (rather than
    # trusting every future caller to pre-escape) is what actually closes
    # the gap. Same escaping abora-installer.sh's nix_string() uses:
    # backslash first (so the backslashes these two steps add don't get
    # doubled by themselves), then $, then ", then strip newlines.
    xkb_layout_value="${xkb_layout_value//\\/\\\\}"
    xkb_layout_value="${xkb_layout_value//\$/\\\$}"
    xkb_layout_value="${xkb_layout_value//\"/\\\"}"
    xkb_layout_value="${xkb_layout_value//$'\n'/}"
    username_value="${username_value//\\/\\\\}"
    username_value="${username_value//\$/\\\$}"
    username_value="${username_value//\"/\\\"}"
    username_value="${username_value//$'\n'/}"

    case "$desktop_profile" in
        none)
            cat <<EOF
  services.getty.autologinUser = "${username_value}";
EOF
            ;;
        gnome)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;
  services.desktopManager.gnome.extraGSettingsOverrides = ''
    [org.gnome.desktop.background]
    picture-uri='file:///run/current-system/sw/share/backgrounds/abora/titlis-alps.jpg'
    picture-uri-dark='file:///run/current-system/sw/share/backgrounds/abora/titlis-alps.jpg'
    picture-options='zoom'
    color-shading-type='solid'
    primary-color='#081223'
    secondary-color='#081223'

    [org.gnome.desktop.interface]
    accent-color='teal'
    color-scheme='prefer-light'
    font-name='Inter 11'
    document-font-name='Inter 11'
    monospace-font-name='JetBrains Mono 10'
    icon-theme='Papirus'
    gtk-theme='Adwaita'

    [org.gnome.desktop.wm.preferences]
    button-layout='appmenu:minimize,maximize,close'
    titlebar-font='Inter Bold 11'
    num-workspaces=4

    [org.gnome.mutter]
    edge-tiling=true
    dynamic-workspaces=false

    [org.gnome.shell]
    enabled-extensions=['dash-to-dock@micxgx.gmail.com', 'blur-my-shell@aunetx', 'appindicatorsupport@rgcjonas.gmail.com', 'caffeine@patapon.info']
    favorite-apps=['org.gnome.Nautilus.desktop', 'org.gnome.Console.desktop', 'app.zen_browser.zen.desktop', 'org.gnome.Settings.desktop']

    [org.gnome.desktop.default-applications.terminal]
    exec='kgx'
    exec-arg='-e'

    [org.gnome.shell.extensions.dash-to-dock]
    dock-position='BOTTOM'
    extend-height=false
    dock-fixed=false
    autohide=true
    autohide-in-fullscreen=true
    intellihide=true
    transparency-mode='FIXED'
    background-opacity=0.75
    dash-max-icon-size=56
    show-apps-at-top=false
    show-trash=false
    show-mounts=false
    custom-theme-shrink=false
    running-indicator-style='DOTS'

    [org.gnome.shell.extensions.blur-my-shell]
    blur-dash=true
    blur-panel=true
    blur-overview=true
    sigma=20
    brightness=0.7

    [org.gnome.Terminal.Legacy.Settings]
    theme-variant='light'
  '';
  services.displayManager.autoLogin.enable = true;
  services.displayManager.autoLogin.user = "${username_value}";
  services.displayManager.defaultSession = "gnome";
  services.gnome.gnome-keyring.enable = true;
  services.gnome.gnome-initial-setup.enable = lib.mkForce false;
EOF
            ;;
        plasma)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  services.displayManager = {
    defaultSession = "plasma";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;
EOF
            ;;
        hyprland)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  services.displayManager = {
    defaultSession = "hyprland-uwsm";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  programs.hyprland = {
    enable = true;
    withUWSM = true;
    xwayland.enable = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-hyprland xdg-desktop-portal-gtk ];
    config = {
      hyprland.default = lib.mkForce [ "hyprland" "gtk" ];
      hyprland-uwsm.default = lib.mkForce [ "hyprland" "gtk" ];
      common.default = lib.mkForce [ "gtk" ];
    };
  };
EOF
            ;;
        xfce)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    desktopManager.xfce.enable = true;
  };
  services.displayManager = {
    defaultSession = "xfce";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        cinnamon)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    desktopManager.cinnamon.enable = true;
  };
  services.displayManager = {
    defaultSession = "cinnamon";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        mate)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    desktopManager.mate.enable = true;
  };
  services.displayManager = {
    defaultSession = "mate";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        budgie)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    desktopManager.budgie.enable = true;
  };
  services.displayManager = {
    defaultSession = "budgie-desktop";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        lxqt)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    desktopManager.lxqt.enable = true;
  };
  services.displayManager = {
    defaultSession = "lxqt";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm.enable = true;
EOF
            ;;
        pantheon)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  services.displayManager = {
    defaultSession = "pantheon-wayland";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
  services.desktopManager.pantheon.enable = true;
  environment.etc."xdg/gtk-4.0/settings.ini".source =
    lib.mkForce "\${pkgs.pantheon.elementary-default-settings}/etc/gtk-4.0/settings.ini";
EOF
            ;;
        sway)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  programs.sway = {
    enable = true;
    wrapperFeatures.gtk = true;
  };
  services.displayManager = {
    defaultSession = "sway";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-wlr xdg-desktop-portal-gtk ];
    config = {
      sway.default = lib.mkForce [ "wlr" "gtk" ];
      common.default = lib.mkForce [ "gtk" ];
    };
  };
EOF
            ;;
        awesome)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.awesome.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+awesome";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        i3)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.i3.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+i3";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        openbox)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.openbox.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+openbox";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        niri)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  programs.niri.enable = true;
  services.displayManager = {
    defaultSession = "niri";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    config = {
      niri.default = lib.mkForce [ "gtk" ];
      common.default = lib.mkForce [ "gtk" ];
    };
  };
EOF
            ;;
        river)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  programs.river = {
    enable = true;
    xwayland.enable = true;
  };
  services.displayManager = {
    defaultSession = "river";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-wlr xdg-desktop-portal-gtk ];
    config = {
      river.default = lib.mkForce [ "wlr" "gtk" ];
      common.default = lib.mkForce [ "gtk" ];
    };
  };
EOF
            ;;
        qtile)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.qtile.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "qtile";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        bspwm)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.bspwm.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+bspwm";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        fluxbox)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.fluxbox.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+fluxbox";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        icewm)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.icewm.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+icewm";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        calide)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  services.displayManager.gdm.enable = true;
  services.displayManager = {
    sessionPackages = [ pkgs.calide ];
    defaultSession = "cali";
    autoLogin.enable = false;
  };
  security.polkit.enable = true;
  security.pam.services.cali-lock = {};
  services.gnome.gnome-keyring.enable = true;
  programs.xwayland.enable = true;
  systemd.packages = [ pkgs.calide ];
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-gnome xdg-desktop-portal-gtk ];
    config.cali.default = [ "gnome" "gtk" ];
  };
EOF
            ;;
        lumina)
            cat <<EOF
  # Not desktopManager.lumina: that nixpkgs module needs libsForQt5.kwindowsystem, which is gone.
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  environment.pathsToLink = [ "/share/lumina" ];
  services.displayManager = {
    sessionPackages = [ pkgs.lumina.lumina ];
    defaultSession = "Lumina-DE";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        herbstluftwm)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
    windowManager.herbstluftwm.enable = true;
  };
  services.xserver.desktopManager.runXdgAutostartIfNone = true;
  services.displayManager = {
    defaultSession = "none+herbstluftwm";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
  };
  services.xserver.displayManager.lightdm.enable = true;
EOF
            ;;
        cosmic)
            cat <<EOF
  services.desktopManager.cosmic.enable = true;
  services.displayManager.cosmic-greeter.enable = true;
EOF
            ;;
        mangowm)
            cat <<EOF
  services.xserver = {
    enable = true;
    xkb.layout = "${xkb_layout_value}";
  };
  environment.etc."mango/config.conf".text = ''
$(abora_mangowm_config_text)
  '';
  services.displayManager = {
    defaultSession = "mango";
    autoLogin.enable = true;
    autoLogin.user = "${username_value}";
    sessionPackages = [ pkgs.mango ];
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-wlr xdg-desktop-portal-gtk ];
    wlr.enable = true;
    config = {
      mango.default = lib.mkForce [ "wlr" "gtk" ];
      common.default = lib.mkForce [ "gtk" ];
    };
  };
  security.polkit.enable = true;
  programs.xwayland.enable = true;
EOF
            ;;
    esac
}

# Deliberately separate from abora_desktop_config_block above: this only
# ever emits package names for `environment.systemPackages`'s package list,
# never a NixOS option/service line. scripts/config/tests/desktop.test.sh asserts the config
# block contains no `environment.systemPackages` precisely so the two can't
# get mixed together by a future edit.
abora_desktop_package_block() {
    case "$1" in
        gnome)
            cat <<'EOF'
    gnomeExtensions.dash-to-dock
    gnomeExtensions.blur-my-shell
    gnomeExtensions.appindicator
    gnomeExtensions.caffeine
    adw-gtk3
EOF
            ;;
        hyprland)
            cat <<'EOF'
    kitty
    swaybg
EOF
            ;;
        sway)
            cat <<'EOF'
    foot
    swayidle
    swaylock
EOF
            ;;
        niri)
            cat <<'EOF'
    foot
    alacritty
    waybar
    fuzzel
EOF
            ;;
        river)
            cat <<'EOF'
    foot
    waybar
    wofi
EOF
            ;;
        bspwm)
            cat <<'EOF'
    sxhkd
EOF
            ;;
        mangowm)
            cat <<'EOF'
    mango
    foot
    waybar
    wofi
EOF
            ;;
        calide)
            cat <<'EOF'
    calide
    foot
    nautilus
    adwaita-icon-theme
EOF
            ;;
        lumina)
            cat <<'EOF'
    lumina.lumina
    lumina.lumina-calculator
    lumina.lumina-pdf
    fluxbox
    numlockx
    qt5.qtsvg
    xscreensaver
EOF
            ;;
    esac
}
