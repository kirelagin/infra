# SPDX-FileCopyrightText: 2026 Kirill Elagin <https://kir.elagin.me/>
# SPDX-License-Identifier: MPL-2.0

{ config, lib, pkgs, ... }:

let
  hostname = "git.s.${config.networking.domain}";
  gitolite = config.services.gitolite;
  authelia = config.services.authelia.instances.main;
  inherit (authelia.settings.identity_providers.oidc) lifespans;
  proxy = config.services.oauth2-proxy;
  oauthLocation = {
    proxyPass = proxy.httpAddress;
    recommendedProxySettings = true;
    extraConfig = "auth_request off;";
  };
  scopes = [ "openid" "profile" "email" "offline_access" ];
  # CGit GitHub-Theme (AGPL-3.0).
  cgitThemeArchive = pkgs.fetchurl {
    url = "https://www.hackitu.de/cgithub/cgithub.tar.gz";
    hash = "sha256-M4eHre7MEKfWwRDhYmIOi3t7/4bliJBSy9ZtKN6hvh0=";
  };
  cgitThemeCss = pkgs.runCommand "cgit-theme.css" { } ''
    tar -xOzf ${cgitThemeArchive} cgithub/theme.css > "$out"
  '';
  highlightArchive = pkgs.fetchurl {
    url = "https://registry.npmjs.org/@highlightjs/cdn-assets/-/cdn-assets-11.11.1.tgz";
    hash = "sha256-KKBr9uvMIhjG6EK9tPHINTUIqMraWehREPkYkvVyYZU=";
  };
  highlightInit = pkgs.writeText "cgit-highlight-init.js" ''
    const blob = document.querySelector('#cgit table.blob td.lines pre code');
    const filename = document.querySelector('#cgit div.path a:last-child')?.textContent;
    if (blob) {
        const extension = filename?.split('.').pop();
        if (extension && hljs.getLanguage(extension)) blob.classList.add('language-' + extension);
        hljs.highlightElement(blob);
    }
    document.querySelectorAll('#cgit .markdown-body pre code').forEach(block => hljs.highlightElement(block));
  '';
  cgitHighlighting = pkgs.runCommand "cgit-highlighting" { } ''
    mkdir -p "$out"
    tar -xzf ${highlightArchive} -C "$out" --strip-components=1 \
      package/LICENSE package/highlight.min.js package/styles/github.min.css package/styles/github-dark.min.css
    cp ${highlightInit} "$out/init.js"
  '';
  cgitThemeHead = pkgs.writeText "cgit-theme-head.html" ''
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="stylesheet" href="/cgit-highlighting/styles/github.min.css" media="(prefers-color-scheme: light)">
    <link rel="stylesheet" href="/cgit-highlighting/styles/github-dark.min.css" media="(prefers-color-scheme: dark)">
    <link rel="stylesheet" href="/cgit-theme.css">
    <script defer src="/cgit-highlighting/highlight.min.js"></script>
    <script defer src="/cgit-highlighting/init.js"></script>
  '';
  cgitReadme = pkgs.writeShellScript "cgit-readme" ''
    set -e
    printf '%s\n' '<div class="markdown-body">'
    ${lib.getExe pkgs.cmark-gfm} --validate-utf8 -e table -e strikethrough -e autolink -e tasklist
    printf '%s\n' '</div>'
  '';
