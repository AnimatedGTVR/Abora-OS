{
  description = "Abora OS (NixOS base)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    calide = {
      url = "github:CaliDE-Foundation/DE?ref=codex/calide-abora-install-20261220";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, calide, ... }:
    let
      system = "x86_64-linux";
      version = builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./VERSION);

      overlay = final: prev: {
        anix = final.callPackage ./nix/pkgs/anix.nix {};
        scenefx-0_5 = final.callPackage ./nix/pkgs/scenefx-0_5.nix {};
        mango = final.callPackage ./nix/pkgs/mango.nix {};
        vanta = final.callPackage ./nix/pkgs/vanta.nix {};
        abora-update = final.callPackage ./nix/pkgs/abora-update.nix {};
        abora-plan-tool = final.callPackage ./nix/pkgs/abora-plan-tool.nix {};
        abora-grab = final.callPackage ./nix/pkgs/abora-grab.nix {};
        abora-desktop-preview = final.callPackage ./nix/pkgs/desktop-preview.nix {};
        abora-hardware-test = final.callPackage ./nix/pkgs/hardware-test.nix {};
        abora-installer = final.callPackage ./nix/pkgs/abora-installer.nix {};
        abora-trailer = final.callPackage ./nix/pkgs/abora-trailer.nix {};
        pairo = final.callPackage ./nix/pkgs/pairo.nix {};
      };

      pkgs = import nixpkgs {
        inherit system;
        overlays = [ overlay ];

        config.allowUnfreePredicate = pkg:
          builtins.elem (nixpkgs.lib.getName pkg) [
            "steam"
            "steam-original"
            "steam-run"
            "steam-unwrapped"
          ];
      };

      mkLive = liveEdition: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit version liveEdition;
          calidePackage = calide.packages.${system}.calide;
        };

        modules = [
          (nixpkgs.outPath + "/nixos/modules/installer/cd-dvd/iso-image.nix")
          ./nix/profiles/live.nix

          {
            nixpkgs = {
              overlays = [ overlay ];

              config.allowUnfreePredicate = pkg:
                builtins.elem (nixpkgs.lib.getName pkg) [
                        "steam"
                  "steam-original"
                  "steam-run"
                  "steam-unwrapped"
                ];
            };
          }
        ];
      };

    in {
      overlays.default = overlay;

      nixosModules = {
        default = import ./nix/modules/abora-flake.nix { inherit self nixpkgs calide; };
        installed-base = import ./nix/modules/installed-base.nix;
        anix = import ./nix/modules/anix.nix;
        branding = import ./nix/modules/branding.nix;
      };

      nixosConfigurations = {
        abora = mkLive "cosmic";
        abora-live = mkLive "cosmic";
      };

      packages.${system} = {
        anix = pkgs.anix;

        iso = self.nixosConfigurations.abora-live.config.system.build.isoImage;

        mango = pkgs.mango;
        abora-desktop-preview = pkgs.abora-desktop-preview;
        abora-hardware-test = pkgs.abora-hardware-test;
        abora-installer = pkgs.abora-installer;
        abora-trailer = pkgs.abora-trailer;
        vanta = pkgs.vanta;
        abora-update = pkgs.abora-update;
        abora-plan-tool = pkgs.abora-plan-tool;
        abora-grab = pkgs.abora-grab;
        pairo = pkgs.pairo;

        default = self.nixosConfigurations.abora-live.config.system.build.isoImage;
      };

      apps.${system} = {
        pairo = {
          type = "app";
          program = "${self.packages.${system}.pairo}/bin/pairo";
          meta.description = "Pairo local Linux diagnostics preview";
        };

        anix = {
          type = "app";
          program = "${self.packages.${system}.anix}/bin/anix";

          meta = {
            description = "ANIX system management tool";
          };
        };

        desktop-preview = {
          type = "app";
          program = "${self.packages.${system}.abora-desktop-preview}/bin/abora-desktop-preview";

          meta = {
            description = "Preview Abora OS's NixOS config/packages for a desktop profile, standalone";
          };
        };

        hardware-test = {
          type = "app";
          program = "${self.packages.${system}.abora-hardware-test}/bin/abora-hardware-test";

          meta = {
            description = "Check whether a machine looks ready for Abora OS hardware testing, standalone";
          };
        };
      };
    };
}
