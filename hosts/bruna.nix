{ pkgs, ... }:

{
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/vda";
  boot.loader.grub.copyKernels = true;
  boot.loader.grub.configurationLimit = 3;

  boot.initrd.availableKernelModules =
    [ "ata_piix" "uhci_hcd" "virtio_pci" "sr_mod" "virtio_blk" ];

  fileSystems = let
    subvolume = name: {
      device = "/dev/disk/by-uuid/37618981-47f1-4d42-890e-ce6492b9972a";
      fsType = "btrfs";
      options = [ "subvol=@${name}" "compress=zstd" "noatime" ];
    };
  in {
    "/boot" = {
      device = "/dev/disk/by-label/BOOT";
      fsType = "vfat";
      options = [ "noatime" "umask=0077" ];
    };
    "/" = subvolume "root";
    "/home" = subvolume "home";
    "/nix" = subvolume "nix";
    "/var" = subvolume "var";
    "/run/swap" = subvolume "swap";
    "/mnt" = {
      device = "/dev/disk/by-uuid/581d2578-7695-4569-92b7-8557d7606417";
      fsType = "btrfs";
      options = [ "nofail" "compress=zstd" "noatime" ];
    };
  };

  swapDevices = [
    { device = "/run/swap/swapfile"; }
  ];

  colour.css = "#904000";

  networking = {
    hostName = "bruna";
    domain = "kir.elagin.me";

    useDHCP = false;

    interfaces.ens3 = {
      ipv4.addresses = [
        { address = "104.244.79.71"; prefixLength = 24; }
      ];
      ipv6.addresses = [
        { address = "2605:6400:30:fa9e:0000::ff90:4000"; prefixLength = 48; }
      ];
    };

    defaultGateway = {
      address = "104.244.79.1";
      interface = "ens3";
    };
    defaultGateway6 = {
      address = "2605:6400:30::1";
      metric = 256;
    };
  };

  networking.firewall.allowedTCPPorts = [ 11234 ];  # for testing

  environment.systemPackages = with pkgs; [
    git-annex
  ];

  nix.settings.max-jobs = 1;

  system.stateVersion = "23.05";
}
