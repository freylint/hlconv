#!/usr/bin/env bash
# Where the fleet's root flake is. We find it; we do not hard-code it.
#
# ../deploy.sh and ../format.sh source this. They are the two operations of the
# cicd role, and each used to carry its own near-identical copy. After the flake
# moved into ansible/roles/fleet/files/, the path was written out in six files.
# That is the "two places that have to agree" shape this repo exists to avoid,
# and it is the worst kind, because a stale copy does not fail. It quietly
# builds, formats or pins the wrong thing.
#
# "Exactly one tracked flake.nix outside lab/" is not true any more. Every
# feature is its own flake nested under the fleet's, so eight are tracked: the
# fleet root plus the seven features. Counting them sent the callers down the
# "too many" branch on every run. The count was fourteen back when systems and
# roles were flakes too. They are plain module files now, which moves the count
# again without bringing the old rule back. The pathspec still leaves lab/ out,
# even though lab/ is not in this checkout, because the measurements that
# directory recorded had test flakes of their own. That exclusion is what stops
# a returning lab/ from re-opening the "too many" branch.
#
# The rule that still holds is nesting. The fleet's root flake is the one whose
# directory holds all the others. So the location stays a fact about the tree,
# and there is no constant to keep up to date. Real confusion, meaning two
# unrelated flakes side by side with no single directory holding the rest,
# fails loudly instead of picking one.
#
# This is the same rule as discover_flake_subdir() in ansible/check_graph.py,
# and CHECK (15) there makes sure the two agree. It is also the same rule as the
# inline copy in install.sh, which keeps its own on purpose. install.sh is the
# bootstrap. It runs before Nix exists, and so before that checker's python,
# and it cannot depend on sourcing a sibling out of a tree it may not fully
# have.
#
# The contract, which is the one install.sh's function already uses, because it
# fits together cleanly:
#
#   discover_flake_subdir <repo-dir>
#     success     prints the subdirectory (ansible/roles/fleet/files) on
#                 stdout, returns 0
#     no git tree prints nothing, returns 0. Each caller keeps its own
#                 fallback (deploy.sh: ansible/roles/fleet/files;
#                 install.sh: the same path, in its own inline copy of this
#                 function; format.sh: an empty FLAKE_DIR, which means
#                 --inputs-from is left off)
#     too many    prints the loud multi-line error to stderr, returns non-zero
#
# `|| true` and `2>/dev/null` both matter. Outside a git tree `git ls-files`
# exits non-zero, and under `set -e` that killed the caller before its own
# documented fallback could run. The tarball case was not just untested. It
# could not be reached at all.

discover_flake_subdir() {
  local repo=$1
  local -a dirs=() roots=()
  local all f d o nested
  all=$(git -C "$repo" ls-files -- '*flake.nix' ':!:lab/*' 2>/dev/null || true)
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    d=${f%flake.nix}
    dirs+=("${d%/}")
  done <<<"$all"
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
  printf 'all %s tracked flake.nix outside lab/:\n%s\n' \
    "$(printf '%s' "$all" | grep -c .)" "$all" >&2
  return 1
}
