# {{project-name}}'s flake: the toolchain rust-toolchain.toml pins -- rust-overlay reads that
# file, so the MSRV is written once and rustup and Nix build with the same compiler -- the
# tools `just checks` and `just release` run, and CI's checks as derivations.
#
#   nix develop          the shell: the toolchain, just, dprint, cog, git-cliff, cargo-audit,
#                        cargo-mutants, cargo-llvm-cov, zizmor, lychee...
#   nix develop .#miri   nightly with Miri (`just miri` enters it on its own)
#   nix fmt              nixfmt (then deadnix and nixf-diagnose), shfmt (as .editorconfig
#                        says) and just's own, through treefmt; `nix fmt -- --ci` (`just
#                        nix`) formats, and fails if that changed a file or found a lint
#   nix flake check      clippy, rustfmt, rustdoc and the tests, the format (`nix fmt`'s
#                        verdict), the shell (`just shell-check`), the workflows
#                        (actionlint, `just zizmor`), the local links (`just links
#                        --offline`) and CITATION.cff where there is one (its schema),
#                        offline in the sandbox
{%- if project_kind != "lib" %}
#                        -- and the pins: dist-workspace.toml's cargo-dist-version, the
#                        shell's dist (`just pins-update` moves it)
#   nix build            the binary, as ./result/bin/{{project-name}}
{%- endif %}
{%- if project_kind != "lib" and container_image %}
#   nix build .#image    the binary as an OCI image (Linux): a gzipped docker-archive
{%- endif %}
#
# flake.lock pins nixpkgs and rust-overlay; `nix flake update` (or Dependabot's) moves them --
# first, to raise the MSRV past the newest stable release the locked rust-overlay knows.
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, rust-overlay, ... }:
    let
      inherit (nixpkgs) lib;
      # nixpkgs-unstable's platforms: it dropped x86_64-darwin in 26.11
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # name, version, description, licence and repository from the manifests, so a release's
      # bump is the flake's
      manifest = lib.importTOML ./Cargo.toml;
{%- if project_kind == "workspace" %}
      inherit (manifest.workspace.package) version license repository;
      cargoPackage = (lib.importTOML ./crates/{{project-name}}/Cargo.toml).package;
{%- elsif project_kind == "lib" %}
      inherit (manifest.package) version;
      cargoPackage = manifest.package;
{%- else %}
      inherit (manifest.package) version license repository;
      cargoPackage = manifest.package;
{%- endif %}
      pname = cargoPackage.name;

      # what a build reads: the repository less its tooling and contributor docs, so editing
      # those rebuilds nothing, while a new build.rs, examples/ or benches/ is in without a
      # word; README.md and the licences stay, for a crate that `include_str!`s them
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.difference ./. (
          lib.fileset.unions (
            map lib.fileset.maybeMissing [
              ./.cargo/mutants.toml
              ./.gitattributes
              ./.githooks
              ./.github
              ./.gitignore
              ./AGENTS.md
              ./CHANGELOG.md
              ./CITATION.cff
              ./CODE_OF_CONDUCT.md
              ./CONTRIBUTING.md
              ./SECURITY.md
              ./cliff.toml
              ./cog.toml
              ./dist-workspace.toml
              ./dprint.json
              ./flake.lock
              ./flake.nix
              ./justfile
              ./lychee.toml
            ]
          )
        );
      };

      perSystem =
        pkgs:
        let
          rust-bin = rust-overlay.lib.mkRustBin { } pkgs;
          toolchain = rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
          # `just coverage`'s. nixpkgs' 0.9.4 fails its own test issue520, which expects a cargo
          # build directory its cargo no longer lays out, so the binary cache has none: that test
          # skipped while nixpkgs carries 0.9.4 -- a later version is nixpkgs' own, cached
          cargo-llvm-cov =
            if pkgs.cargo-llvm-cov.version == "0.9.4" then
              pkgs.cargo-llvm-cov.overrideAttrs (old: {
                checkFlags = (old.checkFlags or [ ]) ++ [ "--skip=issue520" ];
              })
            else
              pkgs.cargo-llvm-cov;
{%- if project_kind != "lib" %}
          # The shell's dist, which cargo-dist-version follows. nixpkgs' 0.34.0 writes a user job's
          # call as `uses: $/.github/workflows/...` (upstream's template, its main's too), which
          # GitHub refuses, and release.yml's `dist plan` refuses a corrected file: 0.33.1, the last
          # to write `./`, while nixpkgs carries 0.34.0
          cargo-dist =
            if pkgs.cargo-dist.version == "0.34.0" then
              pkgs.cargo-dist.overrideAttrs (
                finalAttrs: old: {
                  version = "0.33.1";
                  src = old.src.override {
                    tag = "v0.33.1";
                    hash = "sha256-x42riJdBbh2BgoT9A/lqapXx8WJWves0jUHTcuMlk30=";
                  };
                  cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
                    inherit (finalAttrs) src;
                    hash = "sha256-g5g6sOxHZCB8unb1+AD0r2c8M2zGAl0tf5y5R06OJ+o=";
                  };
                }
              )
            else
              pkgs.cargo-dist;
{%- endif %}
          rustPlatform = pkgs.makeRustPlatform {
            cargo = toolchain;
            rustc = toolchain;
          };
          # `nix fmt`: each tool on its own files -- the shell scripts by extension, the hooks by
          # their directory, as they have none, the justfile by name, as `just --fmt` takes one.
          # The Rust is rustfmt's (`just fmt`).
          formatter = pkgs.treefmt.withConfig {
            settings = {
              on-unmatched = "info";
              formatter = {
                nixfmt = {
                  command = "nixfmt";
                  includes = [ "*.nix" ];
                };
                # after nixfmt (priority), on what it wrote: dead code (deadnix; -L leaves a
                # lambda's pattern names, which a callPackage-style function takes used or not) and
                # nixf's diagnostics (an undefined variable, an unused `with`...), each failing on a
                # finding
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
          };
          common = {
            inherit version src;
            cargoLock.lockFile = ./Cargo.lock;
          };
          # a check: one cargo command, offline against the vendored lock, a stamp for output
          cargoCheck =
            name: command:
            rustPlatform.buildRustPackage (
              common
              // {
                pname = "${pname}-${name}";
                buildPhase = ''
                  runHook preBuild
                  ${command}
                  runHook postBuild
                '';
                doCheck = false;
                installPhase = ''
                  runHook preInstall
                  touch $out
                  runHook postInstall
                '';
              }
            );
{%- if project_kind != "lib" %}
          # the release build, its tests run by buildRustPackage's checkPhase
          package = rustPlatform.buildRustPackage (
            common
            // {
              inherit pname;
{%- if project_kind == "workspace" %}
              cargoBuildFlags = [ "--package=${pname}" ];
              cargoTestFlags = [ "--workspace" ];
{%- endif %}
              meta = {
                inherit (cargoPackage) description;
                homepage = repository;
                # the SPDX expression's licence identifiers: its operators, parentheses and
                # `WITH` exceptions aside
                license = map lib.getLicenseFromSpdxId (
                  lib.subtractLists [ "" "AND" "OR" ] (
                    lib.filter lib.isString (builtins.split "[ ()]+|WITH [^ ()]+" license)
                  )
                );
                mainProgram = pname;
              };
            }
          );
{%- endif %}
{%- if project_kind != "lib" and container_image %}
          # the binary as an OCI image: its closure alone -- no base image, no /bin/sh -- run as
          # nobody. `.#image.stream` streams the archive uncompressed (image.yml's: no second
          # copy of the closure in the store)
          image = pkgs.dockerTools.buildLayeredImage {
            name = pname;
            tag = version;
            # std::env::temp_dir's default; the image has no other
            extraCommands = "mkdir -m 1777 tmp";
            config = {
              Entrypoint = [ (lib.getExe package) ];
              # nobody: nothing in it needs root, and a numeric user needs no /etc/passwd
              User = "65534:65534";
              # what GHCR reads (docs.github.com, "Working with the Container registry"): the
              # source links the image to its repository
              Labels = {
                "org.opencontainers.image.title" = pname;
                "org.opencontainers.image.description" = cargoPackage.description;
                "org.opencontainers.image.version" = version;
                "org.opencontainers.image.source" = repository;
                "org.opencontainers.image.licenses" = license;
              };
            };
          };
          # Linux's alone: an image's binary is Linux's
          linux = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { inherit image; };
{%- endif %}
        in
        {
{%- if project_kind != "lib" and container_image %}
          packages = {
            default = package;
          }
          // linux;
{%- elsif project_kind != "lib" %}
          packages.default = package;
{%- endif %}
          checks = {
            clippy = cargoCheck "clippy" "cargo clippy --workspace --all-targets --all-features --locked --offline -- -D warnings";
            fmt = cargoCheck "fmt" "cargo fmt --all -- --check";
            doc = cargoCheck "doc" "RUSTDOCFLAGS='-D warnings' cargo doc --workspace --no-deps --all-features --locked --offline";
            # the formatter's verdict on the whole tree: what `nix fmt` would change fails it
            format = formatter.check ./.;
            # `just shell-check` on a copy, in a repository of its own: it lists the scripts git
            # does not ignore. The sandbox has no /usr/bin/env, which the script recipes name:
            # their bash is named by its path instead (to `just shell-check`, the same shell
            # either way).
            shell =
              pkgs.runCommand "shell"
                {
                  nativeBuildInputs = [
                    pkgs.just
                    pkgs.jq
                    pkgs.gitMinimal
                    pkgs.shellcheck
                    pkgs.shfmt
                  ];
                }
                ''
                  cp -r ${./.} "$TMPDIR/project"
                  chmod -R u+w "$TMPDIR/project"
                  cd "$TMPDIR/project"
                  export HOME="$TMPDIR"
                  substituteInPlace justfile \
                    --replace-fail '#!/usr/bin/env bash' '#!${pkgs.bash}/bin/bash'
                  git init --quiet
                  git add --all
                  just shell-check
                  touch $out
                '';
            # actionlint and zizmor on a copy, in a repository of its own, as `just actionlint
            # zizmor` runs them: with no file named, actionlint finds the workflows, and
            # .github/actionlint.yaml if there is one, from the repository's root; zizmor's script
            # recipe has its bash named by its path, as above
            workflows =
              pkgs.runCommand "workflows"
                {
                  nativeBuildInputs = [
                    pkgs.just
                    pkgs.actionlint
                    pkgs.shellcheck
                    pkgs.zizmor
                    pkgs.gitMinimal
                  ];
                }
                ''
                  cp -r ${./.} "$TMPDIR/project"
                  chmod -R u+w "$TMPDIR/project"
                  cd "$TMPDIR/project"
                  export HOME="$TMPDIR"
                  substituteInPlace justfile \
                    --replace-fail '#!/usr/bin/env bash' '#!${pkgs.bash}/bin/bash'
                  git init --quiet
                  just actionlint zizmor
                  touch $out
                '';
            # `just links --offline` on a copy, in a repository of its own: it lists the files git
            # does not ignore; its script recipe's bash named by its path, as above
            links =
              pkgs.runCommand "links"
                {
                  nativeBuildInputs = [
                    pkgs.just
                    pkgs.gitMinimal
                    pkgs.lychee
                    # lychee builds its HTTP client, which loads a CA bundle, offline too
                    pkgs.cacert
                  ];
                }
                ''
                  cp -r ${./.} "$TMPDIR/project"
                  chmod -R u+w "$TMPDIR/project"
                  cd "$TMPDIR/project"
                  export HOME="$TMPDIR"
                  substituteInPlace justfile \
                    --replace-fail '#!/usr/bin/env bash' '#!${pkgs.bash}/bin/bash'
                  git init --quiet
                  git add --all
                  just links --offline
                  touch $out
                '';
{%- if project_kind != "lib" %}
            # dist-workspace.toml's cargo-dist-version is the shell's dist (nixpkgs' at flake.lock):
            # `dist init` writes release.yml for the dist it runs, so a moved one moves both (`just
            # pins-update`)
            pins =
              let
                pinned = (lib.importTOML ./dist-workspace.toml).dist.cargo-dist-version;
                dist = cargo-dist.version;
              in
              pkgs.runCommand "pins"
                {
                  # read by `just pins-update`: the dist to run `dist init` with
                  inherit dist;
                  stale = lib.optionalString (pinned != dist) "cargo-dist-version: pinned ${pinned}, dist ${dist}";
                }
                ''
                  if [ -n "$stale" ]; then
                    printf '%s\n' "$stale" >&2
                    exit 1
                  fi
                  touch $out
                '';
{%- endif %}
{%- if project_kind == "lib" %}
            tests = cargoCheck "tests" "cargo test --workspace --all-targets --all-features --locked --offline && cargo test --workspace --doc --all-features --locked --offline";
{%- else %}
            inherit package;
{%- endif %}
          }
          // lib.optionalAttrs (builtins.pathExists ./CITATION.cff) {
            # CFF's schema alone: Zenodo's import refuses more (a licence list), which its
            # comments name
            citation = pkgs.runCommand "citation" { nativeBuildInputs = [ pkgs.cffconvert ]; } ''
              cffconvert --validate --infile ${./CITATION.cff}
              touch $out
            '';
          }
{%- if project_kind != "lib" and container_image %}
          # the image built: its layers, from the binary's closure
          // linux
{%- endif %};
          devShells = {
            default = pkgs.mkShell {
              packages = [
                toolchain
                pkgs.just
                pkgs.jq
                pkgs.dprint
                pkgs.cocogitto
                pkgs.git-cliff
                pkgs.cargo-audit
                pkgs.cargo-mutants
                cargo-llvm-cov
                pkgs.shellcheck
                pkgs.shfmt
                pkgs.actionlint
                pkgs.zizmor
                pkgs.lychee
{%- if project_kind != "lib" %}
                cargo-dist
{%- endif %}
                pkgs.nixfmt
                pkgs.deadnix
                pkgs.nixf-diagnose
              ]
              ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.valgrind ];
            };
            # Miri runs on nightly only: rust-overlay's latest nightly that ships it
            miri = pkgs.mkShell {
              packages = [
                (rust-bin.selectLatestNightlyWith (
                  nightly:
                  nightly.minimal.override {
                    extensions = [
                      "miri"
                      "rust-src"
                    ];
                  }
                ))
              ];
            };
          };
          inherit formatter;
        };

      bySystem = lib.genAttrs systems (system: perSystem nixpkgs.legacyPackages.${system});
      output = name: lib.mapAttrs (_: outputs: outputs.${name}) bySystem;
    in
    {
{%- if project_kind != "lib" %}
      packages = output "packages";
{%- endif %}
      checks = output "checks";
      devShells = output "devShells";
      formatter = output "formatter";
    };
}
