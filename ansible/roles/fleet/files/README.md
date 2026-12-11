# The flake at `ansible/roles/fleet/files/`

This directory is the flake. It holds `flake.nix`, the tree's only
`flake.lock`, `nixpkgs-config.nix`, `composed.nix`, `fleet-options.nix` and
`users/`. It also holds the seven smaller flakes that this flake pulls
together, under `features/`. So that is eight `flake.nix` files and one lock
file. There used to be a `pkg/` here too, holding one overlay and a 201 MB
vendored submodule that built `deadlock-mod-manager`. The fleet takes nixpkgs'
own package now, so `pkg/` is gone, and with it every `?submodules=1` this repo
used to carry. `systems/` and `roles/` hold plain `.nix` files. The next section
covers those. This directory used to be the top of the repo. For a while it was
a top-level `nix/`. It now sits inside the Ansible role that deploys it, as
that role's `files/`, next to its `meta/`, `tasks/` and `templates/`.

Do not edit `flake.nix` by hand. The Ansible role that deploys this flake
writes it from
[`../templates/flake.nix.j2`](../templates/flake.nix.j2),
using the `fleet_units` list in
[`../../../inventory/hosts.yml`](../../../inventory/hosts.yml). That happens in
the role's `check` step. `check` runs before the gate stages the work tree, so
what Nix reads is always what was just written. Edit the template or the
inventory instead. An edit to `flake.nix` is wiped on the next `fleet check`.
Everything else in here is written by hand.

Nothing in [`../tasks/`](../tasks) copies this directory anywhere. The flake is
*evaluated* on the control node. It reaches a host as `nixos-rebuild --flake`,
which is one atomic switch, not a file transfer. The Nix tree is the tree
Ansible writes into and then evaluates, so it is not an asset of the role.

## How to write the flakeref

The flakeref is the subdirectory path with a `./` in front and no query:

```
./ansible/roles/fleet/files          # correct
```

Nix walks *up* from that path to find the git root. It works out
`dir=ansible/roles/fleet/files` on its own. So the flake's source is the whole
tracked tree.

This used to read `ansible/roles/fleet/files?submodules=1`, and that query was
doing two jobs at once. It pulled `pkg/`'s submodule into the flake's source,
and it also stopped the bare path being read as a registry short name. The
submodule is gone, so only the second job is left, and a leading `./` does it.

Only one form is wrong now, and it is a hard error rather than a wrong machine:

| written as | source Nix uses | result |
|---|---|---|
| `./ansible/roles/fleet/files` | the repo, with `dir=` | the closure you wanted |
| `ansible/roles/fleet/files?submodules=1` | the repo, with `dir=` | the same closure. The old form still works; it just asks for a submodule that no longer exists |
| `/abs/path/to/ansible/roles/fleet/files` | the repo, with `dir=` | the same closure. This is the form the inventory's `flake_ref` builds |
| `git+file://<repo>?dir=ansible/roles/fleet/files` | the repo, with `dir=` | the same closure. [`../../../check_graph.py`](../../../check_graph.py) uses it, because it is handed a repo root rather than a flake path |
| `path:ansible/roles/fleet/files` | the subtree on disk | the same closure **today**, and a different source. See below |
| `ansible/roles/fleet/files` (bare, no `./`) | nothing | `error: GitHub URL 'flake:ansible/roles/fleet/files' is invalid`. A bare path with more than one segment is read as a registry short name and refused flat out |

Measured on this tree, by evaluating
`nixosConfigurations.nixos.config.system.build.toplevel.drvPath` through each
form. The first five all gave `cfg3bsvdr7cj62jxqwm2z133b4inqg6z`. That is new:
`path:` used to give a different derivation, because it copied the subtree
without the submodule's contents, and `./` without a query used to fail
outright on the submodule's untracked `package.nix`. Removing the submodule
collapsed three of the old rows into one answer.

`path:` is still not the same thing, and the difference is in the *source*
rather than in today's closure. The git forms copy the TRACKED tree. `path:`
copies the subtree as it sits on disk, untracked files included. Measured, by
adding one untracked file under this directory and asking each form for its own
`outPath`:

