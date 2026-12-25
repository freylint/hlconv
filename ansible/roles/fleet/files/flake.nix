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
    system = "x86_64-linux";

    # nixpkgs' own config, written ONCE.
    #
    # Two things read this: the `pkgs` below, which is what the dev shell and
    # the fleet CLI are built from, and every host, through the
    # `nixpkgsConfig` module argument that ./systems/base.nix takes and feeds
    # to `nixpkgs.config`. It reaches the host through `specialArgs` on the
    # nixosSystem call further down.
    #
    # One binding because the failure of two is quiet and annoying: a package
    # allowed for the host but not for `nix build` from the command line, or
    # the other way round, with nothing saying why. This used to live in its
    # own nixpkgs-config.nix file for the same reason, before it moved here.
    #
    # On the insecure pin: nixpkgs marks openclaw insecure, so it is
    # `available = false` unless it is named here. The reason nixpkgs gives,
    # word for word:
    #
    #   "Project uses LLMs to parse untrusted content, making it vulnerable to
    #    prompt injection, while having full access to system by default."
    #
    # That is accepted on purpose. An agent that reads untrusted text and can
    # act on this machine is the point of it. The limits come from openclaw
    # itself (./features/openclaw/home.nix), not from this allowlist.
    #
    # The EXACT version is pinned, not a predicate matching any openclaw. A
    # version bump then fails the build and names the new version, which forces
    # a decision instead of handing the next release a blanket pass. When it
    # breaks, read
    # `nix eval <flake>#nixosConfigurations.<host>.pkgs.openclaw.meta.knownVulnerabilities`
    # before editing the string: a CHANGED reason is new information, an
    # unchanged one is paperwork. Checked on 2026-12-19, moving this flake to
    # nixos-unstable and openclaw to 2026.10.5; the reason came back identical
    # to the 2026.5.7 one, so nothing new was accepted.
    nixpkgsConfig = {
      allowUnfree = true;
      permittedInsecurePackages = [
        "openclaw-2026.10.5"
      ];
    };

    pkgs = import nixpkgs {
      inherit system;
      config = nixpkgsConfig;
    };

    # The configurations this flake exports, found by LOOKING.
    #
    # One ./hosts/<name>.nix becomes one nixosConfigurations.<name>. Each host
    # file is a PLAIN NixOS module: it imports the systems it is built from and
    # sets its own options. There is no composer here and no data layer for one
    # to read. "Composition" is just how the modules are written.
    #
    # This replaced the composer, which took a host's data and grew a module
    # list from it, with a capability bus, tiers, and grants worked out from
    # who requested what. Three of those files and 853 lines of Ansible existed
    # to feed it. All of it described machines the module system can describe on
    # its own, in the way every other NixOS config does.
    #
    # This list is the whole of what Ansible is allowed to know. It picks one
    # name from it and activates that configuration.
    hostModules =
      nixpkgs.lib.filterAttrs (
        file: kind: kind == "regular" && nixpkgs.lib.hasSuffix ".nix" file
      )
      (builtins.readDir ./hosts);

    devTools = with pkgs; [
      alejandra
      shfmt
      nil
      statix
      deadnix
      nix-tree
      tree
      nixos-anywhere
      mkpasswd
      git
      ansible
      python3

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

    # The fleet's command line
    fleetCli = pkgs.writeShellApplication {
      name = "fleet";
      runtimeInputs = with pkgs; [
        ansible
        git
        nix
      ];
      text = ''
        # Use the working tree, not the store copy. An operator edits
        # ../../../inventory/hosts.yml and expects the next run to read it.
        #
        # Finding the root is awkward here, because this flake sits INSIDE the
        # Ansible role that deploys it. The playbook, the inventory and
        # ansible/bin/fleet are all ABOVE ''${self}, and a flake cannot name a
        # path above its own root, because that would escape it. Nix resolves
        # this flake as `dir=` inside the repo's git source, so the store path
        # really does hold the whole tree. The job is to walk back up to it.
        #
        # This USED TO strip a hard-coded suffix that spelled out the flake's
        # own location. A suffix that stops matching strips NOTHING, quietly,
        # and leaves the path pointing at the flake subdirectory. The error
        # below then fires for the wrong reason, blaming a missing checkout for
        # what is really a stale string.
        #
        # So it searches instead of asserting. Walking up to find the
        # directory that HAS ansible/bin/fleet is the same move as `fleet ops`
        # reading the operations out of the task directory: ask the tree.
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

        # If FLEET_DIR is set, it is an order, not a hint. If it names a
        # directory with no playbook in it, that is an error. Falling back to
        # the store copy would quietly run a DIFFERENT inventory than the one
        # the operator pointed at. That is the same quiet-swap failure the gate
        # exists to stop. Measured before this split: FLEET_DIR=/tmp listed the
        # operations and exited 0.
        if [[ -n ''${FLEET_DIR:-} ]]; then
          if [[ ! -x $FLEET_DIR/ansible/bin/fleet ]]; then
            echo "fleet: FLEET_DIR=$FLEET_DIR has no ansible/bin/fleet" >&2
            exit 1
          fi
          root=$FLEET_DIR
        else
          # Try a checkout first, so an edit to ../../../inventory/hosts.yml
          # is read on the next run. `|| true` matters here.
          # writeShellApplication sets `set -e`, and outside a checkout
          # `git rev-parse` exits 128, which kills the script inside the
          # command substitution before any fallback can run. Measured:
          # `nix run <flake>#fleet -- ops` from /tmp exited 128 with no output
          # at all.
          #
          # A git root belonging to some OTHER project has no
          # ansible/bin/fleet, so it falls through to the store, which is what
          # should happen.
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
    # One named system target per host, rendered from the inventory's deploy
    # hosts. `nix build .#nixosConfigurations.<host>...` was always the way in;
    # now the attribute is written here rather than produced by a mapAttrs over
    # an attrset of empty records.
    #
    # The attribute name is the host's `nix_attr`, which is also the name of
    # its ansible/inventory/host_vars/<name>.yml, and
    # the gate's export check refuses an inventory host whose `nix_attr` is
    # not a fleet host, or a fleet host no inventory host deploys. So the two
    # sides of that name cannot drift apart.
    nixosConfigurations =
      nixpkgs.lib.mapAttrs' (
        file: _:
          nixpkgs.lib.nameValuePair (nixpkgs.lib.removeSuffix ".nix" file)
          (nixpkgs.lib.nixosSystem {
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
        program = "${fleetCli}/bin/fleet";
      };
    };

    # nix develop: the tools for editing this flake and driving the fleet.
    devShells.${system}.default = pkgs.mkShell {
      packages = devTools;

      shellHook = ''
        # Run from the working tree, not the flake's store copy. An operator
        # edits these files and expects the next run to read them.
        hlconv_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)

        # `deploy` and `fmt` are the cicd role's two operations, which used to
        # be two bash scripts under ansible/roles/cicd/files/ that these
        # aliases pointed straight at. They are task files now
        # (ansible/roles/cicd/tasks/), so the aliases enter the role the same
        # way ansible/cicd.yml does.
        #
        # Each one has to cd first. ansible.cfg's `inventory` is relative to
        # the file's own directory, so an ansible-playbook started anywhere
        # else finds no inventory.
        #
        # The role's defaults are the forms that CHANGE NOTHING, so the
        # changing form is spelled out here rather than defaulted into the
        # role. `deploy` and `fmt` act, `deploy-n` and `fmt-c` report. That
        # pair used to be `deploy` plus `-n`, and `fmt` plus `-c`, parsed by
        # the scripts' own `getopts`.
        hlconv_play="(cd \"$hlconv_root/ansible\" && ansible-playbook cicd.yml"
        alias deploy="$hlconv_play --tags deploy -e cicd_deploy_check=false)"
        alias deploy-n="$hlconv_play --tags deploy)"
        alias fmt="$hlconv_play --tags format -e cicd_format_check=false)"
        alias fmt-c="$hlconv_play --tags format)"
        # This hides the `tree` binary in devTools, on purpose, exactly the
        # way `fmt` hides coreutils' own. The bare name should mean THIS
        # repo's tree. `tree` still DRAWS it: `--fromfile` reads a list of
        # paths, one per line, instead of walking the filesystem, and
        # `git ls-files` is what feeds it.
        #
        # The reason used to be a ratio, and it was measured: 81 tracked
        # entries against the 5246 files that `pkg/`'s vendored
        # deadlock-mod-manager submodule held on disk, which a plain walk
        # would have buried the repo under. That submodule is gone, so the
        # ratio argument is gone with it, and this alias stays for the smaller
        # reason that outlived it. `git ls-files` hands over .gitignore's own
        # rules for free: /.claude/, so the sibling worktrees under
        # .claude/worktrees/ stay out, and the untracked `result` build
        # symlink too, with nothing here listing either of them again.
        #
        # `-a` is not optional. git tracks dotfiles (.gitignore, .agents/) and
        # `tree` hides those by default, so without it the drawing and the
        # count would disagree with `git ls-files`.
        #
        # This does not recurse, even though it names itself. bash does not
        # expand an alias again while it is expanding that same alias, so the
        # `tree` inside the pipe is the binary. It runs from cwd, not the repo
        # root, unlike `deploy` and `fmt` above. `git ls-files` in a
        # subdirectory lists that subtree, which is what somebody standing
        # there asked for.
        #
        # An alias does not survive `nix develop -c`, so a caller with no
        # terminal, like any agent, spells the pipe out instead:
        #   install.sh -- bash -c 'git ls-files | tree --fromfile -a -L 2'
        # ../../../../install.sh's header says so, and ../../docs/tasks/tree.yml
        # is the same pipe behind `ansible-playbook docs.yml`.
        alias tree='git ls-files | tree --fromfile -a'

        echo "hlconv dev shell: ${nixpkgs.lib.concatMapStringsSep ", " nixpkgs.lib.getName devTools}"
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

    # Alejandra is also what the editors format with. nix-ide's formatterPath
    # in ./features/dev/home.nix and nvf's Nix formatter both point at it, so
    # `nix fmt`, the cicd role's `format` operation, and a save in either
    # editor all agree.
    formatter.${system} = pkgs.alejandra;
  };
}
