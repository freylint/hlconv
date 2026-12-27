#!/usr/bin/env bash
# The starting point: make sure Nix is there, then open this flake's dev shell.
# It works on a host with no Nix yet.
#
# The dev shell is where the tools live: ansible, nixos-anywhere, mkpasswd,
# alejandra, shfmt, nil, statix, deadnix, nix-tree. It aliases `deploy` and
# `fmt` to the cicd role's two operations, and it puts `fleet` and
# `fleet-check` on PATH for the orchestration in ./ansible. So getting into the
# shell is all this script has to do. If Nix is already there,
# this is just a wrapper around `nix develop`.
#
# The SHELL ITSELF prints the current list, and that is the copy to trust. This
# comment said `nixos-facter` for a while after that package was dropped from
# the flake, BECAUSE NOTHING READS A COMMENT.
#
# Usage: ./install.sh [d [deploy args...] | m|modding [modding args...] | t|task [systemctl args...]] [--nix-yes] [--no-nix] [-- <command> [args...]]
#   d            deploy THIS machine now, with the switch confirmation skipped
#   m, modding   run Deadlock modding (unpack, decompile, build, inject)
#   t, task      start the journal-agent systemd user service now
#   --nix-yes  install Nix without the confirmation prompt
#   --no-nix   never install Nix; fail if it is missing
#   -h         this help
#   --         run <command> inside the dev shell instead of an interactive one
#
# Opening the shell CHANGES NOTHING on this machine. It prints what is there
# and waits. Updating this machine means typing `deploy`. Anything fleet-wide
# means typing `fleet`.
#
# `d`, `m` (`modding`), and `t` (`task`) are the exceptions. `d` runs the deploy
# and skips the confirmation. So it activates a new system generation on this
# machine with nothing else asked. It is the hands-off version of what the
# shell's `deploy` alias does by hand. `m` / `modding` runs the Deadlock
# modding playbook inside the dev shell. `t` / `task` starts the
# `journal-agent` systemd user service right away instead of waiting for
# `journal-agent.timer`.
#
# For what any of this is, start at ./README.md. This script sits at the top of
# the repo, above the flake it opens.
#
# With no command, the shell is interactive, and that is what makes the
# `deploy`, `fmt` and `tree` aliases work. A command passed after `--` is
# exec'd straight away, so aliases do NOT apply. Spell the path out, or name
# something that is a real program in the shell:
#
#   ./install.sh -- bash -c \
#     'cd ansible && ansible-playbook cicd.yml --tags format'
#                                        (what `fmt-c` aliases to)
#   ./install.sh -- bash -c 'git ls-files | tree --fromfile -a -L 2'
#                                        (what `tree -L 2` aliases to)
#   ./install.sh -- ansible-doc -t role -r ansible/roles cicd
#                                        (what the two cicd operations take)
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
# reasons in ansible/roles/fleet/tasks/graph/flake.yml: the flake root is the
# directory of the ONE tracked flake.lock. The fleet pins everything from one
# lock, which is why there is exactly one, and real confusion is a hard failure
# rather than a guess.
#
# The lock is the marker, and either name would do today: the tree holds one
# flake.nix and one flake.lock, in the same directory. The lock is the one that
# stayed right through every move. The rule used to be nesting over tracked
# `*flake.nix`, the root flake being the one whose directory held all the
# others, which needed a count and a containment test. See
# ansible/roles/fleet/tasks/graph/flake.yml for the counts it went through.
#
# This is the LAST remaining second copy of the rule, and it is kept on
# purpose, because this is the bootstrap. It runs before Nix exists, and so
# before the ansible this flake pins exists, so it cannot ask the graph checks
# and it cannot read the inventory that declares the answer. There used to be a
# third copy, in bash, in the cicd role's files/lib/flake.sh, with a graph
# check comparing it against a fourth in python. Those are task files now and
# read `flake_subdir` straight from the inventory. The fallback below is for a
# tarball with no git.
REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
discover_flake_subdir() {
  local -a locks=()
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    locks+=("$f")
  done < <(git -C "$REPO_DIR" ls-files -- '*flake.lock' ':!:lab/*' 2>/dev/null)
  ((${#locks[@]})) || return 0 # not a git tree, or nothing committed yet
  if ((${#locks[@]} == 1)); then
    dirname -- "${locks[0]}"
    return 0
  fi
  printf '\033[1;31merror:\033[0m %s tracked flake.lock outside lab/, so which directory is the fleet'\''s flake root is ambiguous:\n' \
    "${#locks[@]}" >&2
  printf '  %s\n' "${locks[@]}" >&2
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
assume_yes=0 no_install=0 deploy=0 modding=0 task=0
while [[ $# -gt 0 ]]; do
  case $1 in
    # These are subcommands, not flags. They replace the shell instead of
    # setting it up. Everything after them is handed to the command they run,
    # so they break the loop the way `--` does.
    # `./install.sh d -e cicd_deploy_check=true` is a dry run, and the
    # no-confirmation setting below is still passed.
    d)
      deploy=1
      shift
      break
      ;;
    m | modding)
      modding=1
      shift
      break
      ;;
    t | task)
      task=1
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

# `t` / `task` talks straight to the host's systemd user manager, so it does
# not need Nix or the dev shell.
if ((task)); then
  command -v systemctl >/dev/null \
    || die "systemctl is required to run journal-agent"
  systemctl --user cat journal-agent.service >/dev/null 2>&1 \
    || die "journal-agent.service is not installed for this user (run ./install.sh d first)"
  start_args=(--no-block)
  for arg in "$@"; do
    [[ $arg == --wait ]] && start_args=()
  done
  state=$(systemctl --user show -p ActiveState --value journal-agent.service)
  if ((${#start_args[@]})) && [[ $state == activating || $state == active ]]; then
    log "journal-agent.service is already running (state: $state)"
    log "Follow logs: journalctl --user -u journal-agent.service -f"
    exit 0
  fi
  log "Starting journal-agent.service"
  systemctl --user start "${start_args[@]}" "$@" journal-agent.service
  if ((${#start_args[@]})); then
    log "Follow logs: journalctl --user -u journal-agent.service -f"
  fi
  exit 0
fi

# Both of these are tracked, so a checkout has them. flake.nix used to be
# generated, which meant a fresh checkout had none and this script carried a
# pinned `nix-shell` to render one before it could open the real shell. See
# ansible/roles/fleet/files/flake.nix, on why that went.
[[ -f $FLAKE_DIR/flake.nix ]] || die "no flake.nix in $FLAKE_DIR"
[[ -f $FLAKE_DIR/flake.lock ]] \
  || die "no flake.lock in $FLAKE_DIR, so nothing pins this fleet's tools"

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

# This comes before the general branch below, because the deploy is spelled out
# here rather than reached as a command in the shell. The dev shell offers it as
# an ALIAS (see flake.nix, `alias deploy=`), and an alias does not exist for
# `nix develop -c`. That is the same reason the header's examples spell their
# commands out.
#
# It used to exec a script, ansible/roles/cicd/files/deploy.sh, by full path.
# That operation is a task file now, so this enters it the way
# ansible/cicd.yml does. The two `-e` settings are what the script's `-y` was:
# really switch, and do not stop to ask. The role defaults to neither, because
# a prompt protects a person at a terminal and protects a hands-off run not at
# all.
#
# We still run it inside the dev shell, even though the fleet CLI it reaches
# needs nothing but Nix. Keeping it inside makes `./install.sh d` exactly "open
# the shell, run deploy", so there is no second environment to think about when
# something misbehaves. It also means `ansible-playbook` is the flake's.
if ((deploy)); then
  [[ -f $REPO_DIR/ansible/cicd.yml ]] \
    || die "no ansible/cicd.yml in $REPO_DIR, so there is no deploy to run"
  log "Deploying this machine, skipping the switch confirmation"
  # cd first: ansible.cfg's `inventory` is relative to its own directory.
  exec nix "${NIX_FLAGS[@]}" develop "path:$FLAKE_DIR" -c bash -c \
    'cd "$1"/ansible && shift && exec ansible-playbook cicd.yml --tags deploy \
       -e cicd_deploy_check=false -e cicd_deploy_confirm=false "$@"' \
    bash "$REPO_DIR" "$@"
fi

if ((modding)); then
  [[ -f $REPO_DIR/ansible/deadlock-modding.yml ]] \
    || die "no ansible/deadlock-modding.yml in $REPO_DIR, so there is no modding play to run"
  log "Running Deadlock modding pipeline (unpack, decompile, build, inject)"
  # cd first: ansible.cfg's `inventory` is relative to its own directory.
  exec nix "${NIX_FLAGS[@]}" develop "path:$FLAKE_DIR" -c bash -c \
    'cd "$1"/ansible && shift && exec ansible-playbook deadlock-modding.yml \
       -e deadlock_modding_inject_stop_dmm=true "$@"' \
    bash "$REPO_DIR" "$@"
fi

if [[ $# -gt 0 ]]; then
  log "Running in the dev shell: $*"
  exec nix "${NIX_FLAGS[@]}" develop "path:$FLAKE_DIR" -c "$@"
fi

log "Entering dev shell ($FLAKE_DIR); exit to return"
exec nix "${NIX_FLAGS[@]}" develop "path:$FLAKE_DIR"