| form | source before | source after an untracked file |
|---|---|---|
| `git+file://<repo>?dir=…` | `8l2vacl…-source/ansible/roles/fleet/files` | `8l2vacl…` — unchanged |
| `path:…/ansible/roles/fleet/files` | `l3aasv2…-source` | `87z4k51…-source` — moved |

So the closures agree only because nothing untracked is imported. Use a git
form, and a new file is invisible until it is staged, which is the property
[`../tasks/check.yml`](../tasks/check.yml) stages the work tree for.

The last row of the first table got better when this tree moved. Back when this
directory was a top-level `nix/`, the bare form was a one-segment flakeref. That
is a registry short name, and it resolves: `flake:nix` means
`github:NixOS/nix`. So the slip evaluated the Nix source repo instead of
failing, with no error at all. A path with more than one segment has no
registry entry to hit, so the same slip is an error again.

You reach a feature flake the same way when you want to evaluate one by itself,
with no host composed around it:

```
nix eval --json "path:ansible/roles/fleet/files/features/gaming#fleetFeature" --apply 'f: f {}'
{"module":"/nix/store/…-source/home.nix"}
```

`module` is all of it. A feature flake's `units` and `requires` are not there to
evaluate any more. They are *data*, and they are written in
[`../meta/units.yml`](../meta/units.yml) instead. Read them the way the composer
reads them, out of the merged spec. That needs the root flake, so it needs the
row-1 form:

```
nix eval --json "./ansible/roles/fleet/files#fleetExport" --apply 'e: e.features.gaming'
{"requires":["graphics_32bit","gamemode"],"units":["app-Deadlock*"]}
```

`path:` is fine for a feature, and that does not fight the table above. A
feature directory holds nothing untracked and declares no inputs, so the one
difference the table records cannot bite. The empty `f {}` is enough to apply it
for the same reason: there are no inputs to hand it. There is no matching trick
for a system or a role. Those are not flakes and have no output to ask for, so
you read them as plain files.

## The three kinds of unit

Only a feature is a flake. A feature is a directory under `features/` with one
flake and one output, and the output name is the contract. A system and a role
are single `.nix` files. The generated composer reaches them by import, and the
contract is whatever the file evaluates to:

| kind | what it is | the contract |
|---|---|---|
| `systems/<name>.nix` | a plain NixOS module: a lambda over module args, the module body itself | [`composed.nix`](composed.nix) imports the file by path, so it has to exist and has to evaluate as a module. There is no output name to get right, and nothing wraps the body |
| `features/<name>/` | a flake, output `fleetFeature` | a function → `{module = ./home.nix;}`: that one key and nothing else |
| `roles/<name>.nix` | a file holding `{}`, an empty attrset | the same import, forced by the composer: still checked against the YAML both ways, still something that has to evaluate |

A system and a role lost their wrapper flakes. Here is why. A `path:` flake
input has to be a directory with a real `flake.nix` in it, and a flake cannot
name a file above its own root. So a wrapper flake over a module body in a
sibling file fails with `error: access to absolute path
'/nix/store/body.nix' is forbidden in pure evaluation mode`. The body had to sit
inside the wrapper. Neither kind declared an input of its own, since the root
pins everything, so neither gained a thing from being a flake. Each was already
a plain expression in a flake costume, and the wrapper was the only reason every
unit needed its own directory. A feature keeps its flake, because its one output
is *a path inside that flake*. That is the case the form exists for.

Everything else a unit used to declare is plain data, and plain data is written
in Ansible now. A feature's `units`, `requires` and `extraHomeModules`, a
system's `extraModules`, and a role's `kernel`, `systems` and `backgroundUnits`
all live in [`../meta/units.yml`](../meta/units.yml). They reach Nix through the
generated [`composed.nix`](composed.nix). `module` stays in a feature's flake,
because it is *a path inside that flake* (`./home.nix`), and a module is the one
thing YAML cannot hold. A system has no `module` key at all now. The file *is*
the module. [`composed.nix`](composed.nix) imports it by path instead of
applying an output and picking one key out of it. So the step that could name
the wrong key is gone, not just checked. Two units used to reach into a flake
input: nvf's home-manager module and disko's NixOS module. Both now name it in
the YAML as a dotted attribute path into the root's `inputs`
(`nvf.homeModules.default`), and `composed.nix` resolves it. So neither unit
takes `inputs` any more. The closed set of keys lives in
[`../../../compile_manifest.py`](../../../compile_manifest.py). It refuses a key
it does not know and lists the ones it does. The generated composer still
refuses a unit that declares a key that moved.

