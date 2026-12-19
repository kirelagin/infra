# SPDX-FileCopyrightText: 2026 Kirill Elagin <https://kir.elagin.me/>
#
# SPDX-License-Identifier: MPL-2.0

{ pkgs, lanzaboote }:

let
  # Pin each PR’s diff so a later push to the PR cannot break a rebuild.
  pr = number: head: hash: pkgs.fetchpatch {
    name = "lanzaboote-pr-${toString number}.patch";
    url = "https://github.com/nix-community/lanzaboote/compare/${lanzaboote.rev}...${head}.diff";
    inherit hash;
  };

  src = pkgs.applyPatches {
    name = "lanzaboote-patched";
    src = lanzaboote.outPath;
    patches = [
      # Exclude selected specialisations from TPM unlock.
      (pr 694 "d19bb476991d23d07c21ff111e6076f8b3775f38" "sha256-Y2anI/4Jwt5SBrSz+NA7IgA5g0D9F5dxt+b+kz02G8M=")
      # Require all selected PCRs.
      (pr 693 "7fd716aba76c19692efdc9dd1d7e87876acf1e79" "sha256-ZOY/mPXAu9TIb0dS/4V/yOFYaoJ327H0Iq7ft7w3EZc=")
      # Stop on an installer failure before updating the policy.
      (pr 692 "591c3c2332cc8e3e011c8f3f3993d78a838ce6f7" "sha256-QfW9bIyba/jNK/fhX3VnLcJOl9XkWMrditiGeZ2Qz+8=")
    ];
    # Apply #692 last: #693 moves and reindents the body of the install hook.
    patchFlags = [ "-p1" "--ignore-whitespace" "--no-backup-if-mismatch" ];
  };
in
# The module and the installer must agree on the exclusion arguments.
import src {
  inherit pkgs;
  inherit (lanzaboote.inputs) rust-overlay;
  crane = lanzaboote.inputs.crane.mkLib pkgs;
}
