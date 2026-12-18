# SPDX-FileCopyrightText: 2020 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ config, pkgs, lib, flakes, ... }:

{
  imports = [
    ./home-device.nix
  ];

  config = {
    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.systemd-boot.configurationLimit = 5;
    boot.loader.efi.canTouchEfiVariables = true;

    hardware.enableRedistributableFirmware = lib.mkDefault true;

    powerManagement.cpuFreqGovernor = lib.mkDefault "powersave";
    services.throttled.extraConfig = import ./conf/throttled.nix;  # Not enabled by default
    services.thermald.enable = true;
    boot.extraModprobeConfig = ''
      options snd_hda_intel power_save=1
      options iwlwifi power_save=Y
    '';
    services.power-profiles-daemon.enable = lib.mkDefault true;
    services.tlp.enable = lib.mkDefault false;

    services.logind.settings.Login = {
      HandleLidSwitch = "suspend";
      HandleLidSwitchDocked = "suspend";
      HandleLidSwitchExternalPower = "suspend";
    };

    networking.networkmanager.enable = true;
    networking.modemmanager.enable = false;
    networking.nameservers = [];  # do not use harcoded dns
    users.users.kirelagin.extraGroups = [ "dialout" "networkmanager" ];

    security.tpm2 = {
      abrmd.enable = true;
      pkcs11.enable = true;
    };

    security.pam.services = {
      polkit-1.u2fAuth = true;
      sudo.u2fAuth = true;
    };

    services.resolved.enable = true;
    services.resolved.settings.Resolve = {
      "DNSSEC" = "true";
      "MulticastDNS" = true;
    };
    networking.firewall.allowedUDPPorts = [ 5353 ];

    time.timeZone = null;
    services.automatic-timezoned.enable = true;

    services.xserver.enable = true;
    services.xserver.xkb.layout = "us,ru";
    services.xserver.xkb.options = "grp:win_space_toggle,misc:typo,lv3:ralt_switch";

    services.libinput.enable = true;

    services.desktopManager.gnome.enable = true;
    services.displayManager.gdm.enable = true;
    programs.ssh.enableAskPassword = true;
    programs.ssh.askPassword = "${pkgs.callPackage ../../pkgs/ssh-askpass-gnome4 {}}/bin/gnome-ssh-askpass4";

    programs.geary.enable = true;

    services.fstrim.enable = true;
    boot.kernel.sysctl = {
      "vm.swappiness" = 1;
    };

    services.fwupd = {
      enable = true;
      extraRemotes = [ "lvfs-testing" ];
    };

    services.pcscd.enable = true;

    environment.systemPackages = with pkgs; [
      gptfdisk
      iotop
      iw
      wireguard-tools
    ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      powertop
      tpm2-tools
    ] ++ lib.optionals config.services.desktopManager.gnome.enable [
      pkgs.file-roller

      pkgs.gnome-firmware
      pkgs.gnome-themes-extra

      pkgs.gnomeExtensions.gsconnect
    ];

    # Allow containers to access the internet through NAT.
    networking.nat = {
      enable = true;
      internalInterfaces = ["ve-+"];
    };
    networking.firewall = {
      allowedTCPPortRanges = lib.mkIf config.services.desktopManager.gnome.enable [
        { from = 1716; to = 1764; }  # GSConnect
      ];
      allowedUDPPortRanges = lib.mkIf config.services.desktopManager.gnome.enable [
        { from = 1716; to = 1764; }  # GSConnect
      ];

      extraCommands = ''
        ip46tables -A FORWARD -i 've-+' -j ACCEPT
        ip46tables -A FORWARD -o 've-+' -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
      '';
      extraStopCommands = ''
        ip46tables -D FORWARD -o 've-+' -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || true
        ip46tables -D FORWARD -i 've-+' -j ACCEPT || true
      '';
    };

    services.pulseaudio.enable = false;
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      #alsa.support32Bit = true;
      pulse.enable = true;
    };

    services.pipewire.wireplumber.configPackages = [
      (pkgs.writeTextDir "share/wireplumber/bluetooth.lua.d/51-bluez-config.lua" ''
              bluez_monitor.properties = {
                      ["bluez5.enable-sbc-xq"] = true,
                      ["bluez5.enable-msbc"] = true,
                      ["bluez5.enable-hw-volume"] = true,
                      ["bluez5.headset-roles"] = "[ hsp_hs hsp_ag hfp_hf hfp_ag ]"
              }
      '')
    ];

    services.udev.packages = [
      (pkgs.writeTextFile {
        name = "nuphy-rules";
        text =
          let
            devices = [
              "2620" "1020"  # NuPhy IO Dongle + Upgrader
              "1026" "0720"  # NuPhy Kick75 IO + Upgrader
              "1028" "0722"  # NuPhy Air75 v3 + Upgrader
              "1030" "0730"  # NuPhy Node75
            ];
          in lib.flip lib.concatMapStrings devices (product: ''
            ACTION=="add", KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="19f5", ATTRS{idProduct}=="${product}", MODE="0660", TAG+="uaccess"
          '');
        destination = "/etc/udev/rules.d/70-nuphy.rules";
      })

      (pkgs.writeTextFile {
        name = "serial-rules";
        text = ''
          # Silicon Labs CP210x UART Bridge
          ACTION=="add", SUBSYSTEM=="tty", ATTRS{idVendor}=="10c4", ATTRS{idProduct}=="ea60", MODE="0660", TAG+="uaccess"
        '';
        destination = "/etc/udev/rules.d/70-serial.rules";
      })
    ];

  };
}
