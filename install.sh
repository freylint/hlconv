#!/usr/bin/env bash
# The starting point: make sure Nix is there, then open this flake's dev shell.
# It works on a host with no Nix yet.
#
# The dev shell is where the tools live: ansible, nixos-anywhere, mkpasswd,
# alejandra, shfmt, nil, statix, deadnix, nix-tree. It aliases `deploy` to the
# cicd role's files/deploy.sh and `fmt` to its files/format.sh, and it puts
# `fleet` and `fleet-check` on PATH for the orchestration in ./ansible. So
# getting into the shell is all this script has to do. If Nix is already there,
# this is just a wrapper around `nix develop`.
#
# The SHELL ITSELF prints the current list, and that is the copy to trust. This
# comment said `nixos-facter` for a while after that package was dropped from
# the flake, BECAUSE NOTHING READS A COMMENT.
#
# Usage: ./install.sh [d [deploy args...]] [--nix-yes] [--no-nix] [-- <command> [args...]]
#   d          deploy THIS machine now, with the switch confirmation skipped
#   --nix-yes  install Nix without the confirmation prompt
#   --no-nix   never install Nix; fail if it is missing
#   -h         this help
#   --         run <command> inside the dev shell instead of an interactive one
#
# Opening the shell CHANGES NOTHING on this machine. It prints what is there
# and waits. Updating this machine means typing `deploy`. Anything fleet-wide
# means typing `fleet`.
#
# `d` IS THE ONE EXCEPTION, and that is the whole point of it. Instead of a
# shell, it runs the deploy and skips the confirmation. So it activates a new
# system generation on this machine with nothing else asked. It is the
# hands-off version of what the shell's `deploy -y` alias does by hand.
#
# For what any of this is, start at ./README.md. This script sits at the top of
# the repo, above the flake it opens.
#
# With no command, the shell is interactive, and that is what makes the
# `deploy`, `fmt` and `tree` aliases work. A command passed after `--` is
# exec'd straight away, so aliases do NOT apply. Spell the path out, or name
# something that is a real program in the shell:
#
#   ./install.sh -- ansible/roles/cicd/files/deploy.sh -h   (what `deploy -h` aliases to)
#   ./install.sh -- ansible/roles/cicd/files/format.sh -c   (what `fmt -c` aliases to)
#   ./install.sh -- bash -c 'git ls-files | tree --fromfile -a -L 2'
#                                                          (what `tree -L 2` aliases to)
#   ./install.sh -- fleet-check
#
# This `-- <command>` form is how a caller with no terminal, like CI or an
# agent, is meant to reach this repo's tools at all. The flake pins the
# toolchain, and none of it is on a plain login's PATH. `tree` is the worked
# example. Outside the shell it is not installed on this fleet's hosts. Inside,
# it is the binary the flake pins, and the alias feeds it `git ls-files`, which
# hands over .gitignore's own rules for free. It used to matter far more: a
# vendored submodule under ansible/roles/fleet/files/pkg/ held 5246 files that
# git reported as one entry, and a bare `tree` walked all of them. That
# submodule is gone. AGENTS.md states the rule for agents.
#
# The example here used to be `nixpkgs-fmt .`, which exec'd a binary the shell
# does not have.
set -euo pipefail