So a role has nothing left to declare. [`roles/desktop.nix`](roles/desktop.nix)
is kept anyway, as a marker that the wiring is there. The compiler checks the
files under `roles/` against the YAML's `roles:` entries both ways. The
generated composer forces each role file (`import ./roles/desktop.nix`). So an
empty attrset is still something that has to exist and has to evaluate. An
output nothing referenced was an output nothing checked, and that property
survived the collapse. It just runs through an import now instead of a flake
input.

No feature declares an input. The root pins everything once. That is why there
is one `flake.lock` here and no second nixpkgs. Nix cannot glob flake inputs,
so the input list in [`flake.nix`](flake.nix) is the one place a new feature is
named. You add the feature to `fleet_units` in the inventory, and the template
writes that input. Nothing cross-checks that list any more. The old Nix composer
compared it against the directory listing both ways and said which side was
missing. The compiler reads the YAML and the directory listing, but not the
inventory's input list. So an input with no directory is now a plain Nix
evaluation error.

## The composer is generated

There is no `fleet/` directory and no composer written in Nix. The whole fleet
is static data. So
[`../../../compile_manifest.py`](../../../compile_manifest.py) *works out* the
composition at compile time and writes it to
[`composed.nix`](composed.nix): one module list per host, in order, with the
capability bus already spread over the requesters each grant came from. `git
diff` on that file is where you review a change in composition. One part did
not move: the options tier 1 reads. Those stay in
[`fleet-options.nix`](fleet-options.nix), as hand-written Nix, because
declaring an option is not composition.

One thing was dropped on purpose: the tier guard. It asserted that a
capability-owned option was set only by the file allowed to own it. It used
Nix's own `definitionsWithLocations` to trace a definition back to a file.
Nothing outside Nix can do that, so there is no replacement. Writing
`hardware.graphics.enable32Bit` straight into a tier-1 module is no longer an
error. It is just not how the fleet does it.

## What this layout costs

A flake cannot name a path above its own root. From in here there is no Nix
expression for `ansible/bin/fleet`, the playbook, or the inventory. All three
sit in `../ansible/`, above this directory. The `fleet` CLI in `flake.nix` works
around that by walking up from `${self}`, inside the store path, looking for the
directory that has `ansible/bin/fleet`. The comment there says so. The reason
the workaround exists is that the flake sits in a subdirectory of the repo it
drives. Moving out of the role made the walk shorter but did not remove it.

The rule bites once more, at the feature boundary, because a feature directory
is a flake root of its own. The system and role files are inside this flake, so
they are past that boundary:

- [`systems/base.nix`](systems/base.nix) could now
  `import ../nixpkgs-config.nix`. It is a plain module inside this flake, not a
  root of its own, so nothing stops it. It does not, and the `nixpkgsConfig`
  module argument stays. The flake boundary was never the reason. The composer
  imports [`nixpkgs-config.nix`](nixpkgs-config.nix) once and hands the same
  value to both readers. So the config is exactly one copy, with no second
  `import` that could drift. That matters more than it sounds, because the
  config carries openclaw's `permittedInsecurePackages` version string as well
  as `allowUnfree`. (A feature is still a flake, so it still cannot reach the
  config at all.)
- a host file can no longer name its hardware module by path.
  [`ansible/inventory/host_vars/nixos.yml`](../../../inventory/host_vars/nixos.yml)
  says `hardware: hardware-nixos`, a system name. The composer resolves it
  against `systems/`. An unknown name is an error that lists the known set.

The second one is the same trade as the `${self}` walk-up. The boundary that
makes a contract checkable is also a boundary a path cannot cross. So what used
to be an `import` becomes something the composer hands over, or resolves by
name. The first one shows what that trade costs when the boundary buys nothing.
A unit with no inputs of its own got the limit and none of the checking. That is
why it is a plain file again.

Start at [`README.md`](../../../../README.md), at the top of the repo, for what
this all is.
