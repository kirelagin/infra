# SPDX-FileCopyrightText: 2020 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-u.url = "github:NixOS/nixpkgs/nixos-unstable";
    sensible-diag = {
      url = "git+ssh://git@bruna.kir.elagin.me/kirelagin/sensible/diag?shallow=1&ref=agents/v1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dns = {
      url = "github:kirelagin/nix-dns";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mailserver = {
      url = "gitlab:simple-nixos-mailserver/nixos-mailserver/nixos-26.11";
      flake = false;
    };
    prompt_kir = {
      url = "github:kirelagin/prompt_kir";
      flake = false;
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-u";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/69c7f74b872aae4f360bdd0050106e0fddfed7aa";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pi = {
      url = "github:lukasl-dev/pi.nix";
      inputs.nixpkgs.follows = "nixpkgs-u";
    };

    pi-ext = {
      url = "github:tomsej/pi-ext";
      flake = false;
    };

    hermes-agent = {
      url = "github:NousResearch/hermes-agent/v1.0.6";
      inputs.nixpkgs.follows = "nixpkgs-u";
      inputs.home-manager.follows = "home-manager";
    };
    hermes-official-plugins = {
      url = "github:NousResearch/hermes-official-plugins/13b2c1c9c8204bf333df240b2aacf98c3e6250b7";
      flake = false;
    };

    # packages
    opencode = {
      url = "github:anomalyco/opencode/v1.18.5";
      inputs.nixpkgs.follows = "nixpkgs-u";
    };
  };

  outputs = inputs@{ self, nixpkgs, nixpkgs-u, sensible-diag, ... }:

  let
    mkHome =
      { host
      , username ? "kirelagin"
      , extraModules ? [ ]
      }:
      inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = self.nixosConfigurations.${host}.pkgs;
        extraSpecialArgs = { flakes = inputs; };
        modules = [
          {
            home.username = username;
            home.homeDirectory = self.nixosConfigurations.${host}.config.users.users.${username}.home;
          }
          ./home-manager
        ] ++ extraModules;
      };
  in {

    packages = {
      x86_64-linux = {
        # This one is not really x86_64... it is a mix:
        # the bootloader is cross-compiled from x86_64 to target,
        # but the OS itself is built through qemu...
        home-sdcard-img = self.nixosConfigurations.home.config.system.build.sdImage;
      };
    };

    nixosConfigurations = {
      bruna = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { flakes = inputs; };
        modules =
          [ (import ./hosts/bruna.nix)
          ] ++ (with self.nixosModules.services; [
            authelia
            backups
            git
            hermes-agent
            mail
            nextcloud
            nginx
            nsd
            postgresql
          ]) ++ (with self.nixosModules.apps; [
            nginx-static
            nginx-stub
            dns-kirelagin-me
            vpn
            legacy-tunnel
            storage
            tesla-fleet
          ]) ++ (with self.nixosModules.config; [
            defaults
            headless
          ]);
      };

      orkolora = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { flakes = inputs; };
        modules =
          [ (import ./hosts/orkolora.nix)
          ] ++ (with self.nixosModules.services; [
            nginx
          ]) ++ (with self.nixosModules.apps; [
            nginx-stub
          ]) ++ (with self.nixosModules.config; [
            defaults
            headless
          ]);
      };

      nigra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { flakes = inputs; };
        modules =
          [ (import ./hosts/nigra.nix)
          ] ++ (with self.nixosModules.services; [
            nginx
          ]) ++ (with self.nixosModules.apps; [
            nginx-stub
          ]) ++ (with self.nixosModules.config; [
            defaults
            headless
          ]);
      };

      kirFw = nixpkgs-u.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { flakes = inputs; };
        modules =
          [ (import ./hosts/kirFw.nix)
            { flakes.nixpkgs = nixpkgs-u; }
              sensible-diag.nixosModules.default
              { services.sensible-diag.enable = true;
                services.sensible-diag.viewerUrl = "https://pages.agents.s.kir.elagin.me/hermes/772265e8a559/v4/";
                services.sensible-diag.allowPowerControl = true;
                services.sensible-diag.allowSystemControl = true;
                services.sensible-diag.allowWebSocket = true;
                # Keep excludig them even if the sensible-diag module is removed later
                boot.lanzaboote.measuredBoot.excludedSpecialisations = [ "sensible-diag" ];
              }
          ] ++ (with self.nixosModules.services; [
            steam
          ]) ++ (with self.nixosModules.config; [
            defaults
            laptop
            secure-boot
          ]);
      };

      infosec = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { flakes = inputs; };
        modules = [{
          boot.isContainer = true;
        }] ++ (with self.nixosModules.config; [
          defaults
          infosec
        ]);
      };

      home = nixpkgs-u.lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = { flakes = inputs; };
        modules = [
          ./hosts/home.nix
          {
            #nixpkgs.config.allowUnsupportedSystem = true;
          }
          { flakes.nixpkgs = nixpkgs-u; }
        ] ++ (with self.nixosModules.services; [
          home-assistant
          homedns
        ]) ++ (with self.nixosModules.config; [
          defaults
          headless
          home-device
        ]);
      };
    };

    homeConfigurations = {
      "kirelagin@kirFw" = mkHome {
        host = "kirFw";
        extraModules = [({ pkgs, ... }: {
          home.packages = [
            (import ./pkgs/hermes-agent.nix { inherit pkgs; inherit (inputs) hermes-agent; }).hermesDesktop
          ];
          kir.windowsVm = {
            enable = true;
            usbControllerPassthrough = "0000:c3:00.3";
          };
        })];
      };
    };

    nixosModules = {
      services = {
        authelia = import ./modules/services/authelia.nix;
        backups = import ./modules/services/backups.nix;
        git = import ./modules/services/git.nix;
        hermes-agent = import ./modules/services/hermes-agent.nix;
        home-assistant = import ./modules/services/home-assistant.nix;
        homedns = import ./modules/services/homedns.nix;
        mail = import ./modules/services/mailserver.nix;
        nextcloud = import ./modules/services/nextcloud.nix;
        nginx = import ./modules/services/nginx.nix;
        nsd = import ./modules/services/nsd.nix;
        postgresql = import ./modules/services/postgresql.nix;
        steam = import ./modules/services/steam.nix;
      };

      apps = {
        dns-kirelagin-me = import ./modules/apps/dns/elagin.me.nix;
        legacy-tunnel = import ./modules/apps/vpn/legacy-tunnel.nix;
        nginx-static = import ./modules/apps/web/static.nix;
        nginx-stub = import ./modules/apps/web/stub.nix;
        storage = import ./modules/apps/storage.nix;
        tesla-fleet = import ./modules/apps/tesla-fleet.nix;
        vpn = import ./modules/apps/vpn/vpn.nix;
      };

      config = {
        defaults = import ./modules/config/defaults.nix;
        headless = import ./modules/config/headless.nix;
        home-device = import ./modules/config/home-device.nix;
        infosec = import ./modules/config/infosec.nix;
        laptop = import ./modules/config/laptop.nix;
        secrets = import ./modules/config/secrets.nix;
        secure-boot = import ./modules/config/secure-boot.nix;
        unfree = import ./modules/config/unfree.nix;
      };
    };

  };
}
