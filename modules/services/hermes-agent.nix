# SPDX-FileCopyrightText: Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ config, flakes, lib, pkgs, ... }:

let
  hostHome = "/mnt/state/hermes/home";
  workspaceDir = "/mnt/state/hermes/workspace";
  gcRootsDir = "/mnt/state/hermes/gcroots";
  hostGcRootsDir = "/nix/var/nix/gcroots/hermes";
  dataDir = "/mnt/data/hermes";
  pagesDir = "${dataDir}/pages";
  favicon = pkgs.runCommand "hermes-favicon.png" { } ''
    ${lib.getExe pkgs.librsvg} --output "$out" ${./hermes-favicon.svg}
  '';
  workspaceInstructions = pkgs.writeText "hermes-workspace-AGENTS.md" ''
    # Workspace storage

    `${workspaceDir}` is the default working directory, shared by sessions that use it.
    It persists across container restarts but is not backed up. Use it for scratch work.
    Save valuable final deliverables and any files you want to keep in `${dataDir}`,
    which is included in the regular file backup.
  '';
  guestHermes = config.containers.hermes.config.services.hermes-agent;
  guestHome = "${guestHermes.stateDir}/.hermes";
  desktopPluginsDir = "${guestHome}/desktop-plugins";
  # Reserve this 64 Ki-ID range for Hermes on Bruna, above nspawn's pick range.
  privateUsersBase = 1879048192;
  gatewayOOMScoreAdjust = -900;
  hermesId = 976;
  hermesUserManager = "user@${toString hermesId}.service";
  shiftedId = toString (privateUsersBase + hermesId);
  veth = "ve-hermes";
  domain = config.networking.domain;
  webappHost = "agents.s.${domain}";
  webappUrl = "https://${webappHost}";
  webappPort = 9120;
  oidcClient = "hermes";
  oidcPolicy = "owner_only";
  oidcScopes = [ "openid" "profile" "email" "offline_access" ];
  addresses = {
    hostAddress = "172.31.148.1";
    localAddress = "172.31.148.2";
  };
  advancedDelegation = pkgs.runCommand "advanced-delegation" {
    src = "${flakes.hermes-official-plugins}/advanced-delegation";
  } ''
    cp -r "$src" "$out"
  '';
  heraldPush = pkgs.fetchFromGitHub {
    name = "herald-push";
    owner = "Giton22";
    repo = "hermes-herald-push";
    # v0.7.2, matching Kyllene's PushApi.
    rev = "47297c5e2e2779e6895736e46f6e79ad91050e1d";
    hash = "sha256-YCqQcdtcX3WuxZviu9/xDBKxASpPYuomalTw7xaYSjw=";
  };
  writableOfficialPlugins = {
    memory-wiki = [
      "plugin.yaml"
      "__init__.py"
      "dashboard/manifest.json"
      "dashboard/dist/index.js"
      "dashboard/plugin_api.py"
      "dashboard/memory_wiki_core.py"
      "desktop/plugin.js"
    ];
  };
  readingWidth = pkgs.runCommand "hermes-reading-width" { } ''
    install -Dm644 ${../../pkgs/hermes-plugins/reading-width.js} "$out/plugin.js"
  '';
  lock = lib.importJSON ../../flake.lock;
  hermesInput = lock.nodes.${lock.nodes.${lock.root}.inputs.hermes-agent};
  hermesVersion = lib.removePrefix "v" hermesInput.original.ref;
  hermesPackage = guestHermes.package;
  nameservers = lib.filter (address: !(lib.hasInfix ":" address)) config.networking.nameservers;
  exportInGuest = pkgs.writeShellScript "hermes-export" ''
    set -eu
    umask 077
    tmp=$(${pkgs.coreutils}/bin/mktemp -d -- "${workspaceDir}/.hermes-backup.XXXXXXXXXX")
    trap '${pkgs.coreutils}/bin/rm -rf -- "$tmp"' EXIT
    export HERMES_HOME=${guestHome} HOME=${guestHermes.stateDir} TMPDIR="$tmp" TZ=UTC

    ${lib.getExe hermesPackage} \
      backup --output "$tmp/hermes.zip" >&2
    ${pkgs.coreutils}/bin/cat -- "$tmp/hermes.zip"
  '';
