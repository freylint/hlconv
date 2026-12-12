# The fleet's root flake: hand-written, tracked, and the one place a new
# feature or a new host is named in Nix.
#
# It used to be GENERATED, from ansible/roles/fleet/templates/flake.nix.j2,
# and all that template varied was two literal lists: the eight
# `feature-*.url` inputs below, and one `nixosConfigurations.<host>` per host.
# Both are facts about this tree that Nix can hold perfectly well, and
# generating them cost more than it bought:
#
#   * a `fleet_units` list in ansible/inventory/hosts.yml that nothing
#     cross-checked. Its own comment said "KEEP IT IN STEP BY HAND", because
#     the Nix composer that used to compare it against the directory listing
#     was deleted. A feature named there with no directory was a plain Nix
#     error, which is what it is here too -- so the list was a second place to
#     keep a feature's name, with no check on it.
#   * a bootstrap circle. A generated flake cannot be committed, and this
#     repo's own gate refuses to commit generated files, so a fresh checkout
#     had no flake.nix at all. `nix develop` had nothing to read, and the thing
#     that rendered one was ansible, which this flake's dev shell provides.
#     ../../../../install.sh carried a pinned `nix-shell` to break that circle.
#     With this file tracked, a fresh checkout just works.
#
# ./composed.nix IS still generated, out of ../templates/composed.nix.j2 and
# the fleet's YAML, and it is still the thing you review with `git diff`. That
# is why every flakeref in this repo keeps the `path:` scheme: the gate writes
# composed.nix and then reads it, and a git flakeref would read the committed
# copy instead. See ../../../inventory/hosts.yml, on `flake_ref`.
{
  description = "NixOS configuration for host 'nixos'";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nvf = {
      url = "github:notashelf/nvf";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Claude Desktop is not in nixpkgs. Anthropic ships a Linux beta only as
    # a .deb. This flake repacks it and patches the app's native lookups, so it
    # finds the QEMU, firmware and virtiofsd that Nix provides for the Cowork
    # VM. It is somebody else's flake, but flake.lock pins the exact revision,
    # so its hourly upstream auto-updates arrive only when somebody runs
    # `nix flake update`.
    claude-desktop = {
      url = "github:poeck/claude-desktop-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Partitioning, written down, for installing onto a machine that does not
    # run this flake yet.
    #
    # Here is the hole this filled. The cicd role's `deploy` used to generate
    # a disk.nix holding `disko.devices.disk.main.device = ...`, stage it into
    # git, and copy it to the target. NOTHING IMPORTED IT. disko was not an
    # input and no module named the file. So the partitioning it described
    # never happened, and nixos-anywhere fell back to whatever disko config it
    # could guess. A generated file nothing reads is worse than no file,
    # because it looks like the job is covered.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The fleet's FEATURES, each one its own flake. A feature is a directory
    # with a flake.nix in it. ./composed.nix names its input straight out
    # (`inputs.feature-nvf.fleetFeature`), because ../tasks/compose/ worked
    # out which units this fleet has before Nix ran.
    #
    # ONLY features are inputs. A system or a role is one plain .nix file under
    # this flake's own root (./systems/base.nix, ./roles/desktop.nix). Each is
    # reached as a PATH INSIDE THIS FLAKE'S SOURCE and imported by
    # ./composed.nix. Neither kind ever declared an input of its own, so
    # neither was a flake in anything but shape. And a single file cannot be a
    # flake input at all. A `path:` input has to be a directory with a real
    # flake.nix in it, and a wrapper flake cannot point at a file above its own
    # root (measured: "access to absolute path '/nix/store/body.nix' is
    # forbidden in pure evaluation mode").
    #
    # So the lock never resolves a system's flake.nix. What a system gets
    # instead is the compiler, which checks ../meta/units.yml against the files
    # on disk in BOTH directions, plus ./composed.nix, which forces every
    # system's import in `export.systems`, including one no host uses.
    #
    # Nix cannot glob flake inputs, so this list is the one place a new feature
    # is named. The compiler compares ../meta/units.yml against the directory
    # listing in BOTH directions, but nothing checks THIS LIST against either
    # of them any more. An input named here with no directory, or a feature
    # directory with no input here, is now a plain evaluation error. The old
    # composer's `registry` gave a loud error that named the file instead.
    #
    # The `path:` inputs are relative on purpose. They resolve INSIDE this
    # flake's own source, so a feature's files land under the same
    # /nix/store/<hash>-source path as this flake's. A feature flake has no
    # inputs of its own, so it has no flake.lock. The whole tree has exactly
    # one.
    #
    # One line per feature, authored here. Nix cannot glob flake inputs, so
    # this is the one place a new feature is named as an input, and adding a
    # directory under ./features without a line here is a plain Nix error
    # naming the missing attribute.
    #
    # The `path:` scheme is not optional: a bare "./features/ai" is a
    # different flakeref.
    feature-ai.url = "path:./features/ai";
    feature-claude-code.url = "path:./features/claude-code";
    feature-communications.url = "path:./features/communications";
    feature-dev.url = "path:./features/dev";
    feature-gaming.url = "path:./features/gaming";
    feature-nvf.url = "path:./features/nvf";
    feature-openclaw.url = "path:./features/openclaw";
    feature-sunshine.url = "path:./features/sunshine";
    feature-vpn.url = "path:./features/vpn";
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    home-manager,
    ...
  }: let
    system = "x86_64-linux";

    # Not nixpkgs.legacyPackages. That is nixpkgs with no config applied, and
    # this flake needs ./nixpkgs-config.nix behind its own outputs for the same
    # reason the host does. Importing nixpkgs here is what applies it.
    #
    # There is no `overlays` list any more. This fleet used to overlay one
    # package, deadlock-mod-manager, with a build of a vendored submodule under
    # a `pkg/` directory beside this file. It takes nixpkgs' own package now,
    # so there is nothing left to overlay and `pkg/` is gone.
    #
    # The whole config is written once, in ./nixpkgs-config.nix, and the host
    # reads that same file. ./systems/base.nix sets it as `nixpkgs.config`,
    # and ./composed.nix hands it over as a module argument. So the file stays
    # exactly one copy with two readers: this flake, for its own `pkgs`, and
    # the host. If it were written in both places, openclaw's
    # `permittedInsecurePackages` entry would be two copies of one version
    # string.
    pkgs = import nixpkgs {
      inherit system;
      config = import ./nixpkgs-config.nix;
    };
    # The fleet. ./composed.nix is GENERATED. ../templates/composed.nix.j2
    # writes the whole composition out of ../meta/units.yml,
    # ../meta/capabilities.yml, ../../../inventory/group_vars/all.yml and one
    # ../../../inventory/host_vars/<name>.yml per host, then writes it out as
    # Nix. The composition is which modules this host gets, in what order, plus
    # what the capability bus turns into for the requesters that asked. There
    # is no composer here to read it back. `compose name` is just a lookup into
    # a list the compiler already built.
    #
    # Tier 0 and 1 modules are the plain module files under ./systems, named by
    # the role the host picked. Tier 3 is the hand-written ./users. None of
    # them names another tier. The options they read are declared in
    # ./fleet-options.nix, which is hand-written, not generated.
    #
    # There is no tier 2. It was `pkg/`, one overlay over one package, and it
    # went when this fleet stopped building deadlock-mod-manager itself. The
    # numbering keeps the gap rather than shifting ./users down, because every
    # other file that says "tier 3" means this one.
    fleet = import ./composed.nix {
      inherit (nixpkgs) lib;
      inherit inputs;
    };

    # The dev shell's tools, named ONCE. The shell's banner is built from this
    # list instead of saying it again, because a hand-written copy is exactly
    # what goes stale. install.sh advertised `nixos-facter` for a while after
    # round seven dropped that package, and it used `nixpkgs-fmt`, which this
    # tree has never had, as a worked example. Neither one failed anything. A
    # comment has no build step.
    devTools = with pkgs; [
      alejandra
      shfmt
      nil
      statix
      deadnix
      nix-tree
      # Draws the workspace listing, for the `tree` alias in the shellHook
      # below and for ../../docs/tasks/tree.yml. Pinned here instead of taken
      # from $PATH, because `tree` is in no NixOS system profile this fleet
      # builds. Anything that assumed it would work for whoever happened to
      # have it installed and fail for everyone else.
      tree
      nixos-anywhere
      mkpasswd
      git
      # Fleet orchestration, in ../../.., which is the repo's ansible/. This
      # flake sits inside that role. Ansible composes the whole fleet from
      # there: it renders this flake root, compiles ./composed.nix out of the
      # fleet's YAML, runs the graph checks, orders switches, gates on health
      # and places secrets.
      #
      # This used to pin `python3.withPackages [pyyaml]` as well, because the
      # graph checker and the composer were python programs that needed PyYAML
      # to read role metadata. Both are task files now, and Ansible brings its
      # own YAML reader, so there is no interpreter to pin. Plain python3 stays
      # for the person in the shell, not for the fleet.
      ansible
      python3

      # The fleet CLI, same program as `nix run .#fleet`.
      fleetCli

      # A real program, not a shellHook alias. An alias exists only in an
      # interactive shell, so `nix develop -c fleet-check` could not find one,
      # and neither could a script. It is defined below.
      fleetCheck
    ];

    # The graph checks, under the name the dev shell has always offered.
    #
    # They are the fleet's own `check` operation now, in
    # ../tasks/graph/, so this is a one-line wrapper rather than a second
    # program. It used to carry its own python interpreter, because the checker
    # was a loose script and ../tasks/check.yml had to stop guessing at an
    # interpreter that could import PyYAML. There is no script and no
    # interpreter to carry.
    #
    # `fleet check` runs the whole gate: it renders this flake root, compiles
    # ./composed.nix, runs the graph checks and evaluates every host. That is
    # MORE than the old `fleet-check`, which ran the graph checks against
    # whatever was already in the tree. It is also the only honest answer now,
    # because the checks and the compiler are steps of one operation.
    #
    # The optional argument is the repo root, which is what it always was. The
    # CLI takes it as FLEET_DIR, so a caller that already knows the root does
    # not depend on cwd being inside the work tree.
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

    # The fleet's command line: one program, with one subcommand per operation
    # of the repo's ansible/roles/fleet, the role this flake sits inside. It
    # WRAPS ansible/bin/fleet instead of saying it all again, so there is one
    # argument parser and one place the operation list comes from, the role's
    # task directory.
    #
    # Why a Nix package and not only a script: then ansible and nixos-anywhere
    # come from this flake's pins for everyone who runs it,
    # including `nix run` from a clean checkout with nothing installed. Why
    # also a script: a checkout that is not using Nix tooling can still run it.
    #
    # Measured: of the ten endpoint designs built and scored, the flake app is
    # the only one that needs nothing installed first. It costs one flake
    # evaluation per run, about 1.3 s more than the bare playbook, which is
    # noise next to the gate's own `nix eval`.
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
    # ../tasks/graph/export.yml refuses an inventory host whose `nix_attr` is
    # not a fleet host, or a fleet host no inventory host deploys. So the two
    # sides of that name cannot drift apart.
    nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
      specialArgs = {inherit inputs;};
      modules =
        [home-manager.nixosModules.home-manager]
        ++ fleet.modulesByHost.nixos;
    };

    # ./composed.nix's own `export`. ../tasks/graph/export.yml reads this
    # instead of parsing .nix, because the only reliable reader of Nix is Nix.
    fleetExport = fleet.export;

    # The two programs this flake builds, so `nix run` and `nix build` reach
    # the same ones the dev shell does.
    #
    # `deadlock-mod-manager` used to be here too, next to a `default` pointing
    # at it, so a submodule bump could be built before a rebuild put it in the
    # system closure. Both are gone with the submodule. nixpkgs ships that
    # package now, so `nix build nixpkgs#deadlock-mod-manager` is the command,
    # and re-exporting somebody else's package under this flake's name would
    # only hide where it comes from.
    #
    # No `default`, for the reason `apps` below gives: a bare `nix build .` or
    # `nix run .` should not pick something on your behalf.
    packages.${system} = {
      fleet = fleetCli;
      fleet-check = fleetCheck;
    };

    # The simplest way to drive the fleet. Run it from the top of the repo.
    #
    #   F=path:$PWD/ansible/roles/fleet/files
    #   nix run "$F#fleet"                     gate, then one switch per host
    #   nix run "$F#fleet" -- switch nixos
    #   nix run "$F#fleet" -- install build01   (WIPES THAT HOST'S DISK)
    #
    # It needs no dev shell, no ansible on PATH, and no roles_path to get
    # right.
    #
    # THE `path:` SCHEME IS REQUIRED, and it is the only form that works now.
    # ./flake.nix is generated and is not tracked, and every git flakeref reads
    # only TRACKED files, so each one fails on this very file:
    #
    #   error: Path 'ansible/roles/fleet/files/flake.nix' does not exist in
    #          Git repository ... git add "..."
    #
    # A bare absolute path, and a relative one with a dot and a slash in
    # front, are both GIT forms: Nix walks up to the git root and works out
    # `dir=` itself. `path:` is what tells it to read the directory as it sits
    # on disk. ./README.md has the measured table.
    #
    # It is spelled out instead of written as `path:.`, because the repo root
    # is not a flake, and `#fleet` on its own works only with this directory as
    # cwd.
    apps.${system} = {
      fleet = {
        type = "app";
        program = "${fleetCli}/bin/fleet";
      };
      # No `default`, on purpose. With one, `nix run .` and no argument would
      # deploy the fleet, and a fleet deploy should never be what a bare
      # command does.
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
