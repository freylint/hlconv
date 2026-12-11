#!/usr/bin/env bash
# Update this machine from the flake.
#
# This script does not know how to deploy anything any more. It stages the
# flake's tracked paths and hands the work to the fleet's own `switch`
# operation:
#
#   ansible/roles/fleet/tasks/switch.yml
#
# That file is the one place that says what deploying a host means. This script
# used to carry a second copy of the steps in bash, for the special case of
# localhost, and every line of it matched something in the role. Two copies of
# a deploy sequence can disagree about what deploying means, and then which one
# is true depends on which one the operator happened to run. That is the
# mistake ansible/roles/fleet/tasks/main.yml refuses to make.
#
# What stays here is the one step that cannot live inside a playbook that
# evaluates Nix, because it has to happen before Nix evaluates. A git flake
# reads only tracked files. So a freshly written composed.nix, or a new unit
# file, is invisible until it is staged. Nix then quietly builds the previous
# config and reports success. tasks/check.yml stages the same paths before it
# evaluates, for a run that starts there. This does it for a run that starts
# here, before `nix run` copies the flake into the store.
#
# Using `nix run` instead of `ansible-playbook` is why this needs nothing
# installed but Nix. The fleet CLI's ansible, python-with-pyyaml and
# nixos-anywhere all come from this flake's own pins (see flake.nix, fleetCli).
# So there is no "works on a machine with Nix and nothing else" fallback here,
# because nothing needs one.
#
# To update a fleet rather than this machine:  fleet deploy
# To install onto a new machine:               fleet install <host>
#   1. ansible/inventory/host_vars/<name>.yml  the machine, including `disk`
#   2. ansible/inventory/hosts.yml             how to reach it
#   3. fleet check                             fails if you did only one
#
# Usage: deploy [-n] [-y] [-h]
#   -n  dry run: build and show what would change, activate nothing
#   -y  skip the confirmation
set -euo pipefail

HOST=nixos # the inventory host, and nixosConfigurations.<name>, for this box

# The repo, and the flake inside it. They are not the same directory any more,
# because the flake lives at ansible/roles/fleet/files/. The repo is
# ../../../.. from this file, which sits four levels down, in the cicd role's
# files/.
REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)

# We find the subdirectory instead of hard-coding it. ./lib/flake.sh holds the
# rule, and says why it is a fact about the tree instead of a constant somebody
# has to keep up to date: the fleet's root flake is the one whose directory
# holds all the others. ./format.sh shares that lib. install.sh keeps its own
# inline copy on purpose, because it is the bootstrap and cannot source a
# sibling file.
#
# If the answer is unclear, the lib fails loudly, so this script never guesses.
# Empty output means "no git tree", which is this script's tarball case. That
# is what the fallback below is for.
# shellcheck source=lib/flake.sh
. "$(dirname -- "${BASH_SOURCE[0]}")/lib/flake.sh"
FLAKE_SUBDIR=$(discover_flake_subdir "$REPO_DIR") || exit 1
FLAKE_SUBDIR=${FLAKE_SUBDIR:-ansible/roles/fleet/files} # no git tree: fall back

# Every flakeref that gets *evaluated* goes through this, never a bare path.
#
# One detail matters, and it was measured against the source store path: the
# subdirectory path goes in with no scheme in front. Nix walks up from it to
# find the git root and works out `dir=` itself, so the flake's source is the
# whole TRACKED tree. Writing `path:$REPO_DIR/$FLAKE_SUBDIR` instead copies the
# subtree as it sits on disk, untracked files and all, which is a different
# source. Measured, with one untracked file added under the flake: the `dir=`
# source stayed 8l2vacl…, and the `path:` source moved from l3aasv2… to
# 87z4k51….
#
# This used to carry `?submodules=1` as well, for the deadlock-mod-manager
# checkout that pkg/ held as a git submodule. Without the parameter, evaluation
# died on "Path pkg/deadlock-mod-manager/package.nix is not tracked by Git".
# The submodule is gone, nothing imports that file, and the parameter went with
# it.
FLAKE_REF="$REPO_DIR/$FLAKE_SUBDIR"

# Stage the flake's directory, not a list of what is inside it. The listed
# version (flake.nix flake.lock fleet system users pkg) was a second thing to
# keep in step, and forgetting an entry fails quietly. A git flake does not see
# the unstaged file, builds the previous config, and reports success. Staging
# the directory cannot miss a new subdirectory, because it never has to know
# the name.
#
# .gitmodules used to be listed next to it, because it lived at the repo root
# and was what made pkg/'s submodule visible to the flake. There is no submodule
# and no .gitmodules now.
FLAKE_PATHS=("$FLAKE_SUBDIR")

log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}
usage() {
  sed -n '/^# Usage:/,/^#   -y/s/^# \{0,1\}//p' "$0" >&2
  exit "${1:-1}"
}

confirm=true
check=()
while getopts ":nyh" opt; do
  case $opt in
    # --check belongs to the playbook, not to this script. Every read-only
    # task in the role carries `check_mode: false`, so a check run still
    # evaluates the graph, builds the closure and prints the dry-activate
    # diff. It just does not activate. Before that, --check skipped the reads
    # and the gate died on empty stdout, which is why this flag did not exist
    # here.
    n) check=(--check) ;;
    y) confirm=false ;;
    h) usage 0 ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -gt 0 ]]; then
  die "deploying '$1' is the fleet's job: fleet switch $1"
fi

command -v nix >/dev/null || die "Nix is required: https://nixos.org/download"
[[ -f $REPO_DIR/$FLAKE_SUBDIR/flake.nix ]] \
  || die "flake.nix not found in $REPO_DIR/$FLAKE_SUBDIR"

# This happens before evaluation, not after. See the header.
if git -C "$REPO_DIR" rev-parse --is-inside-work-tree &>/dev/null; then
  git -C "$REPO_DIR" add -- "${FLAKE_PATHS[@]}"
fi

log "Deploying $HOST through the fleet${check[0]:+ (dry run)}"
# The log line below is printed before the deploy, not after. A run that sits
# here for twenty minutes with no output looks hung, and the operator's next
# move is Ctrl-C.
#
# A deploy builds whatever the binary cache does not have. This flake used to
# have one package nobody else built: deadlock-mod-manager, a Tauri app
# compiled from a submodule under ansible/roles/fleet/files/pkg. It was Rust
# plus a pnpm front end, built in the release profile with its own `cargo test`
# after, and it took tens of minutes on this host. It is nixpkgs' package now,
# so it comes from the cache like everything else, and that directory is gone.
#
# What is left to build is whatever moved in flake.lock, plus anything the
# cache has not got.
#
# `nix build` prints nothing while a derivation runs, so silence here means a
# compile, not a hang. `nix-tree` or `nix log <drv>` says which one.
log "If a package has to be compiled this can take tens of minutes; silence is a build, not a hang."
nix --extra-experimental-features "nix-command flakes" \
  run "$FLAKE_REF#fleet" -- \
  deploy "$HOST" -e "fleet_switch_confirm=$confirm" "${check[@]+${check[@]}}" \
  || die "fleet deploy failed"

if [[ ${#check[@]} -eq 0 ]]; then
  log "niri/home-manager session settings apply after a full logout and login."
fi