in
{
  networking.nat = {
    enable = true;
    externalInterface = config.networking.defaultGateway.interface;
    internalInterfaces = [ veth ];
  };

  services.authelia.instances.main.settings.identity_providers.oidc.clients = [
    {
      client_id = oidcClient;
      client_name = "Hermes";
      authorization_policy = oidcPolicy;
      public = true;
      token_endpoint_auth_method = "none";
      require_pkce = true;
      pkce_challenge_method = "S256";
      redirect_uris = [ "${webappUrl}/auth/callback" ];
      grant_types = [ "authorization_code" "refresh_token" ];
      response_types = [ "code" ];
      scopes = oidcScopes;
    }
  ];

  services.nginx.virtualHosts.${webappHost} = {
    forceSSL = true;
    enableACME = true;
    extraConfig = ''
      client_max_body_size 64m;
    '';
    locations."/" = {
      proxyPass = "http://${addresses.localAddress}:${toString webappPort}";
      proxyWebsockets = true;
      recommendedProxySettings = true;
    };
    locations."= /apple-touch-icon.png".alias = "${favicon}";
  };

  # Only the explicitly published tree is exposed; no directory listings or
  # symlinks (including a symlink replacing pagesDir) are followed.
  services.nginx.virtualHosts."pages.${webappHost}" = {
    forceSSL = true;
    enableACME = true;
    locations."/".return = "404";
    locations."= /hermes".return = "301 /hermes/";
    locations."/hermes/" = {
      alias = "${pagesDir}/";
      extraConfig = ''
        autoindex off;
        disable_symlinks on;
      '';
    };
  };

  systemd.tmpfiles.rules = map (path: "d ${path} 0750 ${shiftedId} ${shiftedId} - -") [ hostHome workspaceDir dataDir ] ++ [
    "d ${gcRootsDir} 0700 ${shiftedId} ${shiftedId} - -"
    "C ${workspaceDir}/AGENTS.md 0640 ${shiftedId} ${shiftedId} - ${workspaceInstructions}"
    # Traverse the parent without granting nginx permission to list it. Only
    # published files and directories should be made readable by the publisher.
    "a+ ${dataDir} - - - - user:${config.services.nginx.user}:--x"
    "d ${pagesDir} 0755 ${shiftedId} ${shiftedId} - -"
  ];

  # Nix scans real subdirectories of gcroots, not symlinks to directories.
  systemd.mounts = [
    {
      what = gcRootsDir;
      where = hostGcRootsDir;
      type = "none";
      # nofail keeps local-fs.target from waiting on this post-tmpfiles mount.
      options = "bind,ro,nofail";
      wantedBy = [ "multi-user.target" ];
      requires = [ "systemd-tmpfiles-setup.service" ];
      after = [ "systemd-tmpfiles-setup.service" ];
      unitConfig.RequiresMountsFor = gcRootsDir;
    }
  ];

  systemd.services.nix-gc.unitConfig.RequiresMountsFor =
    lib.mkIf config.nix.gc.automatic hostGcRootsDir;

  containers.hermes = addresses // {
    autoStart = true;
    ephemeral = true;
    privateNetwork = true;
    privateUsers = privateUsersBase;
    # Fixed UID ranges otherwise default to no root image ownership adjustment.
    extraFlags = [ "--private-users-ownership=auto" ];
    # The host Nix daemon must resolve the same absolute root path as the guest.
    bindMounts = lib.genAttrs [ workspaceDir dataDir gcRootsDir ] (_: { isReadOnly = false; }) // {
      ${guestHome} = {
        hostPath = hostHome;
        isReadOnly = false;
      };
    };

    config = { config, pkgs, ... }:
    let
      upstreamPackage = flakes.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default;
      gateway = config.systemd.services.hermes-agent;
      homeSetupScript = "${gateway.environment.HERMES_HOME}/home-setup.sh";
      # Keep this marker in the transient home, independent of XDG overrides.
      homeSetupMarker = "${gateway.environment.HOME}/.cache/hermes/home-setup-done";
    in
    {
      imports = [ flakes.hermes-agent.nixosModules.default ];

      system.stateVersion = "26.05";
      # Guest PID 1 inherits the host launch score. Keep other services at the
      # normal score unless they explicitly opt in to protection.
      systemd.settings.Manager.DefaultOOMScoreAdjust = 0;
      networking.nameservers = nameservers;
      networking.firewall.interfaces.eth0.allowedTCPPorts = [ webappPort ];
      nix.enable = false;
      environment.variables.NIX_REMOTE = "daemon";
      environment.etc."nix/nix.conf".text = ''
        experimental-features = nix-command flakes
      '';
      # nix.registry is inactive with nix.enable = false. Keep the input's
      # store-path context so the guest closure includes the pinned checkout.
      environment.etc."nix/registry.json".text = builtins.toJSON {
        version = 2;
        flakes = [
          {
            exact = true;
            from = { type = "indirect"; id = "nixpkgs"; };
            to = {
              type = "path";
              path = flakes.nixpkgs.outPath;
              inherit (flakes.nixpkgs) rev narHash lastModified;
            };
          }
        ];
      };

      users.users.hermes.uid = hermesId;
      users.groups.hermes.gid = hermesId;
      systemd.tmpfiles.rules = [
        "d ${desktopPluginsDir} 0750 hermes hermes - -"
        "L+ ${desktopPluginsDir}/hermes-reading-width - - - - ${readingWidth}"
        # Retire the old standalone Desktop link without following it.
        "r ${desktopPluginsDir}/nix-managed-memory-wiki - - - -"
      ];

      services.hermes-agent = {
        enable = true;
        # Upstream uses group-writable config when the guest CLI is installed.
        addToSystemPackages = true;
        package = upstreamPackage.override (old: {
          version = hermesVersion;
          # v0.23.6's shared pnpm store hash is stale. Intercept only its
          # lib.nix fetcher, preserving all other callPackage wiring and args.
          # Drop this workaround when updating beyond the affected release.
          callPackage = if hermesVersion == "0.23.6" then
            path: args:
              if toString path == "${flakes.hermes-agent}/nix/lib.nix" then
                old.callPackage path (args // {
                  fetchPnpmDeps = attrs:
                    if attrs.hash != "sha256-8JPO+5OnNHoz6gW6bgaCWo59i1wy2sqFY2yQoRudU/k=" then
                      throw "Hermes v0.23.6 pnpm hash changed; review the local workaround"
                    else
                      (old.callPackage ({ fetchPnpmDeps }: fetchPnpmDeps) { }) (attrs // {
                        hash = "sha256-qdy4ga02l4PsI3Ggo8E6W1wihgCQVsLf3MNZhik47HU=";
                      });
                })
              else
                old.callPackage path args
          else old.callPackage;
          # Patch the Python package built by uv2nix, not the outer wrapper,
          # which only assembles the already-built virtual environment.
          uv2nix = lib.updateManyAttrsByPath [
            {
              path = [ "lib" "workspace" "loadWorkspace" ];
              update = loadWorkspace: args:
                let workspace = loadWorkspace args;
                in workspace // {
                  mkPyprojectOverlay = options: final: prev:
                    let packages = workspace.mkPyprojectOverlay options final prev;
                    in packages // lib.optionalAttrs (packages ? hermes-agent) {
                      hermes-agent = packages.hermes-agent.overrideAttrs (attrs: {
                        patches = (attrs.patches or [ ]) ++ [
                          ../../patches/hermes-agent/reset-tool-oom-score.patch
                          ../../patches/hermes-agent/clamp-backup-zip-timestamps.patch
                        ];
                      });
                    };
                };
            }
          ] old.uv2nix;
          # Use the guest's stable tools instead of upstream's binary bundles.
          pmPackages = {
            ffmpeg = pkgs.ffmpeg-headless;
            inherit (pkgs) ripgrep uv;
            node = pkgs.nodejs_26;
            pnpm = pkgs.pnpm_12;
            inherit (upstreamPackage) python;
          };
        });
        workingDirectory = workspaceDir;
        extraPackages = with pkgs; [
          nix
          librsvg  # vision_analyze: SVG rasterisation
          poppler-utils  # read_file: PDF text coverage checks
        ];
        extraPlugins = [ advancedDelegation heraldPush ];
        # Install ordinary files with fresh mtimes for ZIP backup. Hermes can
        # then publish the writable Desktop copy and stamp its pairing marker.
        hermesHomeFiles = lib.concatMapAttrs (name: files:
          lib.listToAttrs (map (file: {
            name = "plugins/nixos-${name}/${file}";
            # The module copies store paths but treats nested store strings as text.
            value = builtins.path { path = "${flakes.hermes-official-plugins}/${name}/${file}"; };
          }) files)
        ) writableOfficialPlugins;
        settings = {
          plugins = {
            enabled = [ "advanced-delegation" "herald-push" ] ++ builtins.attrNames writableOfficialPlugins;
            disabled = [
              "hermes-achievements"
              # Bundled auth backends auto-load unless explicitly disabled.
              "dashboard_auth/basic"
              "dashboard_auth/drain"
              "dashboard_auth/nous"
              "dashboard_auth/session_token"
            ];
          };
        };
      };

      # Hermes's native managed scope pins only deployment wiring; it does not
      # replace the user's config.yaml or .env, or lock settings globally.
      environment.etc."hermes/config.yaml".source = (pkgs.formats.yaml { }).generate "hermes-webapp.yaml" {
        webapp = {
          enabled = true;
          # The pinned gateway accepts loopback or wildcard binds only.
          host = "0.0.0.0";
          port = webappPort;
          public_url = webappUrl;
        };
        dashboard = {
          trusted_proxies = [ addresses.hostAddress ];
          # A blank OIDC env secret falls back to YAML; pin both as public.
          oauth.self_hosted.client_secret = "";
        };
      };
      environment.etc."hermes/.env".text = ''
        HERMES_DASHBOARD_OIDC_ISSUER=https://auth.s.${domain}
        HERMES_DASHBOARD_OIDC_CLIENT_ID=${oidcClient}
        HERMES_DASHBOARD_OIDC_SCOPES=${lib.concatStringsSep " " oidcScopes}
        HERMES_DASHBOARD_OIDC_CLIENT_SECRET=
      '';

      systemd.services.hermes-home-setup = {
        description = "Set up the Hermes guest home";
        # Let a fresh user manager see any units installed by the optional setup.
        before = [ hermesUserManager ];
        wantedBy = [ hermesUserManager ];
        unitConfig.ConditionPathExists = [ homeSetupScript "!${homeSetupMarker}" ];
        environment = {
          inherit (gateway.environment) HOME HERMES_HOME NIX_REMOTE;
          # Use the final PATH instead of adding the default service tools again.
          PATH = lib.mkForce gateway.environment.PATH;
        };
        serviceConfig = {
          Type = "oneshot";
          TimeoutStartSec = "20s";
          TimeoutStopSec = "2s";
          WorkingDirectory = gateway.environment.HOME;
          inherit (gateway.serviceConfig)
            User Group UMask NoNewPrivileges PrivateTmp ProtectHome ProtectSystem ReadWritePaths;
        };
        script = ''
          set -e
          ${lib.getExe pkgs.bash} "$HERMES_HOME/home-setup.sh"
          mkdir -p -- "$HOME/.cache/hermes"
          touch -- "$HOME/.cache/hermes/home-setup-done"
        '';
      };

      systemd.services.hermes-agent = {
        wants = [ "hermes-home-setup.service" ];
        after = [ "hermes-home-setup.service" ];
        serviceConfig = {
          OOMPolicy = "continue";  # A tool subprocess being OOM-killed must not stop the gateway.
          OOMScoreAdjust = gatewayOOMScoreAdjust;
          ReadWritePaths = [ dataDir gcRootsDir ];
          SupplementaryGroups = [ "systemd-journal" ];
        };
        environment = {
          # Opt out of the upstream all-or-nothing settings write guard.
          HERMES_MANAGED = lib.mkForce "false";
          NIX_REMOTE = "daemon";
          HERMES_MANAGED_DIR = "/etc/hermes";
        };
      };
    };
  };

  systemd.services."container@hermes" = {
    unitConfig.RequiresMountsFor = hostGcRootsDir;
    serviceConfig = {
      # Seed the inherited floor on the host; the guest's private user
      # namespace cannot lower it on its own.
      OOMScoreAdjust = gatewayOOMScoreAdjust;
      MemoryMax = "1.5G";
      MemorySwapMax = "2G";
    };
  };

  backups.streams.hermes = {
    filename = "hermes.zip";
    command = toString (pkgs.writeShellScript "hermes-backup-stream" ''
      exec ${pkgs.systemd}/bin/systemd-run --machine=hermes --uid=hermes \
        --pipe --wait --quiet ${exportInGuest}
    '');
  };
}
