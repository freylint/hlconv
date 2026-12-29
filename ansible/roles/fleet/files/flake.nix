{
  description = "NixOS configuration for host 'nixos'";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nvf = {
      url = "github:notashelf/nvf";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-desktop = {
      url = "github:poeck/claude-desktop-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    home-manager,
    ...
  }: let
    inherit (nixpkgs) lib;
    system = "x86_64-linux";

    # Shared nixpkgs config for both `pkgs` and host modules (`specialArgs`).
    # OpenClaw is pinned to an exact version so upstream bumps force a review
    # (check `openclaw.meta.knownVulnerabilities` before bumping).
    nixpkgsConfig = {
      allowUnfree = true;
      android_sdk.accept_license = true;
      permittedInsecurePackages = [
        "openclaw-2026.10.5"
      ];
    };

    pkgs = import nixpkgs {
      inherit system;
      config = nixpkgsConfig;
    };

    # Each ./hosts/<name>.nix becomes a nixosConfigurations.<name> output.
    hostModules =
      lib.filterAttrs (
        file: kind: kind == "regular" && lib.hasSuffix ".nix" file
      )
      (builtins.readDir ./hosts);

    devTools = [
      pkgs.alejandra
      pkgs.shfmt
      pkgs.nil
      pkgs.statix
      pkgs.deadnix
      pkgs.nix-tree
      pkgs.tree
      pkgs.nixos-anywhere
      pkgs.mkpasswd
      pkgs.git
      pkgs.ansible
      pkgs.python3

      # The fleet CLI, same program as `nix run .#fleet`.
      fleetCli
      fleetCheck
    ];

    fleetCheck = pkgs.writeShellApplication {
      name = "fleet-check";
      runtimeInputs = [fleetCli];
      text = ''
        if [[ -n ''${1:-} ]]; then
          FLEET_DIR=$1
          export FLEET_DIR
          shift
        fi
        exec fleet check "$@"
      '';
    };

    # Fleet CLI wrapper; finds the checkout so inventory edits apply right away.
    fleetCli = pkgs.writeShellApplication {
      name = "fleet";
      runtimeInputs = [
        pkgs.ansible
        pkgs.git
        pkgs.nix
      ];
      text = ''
        # Walk up from store path or checkout to find ansible/bin/fleet.
        up_to_playbook() {
          local d=$1
          while [[ -n $d && $d != / && $d != . ]]; do
            if [[ -x $d/ansible/bin/fleet ]]; then
              printf '%s' "$d"
              return 0
            fi
            d=$(dirname -- "$d")
          done
          return 1
        }

        # Fail on an invalid FLEET_DIR instead of falling back to the store copy.
        if [[ -n ''${FLEET_DIR:-} ]]; then
          if [[ ! -x $FLEET_DIR/ansible/bin/fleet ]]; then
            echo "fleet: FLEET_DIR=$FLEET_DIR has no ansible/bin/fleet" >&2
            exit 1
          fi
          root=$FLEET_DIR
        else
          # Prefer the current checkout; `|| true` avoids `set -e` exit outside git.
          root=$(git rev-parse --show-toplevel 2>/dev/null || true)
          if [[ -z $root || ! -x $root/ansible/bin/fleet ]]; then
            root=$(up_to_playbook ${self}) || root=""
          fi
          if [[ -z $root ]]; then
            echo "fleet: no ansible/bin/fleet in a checkout or above ${self}" >&2
            echo "       Set FLEET_DIR to the checkout." >&2
            exit 1
          fi
        fi
        exec "$root/ansible/bin/fleet" "$@"
      '';
    };
  in {
    # Export one NixOS configuration per module in ./hosts.
    nixosConfigurations =
      lib.mapAttrs' (
        file: _:
          lib.nameValuePair (lib.removeSuffix ".nix" file)
          (lib.nixosSystem {
            specialArgs = {inherit inputs nixpkgsConfig;};
            modules = [
              home-manager.nixosModules.home-manager
              (./hosts + "/${file}")
            ];
          })
      )
      hostModules;

    packages.${system} = {
      fleet = fleetCli;
      fleet-check = fleetCheck;
    };

    apps.${system} = {
      fleet = {
        type = "app";
        program = lib.getExe fleetCli;
      };
    };

    # nix develop: the tools for editing this flake and driving the fleet.
    devShells.${system}.default = pkgs.mkShell {
      packages = devTools;

      shellHook = ''
        # Run from the checkout so edits apply without rebuilding the flake.
        hlconv_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)

        # cd into ansible/ so ansible.cfg finds its relative inventory.
        hlconv_play="(cd \"$hlconv_root/ansible\" && ansible-playbook cicd.yml"
        alias deploy="$hlconv_play --tags deploy -e cicd_deploy_check=false)"
        alias deploy-n="$hlconv_play --tags deploy)"
        alias fmt="$hlconv_play --tags format -e cicd_format_check=false)"
        alias fmt-c="$hlconv_play --tags format)"
        # List tracked files with gitignore rules; `-a` keeps dotfiles visible.
        alias tree='git ls-files | tree --fromfile -a'

        echo "hlconv dev shell: ${lib.concatMapStringsSep ", " lib.getName devTools}"
        echo "  deploy             update THIS machine, through the fleet's switch"
        echo "  deploy -e cicd_deploy_confirm=false   the same, no confirmation"
        echo "  deploy-n           gate, build and diff it; switch nothing"
        echo "  fmt                format every Nix and shell file in this worktree"
        echo "  fmt-c              check formatting without writing"
        echo "  tree [-L N]        this workspace as a file tree, from git ls-files"
        echo "  fleet-check        the fleet's gate: compose, graph checks, evaluate"
        echo
        echo "  fleet              gate, then secrets/switch/health per host"
        echo "  fleet check        gate only, touches nothing"
        echo "  fleet switch nixos one host, still gated"
        echo "  fleet install <h>  first install (WIPES THAT HOST'S DISK)"
        echo "  fleet ops | doc    the operations, and their arguments"
        echo "  fleet -h           all of them"
        echo
        echo "  Without this shell, from the repo root:"
        echo "    nix run \"path:\$PWD/ansible/roles/fleet/files#fleet\" -- check"
        echo
        echo "Nothing is applied to this machine until you run 'deploy'."
      '';
    };

    # Matches the formatter used by cicd format, nix-ide, and nvf.
    formatter.${system} = pkgs.alejandra;
  };
}
