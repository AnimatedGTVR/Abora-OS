# Native, opt-in CaliDE preview; uses an isolated GNOME 51 package set.
# Never replaces Abora's pinned system nixpkgs or installs a Fedora binary.
{ system ? "x86_64-linux" }:
let
  sources = builtins.fromJSON (builtins.readFile ./sources.json);
  fetch = name: (builtins.fetchTree (sources.${name} // { type = "github"; })).outPath;
  pkgs = import (fetch "nixpkgs") { inherit system; };
  inherit (pkgs) lib;
  src = fetch "calide";
  sookieSrc = fetch "sookie";
  gvdb = fetch "gvdb";
  godbus = fetch "godbus";

  # Reuse the dependency expression of the corresponding Mutter generation.
  # Sookie installs into a separate store path and is never a Mutter override
  # in the system overlay.
  sookie = pkgs.mutter.overrideAttrs (old: {
    pname = "sookie";
    version = "51.1-${builtins.substring 0 9 sources.sookie.rev}";
    src = sookieSrc;
    patches = [];
    outputs = [ "out" ];
    separateDebugInfo = false;
    doInstallCheck = false;
    passthru = {};
    mesonFlags = [
      "-Dtests=disabled"
      "-Dinstalled_tests=false"
      "-Dprofiler=false"
      "-Ddocs=false"
      "-Dxwayland_path=${lib.getExe pkgs.xwayland}"
      "-Dxwayland_initfd=disabled"
    ];
    buildInputs = old.buildInputs ++ [ pkgs.systemd pkgs.at-spi2-core ];
    postPatch = ''
      cp -R ${gvdb} subprojects/gvdb
      chmod -R u+w subprojects/gvdb
      patchShebangs src/backends/native/gen-default-modes.py
      if test -f src/frames/main.c && grep -q 'libadwaita-1.so.0' src/frames/main.c; then
        substituteInPlace src/frames/main.c \
          --replace-fail "libadwaita-1.so.0" "${pkgs.libadwaita}/lib/libadwaita-1.so.0"
      fi
    '';
    postFixup = "";
    meta = old.meta // {
      description = "Sookie compositor library for CaliDE";
      mainProgram = "sookie";
      homepage = "https://github.com/CaliDE-Foundation/Sookie";
    };
  });

  # Upstream requires Zig 0.13's build API; newer Zig is not compatible.
  # Verified SHA-256 is also recorded in CaliDE's Arch PKGBUILD.
  zig = pkgs.stdenvNoCC.mkDerivation {
    pname = "calide-zig";
    version = "0.13.0";
    src = pkgs.fetchurl {
      url = "https://ziglang.org/download/0.13.0/zig-linux-x86_64-0.13.0.tar.xz";
      sha256 = "d45312e61ebcc48032b77bc4cf7fd6915c11fa16e4aad116b66c9468211230ea";
    };
    dontBuild = true;
    installPhase = ''
      mkdir -p "$out/bin" "$out/lib"
      cp zig "$out/bin/zig"
      cp -R lib/* "$out/lib/"
    '';
    dontStrip = true;
  };

  # Compile schemas into a session-private directory rather than replacing
  # the installed GNOME GSettings schemas.
  schemas = pkgs.runCommand "calide-session-schemas" {
    nativeBuildInputs = [ pkgs.glib ];
  } ''
    mkdir -p "$out"
    for root in ${pkgs.gsettings-desktop-schemas}/share ${sookie}/share; do
      find -L "$root" -type f \( -name '*.gschema.xml' -o -name '*.enums.xml' \) -exec cp -L '{}' "$out/" \;
    done
    cp ${src}/data/10_calide.gschema.override "$out/"
    glib-compile-schemas --strict "$out"
  '';

  runtimePath = lib.makeBinPath (with pkgs; [
    dbus systemd coreutils bash xwayland
  ]);
in
pkgs.rustPlatform.buildRustPackage {
  pname = "calide";
  version = "0.1.0-${builtins.substring 0 9 sources.calide.rev}";
  inherit src;
  cargoLock.lockFile = ./Cargo.lock;
  strictDeps = true;
  nativeBuildInputs = with pkgs; [
    pkg-config go gnumake makeWrapper patchelf autoPatchelfHook
    wrapGAppsHook4 glib
  ] ++ [ zig ];
  buildInputs = with pkgs; [
    sookie gtk4 libadwaita glib at-spi2-core
    stdenv.cc.cc.lib
  ] ++ sookie.buildInputs ++ sookie.propagatedBuildInputs;
  dontWrapGApps = true;
  doCheck = false; # graphical smoke testing is separate from packaging

  buildPhase = ''
    runHook preBuild
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    export ZIG_LIB_DIR="${zig}/lib"
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global"
    export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
    export GOCACHE="$TMPDIR/go-cache"
    export GOMODCACHE="$TMPDIR/go-mod"
    export GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local

    # Zig invokes pkg-config directly. Include Sookie's private development
    # dependencies and verify the full ABI before compiling the compositor.
    export PKG_CONFIG_PATH="${sookie}/lib/pkgconfig:''${PKG_CONFIG_PATH:-}"
    pkg-config --print-errors --cflags --libs libsookie-52

    cargo build --workspace --release --locked --offline
    mkdir -p out/bin
    shell_lib="$(find "$PWD/target" -path "*/release/libcali_shell.a" -print -quit)"
    settings_bin="$(find "$PWD/target" -path "*/release/cali-settings" -print -quit)"
    test -n "$shell_lib" && test -n "$settings_bin"
    cp "$settings_bin" out/bin/
    (
      cd compositor
      zig build -j2 -Dcpu=baseline -Doptimize=ReleaseSafe -Dsookie=true \
        -Dshell-lib="$shell_lib" \
        --search-prefix ${pkgs.stdenv.cc.cc.lib} --prefix ../out
    )
    (
      cd services
      # The only upstream Go dependency is godbus v5.1.0; use its exact
      # pinned source, with network access disabled.
      go mod edit -replace github.com/godbus/dbus/v5=${godbus}
      go build -mod=mod -trimpath -o ../out/bin/ ./cmd/...
    )
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    make install PREFIX=/ DESTDIR="$out"
    patchShebangs "$out/bin/cali-session" "$out/share/cali/extensions"
    # Prevent the non-NixOS upstream PAM file from being installed through
    # the package; the NixOS profile must declare security.pam.services.
    rm -rf "$out/etc/pam.d"

    substituteInPlace "$out/share/wayland-sessions/cali.desktop" \
      --replace-fail "Exec=cali-session" "Exec=$out/bin/cali-session" \
      --replace-fail "TryExec=cali-session" "TryExec=$out/bin/cali-session"

    # The Zig executable uses the conventional ELF interpreter; make it
    # use the interpreter from the same pinned Nix compiler closure.
    patchelf --set-interpreter "$(cat ${pkgs.stdenv.cc}/nix-support/dynamic-linker)" "$out/bin/cali-compositor"
    addAutoPatchelfSearchPath ${sookie}/lib

    runHook postInstall
  '';

  preFixup = ''
    for prog in cali-compositor cali-session cali-settings; do
      wrapProgram "$out/bin/$prog" \
        --prefix PATH : "$out/bin:${runtimePath}" \
        --prefix XDG_DATA_DIRS : "$out/share:${sookie}/share" \
        --set GSETTINGS_SCHEMA_DIR "${schemas}" \
        --prefix GIO_EXTRA_MODULES : "${lib.getLib pkgs.dconf}/lib/gio/modules" \
        "''${gappsWrapperArgs[@]}"
    done
  '';

  passthru = { inherit sookie; providedSessions = [ "cali" ]; };
  meta = {
    description = "CaliDE native desktop preview";
    homepage = "https://github.com/CaliDE-Foundation/DE";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "cali-session";
  };
}
