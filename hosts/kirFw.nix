# SPDX-FileCopyrightText: 2023 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ config, flakes, lib, pkgs, ... }:

let
  linuxPackages = pkgs.linuxPackages_7_3;


in {
  imports = [
    flakes.nixos-hardware.nixosModules.framework-13-7040-amd
  ];

  config = {
    boot.kernelPackages = linuxPackages;

    boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usb_storage" "sd_mod" ];
    boot.initrd.kernelModules = [ ];
    boot.kernelModules = [ "kvm-amd" ];
    boot.extraModulePackages = [ linuxPackages.framework-laptop-kmod ];

    boot.kernelParams = [
      #"pm_debug_messages" "amd_pmc.dyndbg"
    ];

    boot.kernelPatches = [
    ];

    services.udev.extraRules = ''
      # Grant wheel access when the battery hook has installed its threshold.
      SUBSYSTEM=="power_supply", KERNEL=="BAT1", TEST=="charge_control_end_threshold", \
        RUN+="${pkgs.coreutils}/bin/chgrp wheel /sys%p/charge_control_end_threshold", \
        RUN+="${pkgs.coreutils}/bin/chmod 0660 /sys%p/charge_control_end_threshold"
    '';

    boot.lanzaboote = {
      configurationLimit = 4;
      measuredBoot = {
        enable = true;
        strict = true;
        pcrs = [ 4 7 ];
      };
    };

    boot.initrd.luks.devices."root" = {
      device = "/dev/disk/by-uuid/44a90e36-0327-4d09-b4b3-88fd9d258af9";
      crypttabExtraOpts = [ "tpm2-device=auto" "fido2-device=auto" ];
      allowDiscards = true;
    };

    boot.initrd.systemd = {
      storePaths = [ "${pkgs.fw-ectool}/bin/ectool" ];

      services.remap-keys = {
        description = "Swap left Win and Alt on the Framework keyboard";
        wantedBy = [ "initrd.target" ];

        #from typing import List, Tuple
        #
        #def ec_keymap(write: bool, items: List[Tuple[int, int, int]]):
        #    print(','.join(
        #      [ f'd{len(items):x},d{int(write):x}' ] +
        #      ['b{:x},b{:x},w{:x}'.format(*item) for item in items]
        #    ))
        #
        ## LAlt = (1, 3, 0x11)
        ## LWin = (3, 1, 0xe01f)
        #ec_keymap(True, [(1,3,0xe01f), (3,1,0x11)])
        script = ''
          "${pkgs.fw-ectool}"/bin/ectool raw 0x3E0C d2,d1,b1,b3,we01f,b3,b1,w11
        '';

        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };
    };

    fileSystems."/" =
      { device = "/dev/disk/by-uuid/6b25f0fe-70c3-4c41-9398-41182be07f80";
        fsType = "btrfs";
        options = [ "subvol=@root" "compress=zstd" "noatime" ];
      };

    fileSystems."/boot" =
      { device = "/dev/disk/by-uuid/EADD-2F3E";
        fsType = "vfat";
        options = [ "noatime" "umask=077" "nofail" ];
      };

    # The initrd needs the policy credential on the ESP before it can open root.
    systemd.services.systemd-pcrlock-make-policy.unitConfig.RequiresMountsFor = "/boot";

    fileSystems."/home" =
      { device = "/dev/disk/by-uuid/6b25f0fe-70c3-4c41-9398-41182be07f80";
        fsType = "btrfs";
        options = [ "subvol=@home" "compress=zstd" "noatime" ];
      };

    fileSystems."/nix" =
      { device = "/dev/disk/by-uuid/6b25f0fe-70c3-4c41-9398-41182be07f80";
        fsType = "btrfs";
        options = [ "subvol=@nix" "compress=zstd" "noatime" ];
      };

    fileSystems."/run/swap" =
      { device = "/dev/disk/by-uuid/6b25f0fe-70c3-4c41-9398-41182be07f80";
        fsType = "btrfs";
        options = [ "subvol=@swap" "noatime" "nofail" ];
      };

    swapDevices = [
      { device = "/run/swap/swapfile";
      }
    ];

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
    hardware.firmware = [ pkgs.linux-firmware ];  # amdgpu and mediatek

    security.tpm2.enable = true;

    networking.hostName = "kirFw";

    environment.systemPackages = [ pkgs.fw-ectool ];

    # System libvirt owns the domain, NVRAM, and swtpm state outside the Nix store.
    virtualisation.libvirtd = {
      enable = true;
      onBoot = "ignore";
      onShutdown = "shutdown";
      qemu.swtpm.enable = true;
    };
    # swtpm_localca runs as tss and needs this CA state directory.
    systemd.tmpfiles.rules = [
      "d /var/lib/swtpm-localca 0700 tss tss -"
    ];
    users.users.kirelagin.extraGroups = [ "libvirtd" ];

    system.stateVersion = "23.05";

    boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

    hardware.bluetooth.settings.General = {
      "Experimental" = true;
      "KernelExperimental" = "6fbaf188-05e0-496a-9885-d6ddfdb4e03e";
    };
  };
}
