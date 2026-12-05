# SPDX-FileCopyrightText: 2026 Kirill Elagin <https://kir.elagin.me/>
# SPDX-License-Identifier: MPL-2.0

{ config, lib, ... }:

let
  hostname = "git.s.${config.networking.domain}";
  gitolite = config.services.gitolite;
  authelia = config.services.authelia.instances.main;
  authAddress = lib.removeSuffix "/" (lib.removePrefix "tcp://" authelia.settings.server.address);
  authLocation = "/_authelia/authz";
in
{
  assertions = [
    {
      assertion = gitolite.enable && authelia.enable;
      message = "Private cgit requires Gitolite and the main Authelia instance";
    }
  ];

  services.cgit.${hostname} = {
    enable = true;
    inherit (gitolite) user group;
    repos.infra.path = "${gitolite.dataDir}/repositories/kirelagin/infra.git";
    gitHttpBackend.enable = false;
    settings = {
      enable-http-clone = false;
      enable-html-serving = false;
    };
  };

  # Gitolite repositories are private to the git account. Give this CGI
  # read-only access, without access to the account's SSH or Gitolite config.
  systemd.services."fcgiwrap-cgit-${hostname}" = {
    unitConfig.RequiresMountsFor = gitolite.dataDir;
    serviceConfig = {
      ReadOnlyPaths = [ gitolite.dataDir ];
      InaccessiblePaths = map (path: "-${gitolite.dataDir}/${path}") [ ".ssh" ".gitolite" ".gitolite.rc" ];
    };
  };

  services.authelia.instances.main.settings.access_control.rules = [
    {
      domain = hostname;
      subject = "user:kirelagin";
      policy = "two_factor";
    }
  ];

  services.nginx.virtualHosts.${hostname} = {
    forceSSL = true;
    enableACME = true;
    extraConfig = ''
      auth_request ${authLocation};
      auth_request_set $cgit_login_url $upstream_http_location;
      error_page 401 =302 $cgit_login_url;
    '';
    locations."= ${authLocation}" = {
      proxyPass = "http://${authAddress}/api/authz/auth-request";
      recommendedProxySettings = false;
      extraConfig = ''
        internal;
        auth_request off;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header Authorization "";
        proxy_set_header X-Original-Method $request_method;
        proxy_set_header X-Original-URL https://${hostname}$request_uri;
        proxy_set_header X-Forwarded-For $remote_addr;
      '';
    };
  };
}
