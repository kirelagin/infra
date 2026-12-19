# SPDX-FileCopyrightText: 2023 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ config, pkgs, lib, flakes, ... }:

let
  # Module imports must be resolved before the host’s pkgs is available.
  lanzaboote = import ../../pkgs/lanzaboote.nix {
    inherit (flakes) lanzaboote;
    pkgs = flakes.nixpkgs.legacyPackages.x86_64-linux;
  };
  measured = config.boot.lanzaboote.measuredBoot;
in {
  imports = [
    lanzaboote.nixosModules.lanzaboote
  ];

  config = {
    assertions = [ {
      assertion = measured.enable && measured.excludedSpecialisations != [ ] -> measured.strict;
      message = "Keep boot.lanzaboote.measuredBoot.strict enabled so the TPM policy cannot drop PCR 4 and admit excluded specialisations.";
    } ];

    boot.loader.systemd-boot.enable = lib.mkForce false;

    boot.lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
    };

    environment.systemPackages = [ pkgs.sbctl ];
  };
}
