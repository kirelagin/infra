# SPDX-FileCopyrightText: 2026 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ pkgs, hermes-agent }:

let
  inherit (pkgs) lib;
  upstream = hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default;
  lock = lib.importJSON ../flake.lock;
  hermesInput = lock.nodes.${lock.nodes.${lock.root}.inputs.hermes-agent};
  version = lib.removePrefix "v" hermesInput.original.ref;
in
upstream.override (old: {
  inherit version;
  # Use nixpkgs tools rather than upstream’s binary bundles, which require a
  # patchelf patch that does not apply to our pinned nixpkgs version.
  pmPackages = {
    ffmpeg = pkgs.ffmpeg-headless;
    inherit (pkgs) ripgrep uv;
    node = pkgs.nodejs_26;
    pnpm = pkgs.pnpm_12;
    inherit (upstream) python;
  };

  # The upstream hash is for its pinned pnpm, not nixpkgs’ pnpm 12.9.0.
  callPackage = if version == "1.0.6" then
    path: args:
      if toString path == "${hermes-agent}/nix/lib.nix" then
        old.callPackage path (args // {
          fetchPnpmDeps = attrs:
            if attrs.hash != "sha256-yTXKdx6TptAVSs7RJAe3wGVBnfvGR9lsGRs5FTuRcaM=" then
              throw "Hermes v1.0.6 pnpm hash changed; review the local override"
            else
              (old.callPackage ({ fetchPnpmDeps }: fetchPnpmDeps) { }) (attrs // {
                hash = "sha256-3qkK0BH9mGD5CwJlnP8gPwi5ZGd1EI5WXgClZ9bqhF0=";
              });
        })
      else
        old.callPackage path args
  else old.callPackage;
})
