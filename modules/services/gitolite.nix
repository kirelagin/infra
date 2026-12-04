# SPDX-FileCopyrightText: 2026 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ config, lib, pkgs, ... }:

{
  services.gitolite = {
    enable = true;
    user = "git";
    dataDir = "/mnt/state/gitolite";
    adminPubkey = builtins.elemAt config.users.users.kirelagin.openssh.authorizedKeys.keys 0;
  };

  # /mnt is nofail: never initialise Gitolite on the root filesystem when
  # the data filesystem is unavailable. The upstream module only creates
  # its default data directory.
  systemd.services.gitolite-state-directory = {
    description = "Create Gitolite state directory";
    requires = [ "mnt.mount" ];
    after = [ "mnt.mount" ];
    unitConfig.RequiresMountsFor = "/mnt";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/install -d -m 0750 -o ${config.services.gitolite.user} -g ${config.services.gitolite.group} ${config.services.gitolite.dataDir}";
    };
  };
  systemd.services.gitolite-init = {
    requires = [ "gitolite-state-directory.service" ];
    after = [ "gitolite-state-directory.service" ];
  };

  backups.paths = [ config.services.gitolite.dataDir ];
}
