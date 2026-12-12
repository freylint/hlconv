# The `desktop` role is just a marker that the wiring is there.
#
# A role was only data about a kind of machine: which kernel it runs, which of
# the fleet's own systems it is built from, and which units it treats as
# background. All of that is data, so all of it moved. It is written in
# ../../meta/units.yml under `roles: desktop:`, with the reasoning for each
# field, and it reaches Nix through the generated composer, ../composed.nix.
# Unlike a feature or a system, a role never had a `module`, so it has nothing
# left to declare here.
#
# This file still exists on purpose. The composer
# (../../tasks/compose/resolve.yml) checks the files on disk under ../roles
# against the `roles:` entries in the YAML, both ways. And the generated
# composer, ../composed.nix, imports this file and forces the result through
# `export.kernelByRole`. So an empty role is still something that has to exist
# and has to evaluate. An output nothing references is an output nothing
# checks, and that property survived exactly, through an import instead of a
# flake input.
#
# The cost is this file: an empty attrset whose only content is the explanation
# of why it is empty.
{}
