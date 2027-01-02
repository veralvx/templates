# `nix fmt` (flake.nix's formatter): each tool on its own files -- the Nix by nixfmt, then deadnix
# and nixf-diagnose, the shell scripts by shfmt (as .editorconfig says), by extension, the hooks by
# their directory, as they have none, the justfile by just, by name, as `just --fmt` takes one. Its
# `check` is the flake's `format` check. The Python is ruff's (`just format`).
{ pkgs }:
pkgs.treefmt.withConfig {
  settings = {
    on-unmatched = "info";
    formatter = {
      nixfmt = {
        command = "nixfmt";
        includes = [ "*.nix" ];
      };
      # after nixfmt (priority), on what it wrote: dead code (deadnix; -L leaves a lambda's pattern
      # names, which a callPackage-style function takes used or not) and nixf's diagnostics (an
      # undefined variable, an unused `with`...), each failing on a finding
      deadnix = {
        command = "deadnix";
        options = [
          "--fail"
          "-L"
        ];
        includes = [ "*.nix" ];
        priority = 1;
      };
      nixf-diagnose = {
        command = "nixf-diagnose";
        includes = [ "*.nix" ];
        priority = 1;
      };
      shfmt = {
        command = "shfmt";
        options = [ "--write" ];
        includes = [
          "*.sh"
          ".githooks/*"
        ];
      };
      just = {
        command = "just";
        options = [
          "--fmt"
          "--unstable"
          "--justfile"
        ];
        includes = [ "justfile" ];
      };
    };
  };
  runtimeInputs = [
    pkgs.nixfmt
    pkgs.deadnix
    pkgs.nixf-diagnose
    pkgs.shfmt
    pkgs.just
  ];
}
