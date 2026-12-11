#!/usr/bin/env bash
# Format every Nix and shell file in this worktree.
#
# Nix goes through alejandra, and shell through shfmt. Both come from the dev
# shell. Outside it, they are fetched from this flake's nixpkgs, so a plain
# login works too. That path does get used, and it was broken for as long as
# the flake has lived inside the role (see `tool` below).
#
# alejandra is also the flake's `formatter`, so saving in an editor agrees with
# this. So does `nix fmt`, but only when you point it at the flake:
#
#   nix fmt ansible/roles/fleet/files        ok
#   nix fmt                                  error: path "…/hlconv" is not
#                                            part of a flake
#
# The two no longer disagree about which files they cover, and they used to.
# `nix fmt <flake>` walks the flake subtree, which once included
# pkg/deadlock-mod-manager, a vendored copy of an upstream checkout pinned as a
# git submodule. `nix fmt` reformatted 6 of its files, which left the submodule
# dirty and drifted from upstream for no reason. This script's list comes from
# `git ls-files` on the outer repo, where a submodule is one gitlink entry and
# not its contents, so those 6 were left alone. The submodule is gone, so that
# particular difference is gone with it. `git ls-files` still differs from a
# walk in the ways .gitignore decides.
#
# No file counts here, on purpose. The pair measured earlier (134 files here,
# 36 .nix under the flake) went stale the moment every system, feature and role
# became its own flake, and a stale count reads exactly like a measured one.
# `format.sh -l` prints the current list, and that is the list to trust.
#
# Use this script. `nix fmt` is for an editor pointed at one file.
#
# Usage: format [-c] [-l] [-h]
#   -c  check only: exit 1 if anything is unformatted, change nothing
#   -l  list the files that would be touched, then exit
#   -h  this help
#
# The scope is the current git worktree, whichever one you are standing in,
# including .claude/worktrees/*. That means tracked files plus untracked files
# that are not ignored, so a new file is formatted before it is ever
# committed.
set -euo pipefail

# shfmt uses tabs by default, and -i 2 matches this tree. -ci indents case
# bodies, and -bn keeps binary operators at the end of a line. No -kp, on
# purpose: it keeps column padding even when it splits a one-line function, so
# each statement slides further right into nonsense.
SHFMT_FLAGS=(-i 2 -ci -bn)

log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }

die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

usage() {
  sed -n '/^# Usage:/,/^#   -h/s/^# \{0,1\}//p' "$0" >&2
  exit "${1:-1}"
}

check_only=0 list_only=0
while getopts ":clh" opt; do
  case $opt in
    c) check_only=1 ;;
    l) list_only=1 ;;
    h) usage 0 ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -eq 0 ]] || usage

# Format the working tree, not the flake's read-only copy in the store. Falling
# back to the script's own parent keeps this working in a tarball checkout. We
# resolve it before the cd, because ${BASH_SOURCE[0]} can be relative, and
# after `cd "$ROOT"` it would resolve against the wrong directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# ../../../.. from this file's directory, which is the cicd role's files/.
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || ROOT=$SCRIPT_DIR/../../../..
ROOT=$(cd -- "$ROOT" && pwd)
cd "$ROOT"

# The flake, for --inputs-from. Not $ROOT. The flake moved into the Ansible
# role that deploys it, so the repo root is not a flake any more, and
# `--inputs-from "$ROOT"` failed outright:
#
#   error: path "…/hlconv" is not part of a flake
#
# That, plus the bug fixed just below, turned "the formatter could not start"
# into "your files are unformatted".
#
# We find the flake here rather than naming it. The rule and its reasons live in
# ./lib/flake.sh, shared with ./deploy.sh. The bug it replaced was `head -1`,
# which quietly took whichever tracked flake.nix sorted first
# (ansible/roles/fleet/files/features/ai). A feature flake declares no inputs
# at all, so the --inputs-from pin below did nothing and pointed at the wrong
# tree, and it did not fail.
#
# With no git tree, the lib prints nothing and succeeds. That is this script's
# own fallback: an empty FLAKE_DIR, --inputs-from left off, and a warning at
# the point where it is used.
# shellcheck source=lib/flake.sh
. "$SCRIPT_DIR/lib/flake.sh"
flake_subdir=$(discover_flake_subdir "$ROOT") || exit 1
if [[ -n $flake_subdir ]]; then
  FLAKE_DIR=$ROOT/$flake_subdir
else
  FLAKE_DIR= # no git tree: no pin, and a warning where it is used
fi

