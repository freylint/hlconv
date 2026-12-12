# The composer's helpers: the part of the composition that has to stay in Nix.
#
# ./composed.nix is GENERATED, out of ../templates/composed.nix.j2 and the
# fleet's YAML. These four helpers were carried INSIDE that template as 111
# lines with no Jinja in them, re-emitted byte for byte into the generated file
# on every run. So a third of ./composed.nix could never change, in the one
# file whose whole purpose is that `git diff` shows what a change to the data
# did. They are hand-written Nix, so they live in a hand-written file now.
#
# WHY THESE FOUR CANNOT BE GENERATED. Each one works on NIX VALUES, which is
# the one thing a template cannot reach: an attribute path resolved against the
# root flake's `inputs`, a module list forced far enough to prove it resolved,
# a kernel attribute out of nixpkgs, and the attrset a unit flake outputs.
# Everything the composer CAN work out -- which units exist, which capabilities
# a host was granted, what order the modules go in -- is worked out before Nix
# runs and arrives as data in the generated file.
#
# ../meta/nix.yml calls this the floor. This file is it.
{
  lib,
  inputs,
}: {
  # An `extraHomeModules` or `extraModules` entry is a DOTTED ATTRIBUTE PATH
  # into the root flake's `inputs`, like "nvf.homeModules.default". It is a
  # string because YAML cannot hold `inputs.nvf.homeModules.default` itself. We
  # resolve it here and name both the unit and the key that wrote it.
  # `lib.getAttrFromPath` on its own says only "attribute 'homeModule'
  # missing", which names neither who asked nor the file that asked.
  resolveInput = kind: name: key: path: let
    parts = lib.splitString "." path;
  in
    if lib.hasAttrByPath parts inputs
    then lib.getAttrFromPath parts inputs
    else
      throw ("fleet: ${kind}/${name}: ${key} entry '${path}' does not resolve "
        + "against the root flake's inputs. It is a DOT-SEPARATED ATTRIBUTE "
        + "PATH into `inputs`, authored in "
        + "ansible/roles/fleet/meta/units.yml under ${kind}.${name}.${key}. "
        + "Top-level inputs: ${lib.concatStringsSep ", " (lib.attrNames inputs)}.");

  # Force a module list far enough to prove it RESOLVED, without putting a
  # module into the export.
  #
  # It has to force each element, and the obvious test does not. MEASURED:
  # `(map (x: throw "boom") [1]) != []` evaluates to `true`. Nix compares list
  # LENGTHS first and never looks at the elements. So an "is it empty" test
  # forces the list's shape and leaves every `resolveInput` thunk untouched,
  # which is the hole, not the fix. `lib.all` forces each result of the
  # predicate, and each result seq's its own element.
  #
  # Shallow on purpose: `builtins.seq`, not `deepSeq`. The resolved values are
  # a path (disko.nixosModules.disko) and a lambda (nvf.homeModules.default).
  # deepSeq would walk a whole nixpkgs module attrset for no extra coverage,
  # and a lambda cannot be walked at all.
  modulesResolve = modules: lib.all (m: builtins.seq m true) modules;

  # The kernel line, by name. The mapping stays in Nix because the values are
  # nixpkgs attributes. The compiler resolves the NAME, from the host's role. A
  # name no kernel answers to is an error here, and also in `fleet.kernel`'s
  # enum in ./fleet-options.nix.
  kernelPackagesFor = pkgs: {
    zen = pkgs.linuxPackages_zen;
    lts = pkgs.linuxPackages;
    latest = pkgs.linuxPackages_latest;
  };

  # A FEATURE flake declares ONLY what is still its to declare: `module`. That
  # is the one piece YAML cannot hold, a path to Nix inside that flake (its
  # home.nix). A feature is the only kind still wearing a flake, and this is
  # the only thing that reads a unit flake's output. A system and a role are
  # one plain .nix file under this flake's own root, imported by path below.
  #
  # Say somebody moves a key to the YAML and leaves a copy behind in a
  # flake.nix. We must not quietly ignore that copy, because then it reads as
  # live when it is dead. We must not quietly merge it either, because then it
  # reads as the real source when the YAML is. The data has exactly one author.
  # Two authors would drift with nothing able to notice.
  #
  # Today `kind` is always "features" and `allowed` is always ["module"]. The
  # one caller that passed anything else was the roles loop, and a role is a
  # path now. The parameters stay because the THROW is the part that matters,
  # and a second feature output key is what it is here to catch.
  unitOutput = kind: name: allowed: out: let
    stale = lib.subtractLists allowed (lib.attrNames out);
  in
    lib.throwIf (stale != [])
    ("fleet: ${kind}/${name}/flake.nix declares "
      + "${lib.concatStringsSep ", " stale}, which is authored in "
      + "ansible/roles/fleet/meta/units.yml under ${kind}.${name}.")
    out;
}
