# The monorepo's own Nix: what this repo authors itself and more than one thing
# reads.
#
# It starts with one thing, ./breeze.nix, the palette. That file used to live
# in the fleet's flake, next to the two modules that read it, and it works
# there. What it could not do there was be read by anything else. A flake
# cannot name a file above its own root, so the fleet's flake root was the
# ceiling on who could see the palette, and the fleet is one consumer of it,
# not the owner of it.
#
# NO INPUTS, and that is load-bearing. A flake with no inputs has nothing to
# pin, so Nix writes no flake.lock for it. Measured: evaluating this flake
# leaves this directory with exactly the two files in it. The tree therefore
# still holds exactly ONE tracked flake.lock, the fleet's, which is how
# ../../fleet/tasks/graph/flake.yml finds the fleet's flake root. A second lock
# would make that question ambiguous, and it is the one marker that never
# moved.
#
# So the first real package to land here costs something, and it is worth
# knowing the price before it is paid: a package needs a `pkgs`, `pkgs` needs
# nixpkgs, and a nixpkgs input needs a lock. Two ways out, when that day comes:
# pin nixpkgs here and widen that check from "exactly one lock" to a named set,
# or export a function of `pkgs` and let the caller bring its own, which keeps
# this flake lock-free and keeps one nixpkgs in the tree. The second is the
# cheaper one, and it is the reason `packages` below is written as an output
# that exists and is empty rather than left out.
{
  description = "The hlconv monorepo's own Nix: shared values, and the repo's own packages";

  outputs = _: let
    # Hard-coded, like the fleet's flake does it, and for the same reason: this
    # repo builds for one platform. There is no nixpkgs here to ask for a
    # system list, and inventing a `forAllSystems` for an empty package set
    # would be a scaffold around nothing.
    system = "x86_64-linux";
  in {
    # Plain Nix values, which is what a palette is. ./breeze.nix is an attrset
    # of fifteen colour strings; it is not a derivation and nothing builds it.
    # That is why it is `lib` and not `packages`: a `packages` entry has to be
    # a derivation, and wrapping fifteen strings in one so the word fits would
    # add a build step to a lookup.
    #
    # ../tasks/check.yml reads this, and is the reason the output has a reader
    # inside the repo rather than only outside it.
    lib.breeze = import ./breeze.nix;

    # The repo's own packages. Empty today: nothing has moved in here yet, and
    # the header above says what the first one will cost.
    #
    # It is declared, rather than left out, so that `nix flake show` on this
    # directory answers the question. An output that is absent reads as "this
    # flake does not do packages"; an output that is present and empty reads as
    # "it does, and there are none yet", which is the true one.
    packages.${system} = {};
  };
}