in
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
      ExecStart = "${pkgs.coreutils}/bin/install -d -m 0750 -o ${gitolite.user} -g ${gitolite.group} ${gitolite.dataDir}";
    };
  };
  systemd.services.gitolite-init = {
    requires = [ "gitolite-state-directory.service" ];
    after = [ "gitolite-state-directory.service" ];
    preStart = let
      gitConfig = pkgs.writeText "gitolite-gitconfig" ''
        [init]
          defaultBranch = main
      '';
    in ''
      configDir=${lib.escapeShellArg "${gitolite.dataDir}/.config/git"}
      configFile="$configDir/config"
      ${pkgs.coreutils}/bin/install -d -m 0700 "$configDir"
      if [ -e "$configFile" ] && [ ! -L "$configFile" ]; then
        echo "Refusing to replace existing Gitolite Git config" >&2
        exit 1
      fi
      ${pkgs.coreutils}/bin/ln -sfn ${gitConfig} "$configFile"
    '';
  };

  backups.paths = [ gitolite.dataDir ];

  assertions = [
    {
      assertion = gitolite.enable && authelia.enable;
      message = "Private cgit requires Gitolite and the main Authelia instance";
    }
  ];

  services.cgit.${hostname} = {
    enable = true;
    inherit (gitolite) user group;
    scanPath = "${gitolite.dataDir}/repositories";
    gitHttpBackend.enable = false;
    settings = {
      about-filter = "${cgitReadme}";
      enable-http-clone = false;
      enable-html-serving = false;
      head-include = "${cgitThemeHead}";
      readme = [ ":README.md" ":README.markdown" ];
      remove-suffix = true;
      section-from-path = 1;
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

  # The client ID binds the refresh grant. Only the cookie key must survive
  # a reboot; keep the client secret stable across independent service restarts.
  systemd.services.cgit-credentials = let
    consumers = [ "authelia-main.service" "oauth2-proxy.service" ];
  in {
    description = "Prepare cgit OIDC credentials";
    requiredBy = consumers;
    before = consumers;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "cgit-oidc";
      RuntimeDirectoryMode = "0700";
      RuntimeDirectoryPreserve = "yes";
      StateDirectory = "cgit-oidc";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
    path = [ pkgs.openssl pkgs.coreutils ];
    script = ''
      set -euo pipefail
      cd "$RUNTIME_DIRECTORY"
      if [[ ! -e client ]]; then
        openssl rand -hex 32 | tr -d '\n' > client.new
        mv client.new client
      fi
      openssl passwd -6 -stdin < client > verifier

      cd "$STATE_DIRECTORY"
      if [[ ! -e cookie ]]; then
        openssl rand -base64 32 | tr '+/' '-_' | tr -d '\n' > cookie.new
        mv cookie.new cookie
      fi
    '';
  };

  systemd.services.authelia-main.serviceConfig.LoadCredential = [ "cgit-verifier:/run/cgit-oidc/verifier" ];

  services.authelia.instances.main.settings.identity_providers.oidc.clients = [
    {
      client_id = proxy.clientID;
      client_name = "cgit";
      client_secret = ''{{ mustEnv "CREDENTIALS_DIRECTORY" | printf "%s/cgit-verifier" | secret }}'';
      authorization_policy = "owner_only";
      token_endpoint_auth_method = "client_secret_basic";
      require_pkce = true;
      pkce_challenge_method = "S256";
      redirect_uris = [ proxy.redirectURL ];
      grant_types = [ "authorization_code" "refresh_token" ];
      response_types = [ "code" ];
      inherit scopes;
    }
  ];

  services.oauth2-proxy = {
    enable = true;
    provider = "oidc";
    oidcIssuerUrl = (lib.head authelia.settings.session.cookies).authelia_url;
    clientID = "cgit";
    clientSecretFile = "/run/cgit-oidc/client";
    redirectURL = "https://${hostname}/oauth2/callback";
    scope = lib.concatStringsSep " " scopes;
    email.domains = [ "*" ]; # Authelia enforces owner_only.
    reverseProxy = true;
    trustedProxyIP = [ "127.0.0.1" ];
    upstream = "static://404";
    cookie = {
      name = "__Host-cgit";
      secretFile = "/var/lib/cgit-oidc/cookie";
      refresh = lifespans.access_token;
      expire = lifespans.refresh_token;
    };
    extraConfig = {
      code-challenge-method = "S256";
      cookie-samesite = "lax";
    };
  };

  services.nginx.virtualHosts.${hostname} = {
    forceSSL = true;
    enableACME = true;
    extraConfig = ''
      auth_request /oauth2/auth;
      auth_request_set $cgit_cookie $upstream_http_set_cookie;
      add_header Set-Cookie $cgit_cookie always;
      error_page 401 = /oauth2/start;
    '';
    locations."= /cgit-theme.css".alias = "${cgitThemeCss}";
    locations."^~ /cgit-highlighting/".alias = "${cgitHighlighting}/";
    locations."= /oauth2/callback" = oauthLocation;
    locations."= /oauth2/sign_out" = oauthLocation;
    locations."= /oauth2/start" = oauthLocation // {
      extraConfig = ''
        internal;
        auth_request off;
        proxy_set_header X-Auth-Request-Redirect $request_uri;
      '';
    };
    locations."= /oauth2/auth" = {
      proxyPass = proxy.httpAddress;
      recommendedProxySettings = false;
      extraConfig = ''
        internal;
        auth_request off;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header Authorization "";
        proxy_set_header Host ${hostname};
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host ${hostname};
        proxy_set_header X-Forwarded-For $remote_addr;
      '';
    };
  };
}