# Each tool is resolved once, to a store path, and failing to resolve stops us
# here instead of later. `alejandra --check` exits non-zero to mean "these
# files need formatting", and so does a tool that could not run at all. The
# earlier version ran the tool inside the check and read any non-zero exit as
# unformatted files. So outside the dev shell it printed a nix error, then
# "unformatted files listed above", and exited 1. A formatter that cannot start
# says nothing at all about the tree.
#
# --inputs-from pins the tool to this flake's nixpkgs, so formatting comes out
# the same every time instead of depending on the caller's channel.
declare -A TOOL_CMD=()
resolve_tool() {
  local bin=$1 path
  [[ -n ${TOOL_CMD[$bin]:-} ]] && return 0
  if command -v "$bin" >/dev/null; then
    TOOL_CMD[$bin]=$(command -v "$bin")
    return 0
  fi
  command -v nix >/dev/null || die "neither $bin nor nix is on PATH"
  local pin=()
  if [[ -n $FLAKE_DIR ]]; then
    pin=(--inputs-from "$FLAKE_DIR")
  else
    log "warning: no flake found; $bin comes from the caller's nixpkgs, unpinned"
  fi
  # Keep stdout and stderr apart. `2>&1` on a command substitution mixes
  # them. In a dirty tree, nix writes "warning: Git tree … is dirty" to stderr
  # on every run, and that text would land inside the captured store path and
  # break the next line.
  local err
  err=$(mktemp)
  if ! path=$(nix --extra-experimental-features "nix-command flakes" \
    build --no-link --print-out-paths "${pin[@]}" "nixpkgs#$bin" 2>"$err"); then
    local msg
    msg=$(cat "$err")
    rm -f "$err"
    die "could not get $bin from nixpkgs:"$'\n'"$msg"
  fi
  rm -f "$err"
  [[ -x $path/bin/$bin ]] || die "$bin is not in $path/bin"
  TOOL_CMD[$bin]=$path/bin/$bin
}

tool() {
  local bin=$1
  shift
  resolve_tool "$bin"
  "${TOOL_CMD[$bin]}" "$@"
}

# Tracked files, plus untracked files that are not ignored. They come back
# NUL-separated so odd filenames survive. .gitignore leaves out /.claude/,
# which keeps this out of sibling worktrees.
mapfile -d '' -t candidates < <(git ls-files -z --cached --others --exclude-standard)

nix_files=() sh_files=()
for f in "${candidates[@]}"; do
  # --cached still lists files that were deleted from the working tree.
  [[ -f $f ]] || continue
  case $f in
    *.nix)
      nix_files+=("$f")
      continue
      ;;
    *.sh)
      sh_files+=("$f")
      continue
      ;;
  esac
  # Shell scripts with no extension, found by their shebang. A file with no
  # trailing newline still fills in $line, so ignore read's exit status.
  IFS= read -r line <"$f" || true
  [[ $line =~ ^#!.*[[:space:]/](bash|sh)$ ]] && sh_files+=("$f")
done

if [[ $list_only == 1 ]]; then
  ((${#nix_files[@]})) && printf '%s\n' "${nix_files[@]}"
  ((${#sh_files[@]})) && printf '%s\n' "${sh_files[@]}"
  exit 0
fi

# Do this first, so "the formatter could not start" cannot be mistaken for an
# answer about the tree below.
((${#nix_files[@]} == 0)) || resolve_tool alejandra
((${#sh_files[@]} == 0)) || resolve_tool shfmt

rc=0
if [[ $check_only == 1 ]]; then
  # alejandra --check and shfmt -l both report without writing anything.
  # Alejandra names the files that need work, but it also prints a banner when
  # it has nothing to say, so we keep its output only on failure. Its -q would
  # hide the message *and* zero the exit status, so we cannot use it here.
  if ((${#nix_files[@]})); then
    nix_report=$(tool alejandra --check "${nix_files[@]}" 2>&1) || {
      printf '%s\n' "$nix_report" >&2
      rc=1
    }
  fi
  if ((${#sh_files[@]})); then
    # shfmt -l exits non-zero as soon as it has something to report, and
    # under set -e that would kill the script before the summary below.
    unformatted=$(tool shfmt "${SHFMT_FLAGS[@]}" -l "${sh_files[@]}") || true
    if [[ -n $unformatted ]]; then
      printf '%s\n' "$unformatted" >&2
      rc=1
    fi
  fi
  if ((rc == 0)); then
    log "all ${#nix_files[@]} Nix and ${#sh_files[@]} shell files are formatted"
  else
    log "unformatted files listed above; run 'fmt' to fix"
  fi
  exit "$rc"
fi

# -q drops alejandra's per-file chatter. The summary below covers it.
((${#nix_files[@]} == 0)) || tool alejandra -q "${nix_files[@]}"
((${#sh_files[@]} == 0)) || tool shfmt "${SHFMT_FLAGS[@]}" -w "${sh_files[@]}"
log "formatted ${#nix_files[@]} Nix and ${#sh_files[@]} shell files in $ROOT"

# A git flake sees only tracked files, so a freshly formatted but untracked
# file is still invisible to `nix flake check`. Say so instead of staging it.
untracked=$(git ls-files --others --exclude-standard -- '*.nix')
if [[ -n $untracked ]]; then
  log "note: untracked Nix files are invisible to the flake until staged:"
  printf '%s\n' "$untracked" | sed 's/^/  /' >&2
fi
