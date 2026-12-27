#!/usr/bin/env bash
# Ensure Nix is installed, then open the repo dev shell (or run a subcommand).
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
# Opening the shell changes nothing on this host. `d`, `m`, and `t` run right away.
# Commands passed after `--` run via `nix develop -c`, so shell aliases do not apply.
set -euo pipefail

# Find the flake directory from the single tracked flake.lock.
# Kept inline because this script runs before Nix or Ansible exists.
# Falls back to ansible/roles/fleet/files outside a git checkout.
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
    # Subcommands replace the shell; forward all remaining args to them.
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

# Verify flake files exist before installing Nix or opening the shell.
[[ -f $FLAKE_DIR/flake.nix ]] || die "no flake.nix in $FLAKE_DIR"
[[ -f $FLAKE_DIR/flake.lock ]] \
  || die "no flake.lock in $FLAKE_DIR, so nothing pins this fleet's tools"

# Fail early on unsupported platforms before downloading Nix.
[[ $(uname -s) == Linux ]] || die "this flake's dev shell is x86_64-linux only (this is $(uname -s))"
[[ $(uname -m) == x86_64 ]] || die "this flake's dev shell is x86_64-linux only (this is $(uname -m))"

# Source Nix profile scripts in case /nix is installed but not yet on PATH.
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

  # Use multi-user install with root, or single-user fallback under $HOME.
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

# Run deploy inside the dev shell with confirmation off (`nix develop -c` has no shell aliases).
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