# The repo root is where this script sits. The flake is in a subdirectory of it
# (ansible/roles/fleet/files/), so `nix develop` has to be pointed at that
# subdirectory, not at the checkout.
#
# We find the subdirectory instead of naming it here, using the rule and the
# reasons in ansible/roles/cicd/files/lib/flake.sh. The fleet's root flake is
# the one whose directory HOLDS all the others, and real confusion is a hard
# failure, not a guess. This is an INLINE COPY of that function on purpose,
# rather than a `.` of it, because this is the bootstrap. It runs before Nix
# exists, and so before check_graph.py's python exists, and it cannot depend on
# sourcing a sibling out of a tree it may not fully have yet. The fallback
# below is for a tarball with no git.
REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
discover_flake_subdir() {
  local -a dirs=() roots=()
  local f d o nested
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    d=${f%flake.nix}
    dirs+=("${d%/}")
  done < <(git -C "$REPO_DIR" ls-files -- '*flake.nix' ':!:lab/*' 2>/dev/null)
  ((${#dirs[@]})) || return 0 # not a git tree, or nothing staged yet
  for d in "${dirs[@]}"; do
    nested=0
    for o in "${dirs[@]}"; do
      if [[ $d != "$o" && $d/ == "$o"/* ]]; then
        nested=1
        break
      fi
    done
    ((nested)) || roots+=("$d")
  done
  if ((${#roots[@]} == 1)); then
    printf '%s\n' "${roots[0]}"
    return 0
  fi
  printf '\033[1;31merror:\033[0m %s tracked top-level flake.nix outside lab/, so which one is the fleet'\''s is ambiguous:\n' \
    "${#roots[@]}" >&2
  printf '  %s\n' "${roots[@]}" >&2
  return 1
}
if [[ -z ${FLAKE_SUBDIR:-} ]]; then
  FLAKE_SUBDIR=$(discover_flake_subdir) || exit 1
  FLAKE_SUBDIR=${FLAKE_SUBDIR:-ansible/roles/fleet/files}
fi
FLAKE_DIR="$REPO_DIR/$FLAKE_SUBDIR"
NIX_FLAGS=(--extra-experimental-features "nix-command flakes")
NIX_INSTALLER=https://nixos.org/nix/install

log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}
usage() {
  sed -n '/^# Usage:/,/^#   --  /s/^# \{0,1\}//p' "$0" >&2
  exit "${1:-1}"
}

# Only the long options above belong to us. `--` ends them, and everything
# after it is the command to run in the shell.
assume_yes=0 no_install=0 deploy=0
while [[ $# -gt 0 ]]; do
  case $1 in
    # This is a subcommand, not a flag, and the only one. It replaces the
    # shell instead of setting it up. Everything after it belongs to
    # deploy.sh, so this breaks the loop the way `--` does. `./install.sh d -n`
    # is a dry run, and the -y below is still passed.
    d)
      deploy=1
      shift
      break
      ;;
    --nix-yes)
      assume_yes=1
      shift
      ;;
    --no-nix)
      no_install=1
      shift
      ;;
    -h | --help) usage 0 ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done

[[ -f $FLAKE_DIR/flake.nix ]] || die "flake.nix not found in $FLAKE_DIR"

# This flake's devShell exists only for x86_64-linux. Say so now, instead of
# failing after a 30 MB installer download.
[[ $(uname -s) == Linux ]] || die "this flake's dev shell is x86_64-linux only (this is $(uname -s))"
[[ $(uname -m) == x86_64 ]] || die "this flake's dev shell is x86_64-linux only (this is $(uname -m))"

# A fresh install, or a fresh login shell, often has /nix filled in but the
# profile not sourced yet. So look past PATH before deciding Nix is missing.
load_nix() {
  command -v nix >/dev/null && return 0
  local p
  for p in /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh \
    /nix/var/nix/profiles/default/etc/profile.d/nix.sh \
    "$HOME/.nix-profile/etc/profile.d/nix.sh"; do
    if [[ -e $p ]]; then
      # These profile scripts read unset variables, hence the set +u.
      set +u
      # shellcheck disable=SC1090
      . "$p"
      set -u
      command -v nix >/dev/null && return 0
    fi
  done
  return 1
}

install_nix() {
  [[ $no_install == 0 ]] || die "Nix is not installed and --no-nix was given"
  command -v curl >/dev/null || die "curl is required to download the Nix installer"

  # A multi-user install needs root to make /nix, the build users and the
  # daemon unit. Without root, fall back to a single-user install under the
  # caller's $HOME.
  local mode=(--daemon) kind="multi-user (daemon)"
  if [[ $EUID -ne 0 ]] && ! sudo -n true 2>/dev/null && ! sudo -v 2>/dev/null; then
    mode=(--no-daemon)
    kind="single-user (no daemon, this user only)"
  fi

  if [[ $assume_yes != 1 ]]; then
    printf '\nNix is not installed. This will run the official installer:\n' >&2
    printf '  curl -L %s | sh -s -- %s\n' "$NIX_INSTALLER" "${mode[*]}" >&2
    printf 'Install type: %s. It creates /nix and edits your shell profile.\n' "$kind" >&2
    read -rp "Install Nix now? [y/N] " ok
    [[ $ok == [yY]* ]] || die "aborted; install Nix yourself: $NIX_INSTALLER"
  fi

  log "Installing Nix -- $kind"
  curl -fsSL "$NIX_INSTALLER" | sh -s -- "${mode[@]}" --yes \
    || die "the Nix installer failed"

  load_nix || die "Nix installed but 'nix' is not on PATH; open a new shell and re-run $0"
}

load_nix || install_nix
log "Using $(nix --version 2>/dev/null || echo nix)"

# A git flake sees only tracked files. So an untracked flake.nix makes `nix
# develop` fail with "path does not exist", or evaluate something stale.
if git -C "$REPO_DIR" rev-parse --is-inside-work-tree &>/dev/null \
  && ! git -C "$REPO_DIR" ls-files --error-unmatch \
    "$FLAKE_SUBDIR/flake.nix" &>/dev/null; then
  log "Staging flake.nix (git flakes ignore untracked files)"
  git -C "$REPO_DIR" add -- "$FLAKE_SUBDIR/flake.nix"
fi

# This comes before the general branch below, because we reach the deploy
# script by full path rather than as a command in the shell. The dev shell
# offers it as an ALIAS (see flake.nix, `alias deploy=`), and an alias does not
# exist for `nix develop -c`. That is the same reason the header's examples
# spell the path out.
#
# We still run it inside the dev shell, even though it would work outside one.
# deploy.sh needs nothing but Nix and does the rest through `nix run`. Keeping
# it inside makes `./install.sh d` exactly "open the shell, run deploy -y", so
# there is no second environment to think about when something misbehaves.
if ((deploy)); then
  DEPLOY_SH="$REPO_DIR/ansible/roles/cicd/files/deploy.sh"
  [[ -x $DEPLOY_SH ]] || die "deploy script not found or not executable: $DEPLOY_SH"
  log "Deploying this machine, skipping the switch confirmation"
  exec nix "${NIX_FLAGS[@]}" develop "$FLAKE_DIR" -c "$DEPLOY_SH" -y "$@"
fi

if [[ $# -gt 0 ]]; then
  log "Running in the dev shell: $*"
  exec nix "${NIX_FLAGS[@]}" develop "$FLAKE_DIR" -c "$@"
fi

log "Entering dev shell ($FLAKE_DIR); exit to return"
exec nix "${NIX_FLAGS[@]}" develop "$FLAKE_DIR"
