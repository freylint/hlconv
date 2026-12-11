#!/usr/bin/env python3
"""Graph checks across the Ansible/Nix boundary, run before Nix does.

This keeps the one real win of architecture A1. A single step that sees every
role, every host and every capability at once can check the *graph*, and no
amount of narrowing the option universe looks at that.

Here is what it catches that the Nix side cannot:

  1. an inventory host with no ansible/inventory/host_vars/<name>.yml behind
     it, or the other way round. (It used to name fleet/hosts/<name>.nix.
     Then the fleet's host data moved into Ansible's files. The host set comes
     from those filenames now, so there is no per-host .nix left to name.)
  2. an Ansible role that depends on a role which does not exist. (It also
     used to check that tier dependencies point UPWARD. Every role declares
     `dependencies: []` on purpose, so the dependency graph has no edge for
     that comparison to look at, and it could never fire. It is gone. See the
     note where it used to be.)
  3. a role whose `composes:` line disagrees with its own files, either way:
     `composes: true` with no templates/ to compose with, or `composes: false`
     while a template writes a .nix into the flake
  4. a capability name that does not exist. The message names the host, the
     requester and the known set. Nix catches it too, but only as
     `attribute 'x' missing`, which is on purpose (see check.nix's capRef)
  5. a host role with no kernel. The kernel line is written in
     ansible/roles/fleet/meta/units.yml under roles.<role>.kernel.

The fleet is now ONE role with one entry point per operation, so there are
also the endpoint checks. Every one of these was measured silent while the ten
endpoint designs were scored:

  6. an operation that exists in some of its four places but not all four: a
     task file, an entry in meta/nix.yml's `operations`, an argument_specs
     entry point, and a tasks_from: in playbook.yml. Three out of four is a
     half-wired command, and the CLI reads the task directory, so it would
     still offer it.
  7. a bare `include_role` with no `apply:` block. The tasks a dynamic include
     pulls in do not inherit its tags, so `--tags switch` runs the include and
     skips its body. The operation does nothing and exits 0.
  8. `import_role` for an entry point that has a required argument. A static
     import pushes that check into every run, so one operation's required
     argument becomes required fleet-wide.
  9. an argument_specs option with no `description`. The spec still works, and
     `ansible-doc -t role fleet` refuses the whole file. That file is where
     the operations are supposed to be findable.
 10. a gate play not tagged `always`, or an install play not tagged `never`.
 11. a `--limit` in the CLI that leaves out the gate play's host pattern. The
     gate is its own play, so `--limit nixos` matched none of its hosts.
     Ansible printed `skipping: no hosts matched`, and the switch ran anyway,
     ungated, exit 0. Check (10) looked at the tags. Nothing looked at the
     host pattern.
 12. an inventory `flake_subdir` that does not point at the flake. The flake
     lives in ansible/roles/fleet/files/, inside the role that deploys it, and
     every evaluation is built from that one string. A stale copy makes `nix
     eval` call the whole repository "not part of a flake".
 13. a relative path in a comment that does not resolve. These files explain
     themselves by pointing at each other, and moving the flake into the role
     broke thirteen of those pointers at once, quietly, because a comment has
     no build step. A reference that resolves can be checked. One that does
     not is a lie that reads like documentation.
     YAML IS IN SCOPE TOO, since the move. The fleet's hand-written data, and
     the prose that explains it, now live in group_vars/, host_vars/,
     roles/fleet/meta/ and hosts.yml. Those named 37 paths relatively with
     nothing checking any of them. The property has nothing to do with what
     language a file is in, so it is not checked per language.
 14. a markdown link in the README or the papers that does not resolve. This
     is (13) one level out, where the documents hold the reasoning and point
     at each other and at what they describe. A stale link reads exactly like
     a live one.
 15. the shell copy of the flake-discovery rule disagreeing with this one.
     roles/cicd/files/lib/flake.sh carries the rule in bash, because deploy.sh
     and format.sh run before any python this flake pins exists. Two versions
     of "where is the flake" is the same shape as (12), so this one is checked
     instead of trusted.
 16. the cicd role half-wired, the same four ways (6)-(10) catch for the
     fleet: a task file not in `operations`, an `operations` entry with no
     task file, no entry point in argument_specs.yml, or nothing in cicd.yml
     entering the role at it. Plus the `never` tag on the play that switches
     this machine, the same rule as the fleet's `install`.
 17. a generated composer that is behind the YAML it was compiled from. The
     fleet's hand-written data lives in Ansible's files, and
     ansible/compile_manifest.py turns it into composed.nix, which the root
     flake imports. A STALE composer EVALUATES CLEANLY, because it is valid
     Nix that describes the PREVIOUS fleet, and nothing in the language can
     see the YAML to compare against. It would build and switch the wrong
     machine. Nothing in the language can prevent that, so freshness is a gate
     check instead: the compiler runs here in --check mode, and its failure is
     this checker's failure.
 18. a COLLAPSED unit that still carries a flake output set. A system or a
     role is one file now: systems/<name>.nix or roles/<name>.nix, a plain
     NixOS module the composer imports by path. A file that holds `outputs` or
     `description` but is not NAMED flake.nix is the one shape nothing
     reports. `nix flake` has no way to say it, `nil` will not root an editor
     on it, and all three copies of the `*flake.nix` glob never see it. This
     check also covers the positive half the collapse rests on: each of those
     files parses, and each is a value a module list can take.
 19. the docs role half-wired, the same four ways (16) catches for cicd: a task
     file not in `operations`, an `operations` entry with no task file, no
     entry point in argument_specs.yml, or nothing in docs.yml entering the
     role at it. The `never` tag rule is FLIPPED here rather than dropped.
     `tree` writes nothing, so its play must NOT be tagged `never`. A
     read-only operation kept out of the default run is a command no operator
     reaches unless they already know its tag.

Usage: check_graph.py <repo-root>   (exit 1 and a list on failure)
"""
import json, os, re, shutil, subprocess, sys, glob

try:
    import yaml
except ModuleNotFoundError:
    sys.exit("check_graph: this needs PyYAML to read role metadata.\n"
             "            Run it from the flake's dev shell: nix develop -c fleet-check\n"
             "            (the shell pins python3.withPackages [pyyaml]).")

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")

# The flake does not sit at the repo root. It lives in
# ansible/roles/fleet/files/, inside the role that deploys it. `root` stays the
# repo root, because this checker's whole job is to see both sides of the
# Ansible/Nix boundary at once, and the flake sits below one of them.
#
# We find the path here instead of hard-coding it. After the flake moved, the
# path was written out in six files, and a stale copy does not fail. It
# evaluates a different tree, or no tree, and says nothing. The location is
# still a fact about the repo, and the rule for picking it is in
# discover_flake_subdir() below. The inventory still declares it, because
# Ansible needs it as data, and check (12) makes sure the two agree.
def discover_flake_subdir():
    out = subprocess.run(
        ["git", "-C", root, "ls-files", "--", "*flake.nix", ":!:lab/*"],
        capture_output=True, text=True)
    found = [l for l in out.stdout.split("\n") if l.strip()]
    if not found:
        return None          # not a git tree, or nothing staged yet
    # The fleet's flake is the one that holds all the others. Each of the seven
    # features is its own flake inside it, under features/. So of the eight
    # tracked flake.nix files outside lab/, exactly one is not inside another.
    # (lab/ has a test flake of its own in lab/b8, which is why the pathspec
    # above leaves lab/ out.) Two unrelated flakes side by side would be real
    # confusion, and we still exit there, because then no single directory
    # holds the rest.
    #
    # The count describes this tree, not the rule. Check (15) makes sure the
    # bash copy of this rule still agrees, and check (18) makes sure a
    # collapsed system or role file did not keep a flake output set that the
    # `*flake.nix` glob above cannot see.
    dirs = sorted(os.path.dirname(f) for f in found)
    roots = [d for d in dirs
             if not any(d != o and (d + "/").startswith(o + "/") for o in dirs)]
    if len(roots) == 1:
        return roots[0]
    sys.exit("check_graph: %d tracked top-level flake.nix outside lab/, so which one "
             "is the fleet's is ambiguous:\n  %s" % (len(roots), "\n  ".join(roots)))


FLAKE_SUBDIR = discover_flake_subdir() or "ansible/roles/fleet/files"

def nix_export():
    """The Nix side of the graph, read from Nix itself.

    `dir=` with no `?submodules=1`. This call carried that parameter for as
    long as pkg/ held the deadlock-mod-manager checkout as a git submodule,
    because Nix leaves a submodule out of a git flake's source without it, and
    evaluation died on a missing package.nix. The submodule is gone and so is
    the parameter.

    `--json` does more than serialise. composed.nix's `export` forces each
    collapsed unit with `lib.seq (import ./systems/<name>.nix)`, and that
    signal only shows up once something FORCES the attrset. Measured: `nix
    eval --expr '{a = builtins.seq (throw "BROKEN") {};}'` prints `{ a =
    «error: BROKEN»; }` and exits 0, while the same expression with `--json`
    exits 1. So a bare `nix eval <flake>#fleetExport` typed by hand reports a
    broken unit as an inline `«error: ...»` and SUCCEEDS. Only two callers read
    this export, this one and ansible/roles/fleet/tasks/check.yml, and both
    pass --json. Check (18) below covers the same files a second way, by
    importing each one with nix-instantiate.
    """
    # `dir=` is what makes this a subdirectory flake. Without it, Nix looks for
    # a flake.nix at the repo root, finds none, and reports the repo as "not
    # part of a flake". That message reads like a broken checkout when the real
    # cause is one missing parameter.
    ref = f"git+file://{root}?dir={FLAKE_SUBDIR}#fleetExport"
    out = subprocess.run(["nix", "eval", "--json", ref], capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit("check_graph: the fleet does not evaluate:\n" + out.stderr.strip()[-1200:])
    return json.loads(out.stdout)

def load(p):
    with open(p) as f:
        return yaml.safe_load(f) or {}

fleet = nix_export()
errors = []

# ── roles ────────────────────────────────────────────────────────────────────
# Tier declarations live in meta/nix.yml, not meta/main.yml. Ansible checks
# main.yml against a closed schema and refuses a role with an unknown top-level
# key:
#   ERROR! Unexpected key in role meta: nix
# So a custom block there breaks `ansible-playbook` outright, even
# --syntax-check. Dependencies still come from main.yml, which is where Ansible
# reads them.
roles = {}
for meta in sorted(glob.glob(os.path.join(root, "ansible/roles/*/meta/main.yml"))):
    name = meta.split(os.sep)[-3]
    m = load(meta)
    nixfile = os.path.join(os.path.dirname(meta), "nix.yml")
    if not os.path.exists(nixfile):
        errors.append(f"role {name}: no meta/nix.yml declaring its tier")
        continue
    nix = load(nixfile)
    if "tier" not in nix:
        errors.append(f"role {name}: meta/nix.yml has no tier")
        continue
    roles[name] = {
        "tier": nix["tier"],
        "composes": bool(nix.get("composes", False)),
        "deps": [d if isinstance(d, str) else d.get("role") for d in (m.get("dependencies") or [])],
    }

for name, r in roles.items():
    # (3) the `composes:` line has to match the files, both ways.
    #
    # Why this changed. It used to be a flat ban: an orchestration role must
    # not compose config, so `composes: false`, because composition belonged in
    # fleet/. That decision has since been reversed. Ansible is the stack that
    # composes now, and the fleet role writes the deployed flake root from
    # ansible/roles/fleet/templates/flake.nix.j2 before the gate stages the
    # tree. A ban would now fail the correct architecture.
    #
    # Deleting the check would have been worse. Nothing else reads `composes:`,
    # so it would turn into free text, and a declaration nothing checks is the
    # quiet drift this file exists to stop. What is left is the part with
    # teeth: the metadata and the files agree. `composes: true` with nothing
    # that composes is a wish. `composes: false` next to a template that writes
    # .nix is a false claim about where composition happens.
    role_templates = sorted(glob.glob(
        os.path.join(root, "ansible/roles", name, "templates", "**", "*.j2"),
        recursive=True))
    nix_templates = [t for t in role_templates if t.endswith(".nix.j2")]
    if r["composes"] and not role_templates:
        errors.append(f"role {name}: meta/nix.yml declares `composes: true` but "
                      f"ansible/roles/{name}/templates/ holds no .j2, so nothing in the role "
                      "composes anything -- render the configuration from a template or set "
                      "`composes: false`")
    for t in nix_templates:
        if not r["composes"]:
            errors.append(f"role {name}: meta/nix.yml declares `composes: false` but "
                          f"{os.path.relpath(t, root)} renders a .nix into the flake, so the "
                          "role composes configuration and the declaration is false -- set "
                          "`composes: true`")
    for dep in r["deps"]:
        if dep not in roles:
            errors.append(f"role {name}: depends on unknown role {dep}")

# What used to live here: check (2)'s flipped-tier-dependency test, a
# TIER_ORDER map, a tier_num() that took ints or strings, and a comparison that
# refused a downward edge.
#
# It could not fire, and the reason it still cannot has changed. The reason
# first written here was "check (6) asserts there is EXACTLY ONE role". The
# tree has proved that wrong. There are three roles at two tiers now: `fleet`
# at orchestration, `cicd` and `docs` at tooling. And (6) is a closed map now,
# not a count. The one-role argument is simply false, so it is corrected here
# rather than left to read as if it still described the tree.
#
# What holds instead is that the dependency graph is empty. All three roles
# declare `dependencies: []`, each on purpose, and each says so in its own
# meta/main.yml. An edge would pull the other role's tasks into this role's run
# under this role's tag rules, which for cicd or docs means a second path to a
# switch. With no edge anywhere, a tier comparison has nothing to compare, and
# the `dep not in roles` loop above is still all that can fire. The general
# version came from the lab, where architectures have numbered tiers 1..5 and
# several roles with real edges between them.
#
# So a third role does not change the call, and the condition for bringing this
# back is now sharper than "a second role": the day any role declares a real
# dependency, restore it. An edge from tier 1 to tier 5 is the hierarchy turned
# upside down, and nothing else looks for one.

# ── the fleet role, the endpoint for every operation that touches a host ────
# The fleet is one role with one entry point per operation. That has not
# changed, and (6) below says why. It is no longer the only role with a
# playbook that reaches it: cicd and docs act on this checkout, and (16) and
# (19) check them. Everything below belongs to the fleet. It exists because the
# ten-method comparison measured each of these mistakes silent: the command
# ran, exited 0, and did nothing.
ROLE = "fleet"
role_dir = os.path.join(root, "ansible/roles", ROLE)

# (6) the roles on disk are exactly the ones a playbook can reach.
#
# Why this changed. It used to say "expected exactly one endpoint role
# 'fleet'", and what it protected still holds: the fleet's five operations are
# entry points of one role, not five roles. That was measured, and splitting
# them scored worst of the ten designs. But the single-role form also banned,
# by accident, a role for anything that is not the fleet. `cicd` is exactly
# that: two commands that act on this checkout and reach no host. They used to
# be loose scripts in a top-level scripts/ directory, with no metadata, no
# argument specs, and nothing checking that a playbook could reach them.
#
# So the rule is a closed map now, not a count. A role is listed here or it is
# an error, and each listed role is checked against its own playbook below.
# `docs` is the third, for the same reason as `cicd`: one operation that reads
# this checkout and reaches no host. It showed up by failing this assertion,
# which is the map doing its job, not getting in the way. A fourth role with no
# entry here still fails, and that is worth keeping. Do not get around it with
# a glob over ansible/roles/*. The fleet's operations must not quietly become
# roles of their own, and they cannot, because `fleet` is the only name mapped
# to ansible/playbook.yml.
ENDPOINT_PLAYBOOKS = {
    "fleet": "ansible/playbook.yml",
    "cicd": "ansible/cicd.yml",
    "docs": "ansible/docs.yml",
}

if set(roles) != set(ENDPOINT_PLAYBOOKS):
    errors.append(f"ansible/roles: expected exactly [{', '.join(sorted(ENDPOINT_PLAYBOOKS))}], "
                  f"found [{', '.join(sorted(roles)) or 'none'}]; a role needs an entry in "
                  "check_graph.py's ENDPOINT_PLAYBOOKS and a playbook that reaches it, and "
                  "the fleet's operations are entry points of one role, not roles of their "
                  "own")

if os.path.isdir(role_dir):
    tasks_dir = os.path.join(role_dir, "tasks")
    ops_on_disk = {os.path.basename(f)[:-4]
                   for f in glob.glob(os.path.join(tasks_dir, "*.yml"))
                   if os.path.basename(f) != "main.yml"}

    declared = set(load(os.path.join(role_dir, "meta/nix.yml")).get("operations") or [])
    for o in sorted(ops_on_disk - declared):
        errors.append(f"operation '{o}': roles/{ROLE}/tasks/{o}.yml exists but "
                      "meta/nix.yml does not list it in `operations`")
    for o in sorted(declared - ops_on_disk):
        errors.append(f"operation '{o}': meta/nix.yml lists it but "
                      f"roles/{ROLE}/tasks/{o}.yml does not exist")

    # argument_specs: one entry point per operation, and every option has a
    # description.
    spec_path = os.path.join(role_dir, "meta/argument_specs.yml")
    if not os.path.exists(spec_path):
        errors.append(f"role {ROLE}: no meta/argument_specs.yml, so no operation declares "
                      "its arguments and `ansible-doc -t role fleet` has nothing to print")
        specs = {}
    else:
        specs = load(spec_path).get("argument_specs") or {}
    required_args = {}
    for ep, body in specs.items():
        opts = (body or {}).get("options") or {}
        required_args[ep] = {k for k, v in opts.items() if (v or {}).get("required")}
        for oname, odef in opts.items():
            if not (odef or {}).get("description"):
                errors.append(f"argument_specs: entry point '{ep}' option '{oname}' has no "
                              "`description`; ansible-doc then refuses the whole file -- "
                              "the spec still validates, and the operations stop being "
                              "discoverable, which is the silent half of the failure")
    for o in sorted(ops_on_disk - set(specs)):
        errors.append(f"operation '{o}': no entry point in meta/argument_specs.yml, so its "
                      "arguments are neither validated nor documented")
    for ep in sorted(set(specs) - ops_on_disk - {"main"}):
        errors.append(f"argument_specs: entry point '{ep}' matches no "
                      f"roles/{ROLE}/tasks/{ep}.yml")

    # ── the playbook, as the thing that reaches the entry points ───────────
    play_path = os.path.join(root, ENDPOINT_PLAYBOOKS[ROLE])
    plays = load(play_path) or []
    reached = set()
    gate_play_tagged_always = False
    install_play_tagged_never = False
    gate_play_hosts = None

    for play in plays:
        ptags = set(play.get("tags") or [])
        for task in (play.get("tasks") or []):
            for key in ("include_role", "import_role",
                        "ansible.builtin.include_role", "ansible.builtin.import_role"):
                if key not in task:
                    continue
                spec = task[key] or {}
                if spec.get("name") != ROLE:
                    continue
                ep = spec.get("tasks_from", "main")
                reached.add(ep)
                label = task.get("name", ep)
                static = key.endswith("import_role")

                if ep not in ops_on_disk and ep != "main":
                    errors.append(f"playbook.yml task '{label}': tasks_from '{ep}' has no "
                                  f"roles/{ROLE}/tasks/{ep}.yml")

                apply_tags = set(((spec.get("apply") or {}).get("tags")) or [])
                ttags = set(task.get("tags") or []) | ptags
                if static:
                    # A static import does pass its tags down. It also pushes
                    # this entry point's argument checking into every run.
                    if required_args.get(ep):
                        errors.append(
                            f"playbook.yml task '{label}': import_role for entry point "
                            f"'{ep}', which has required argument(s) "
                            f"{', '.join(sorted(required_args[ep]))}. A static import makes "
                            "Ansible validate them on EVERY run, so one operation's required "
                            "argument becomes required fleet-wide. Use include_role with an "
                            "`apply:` block.")
                elif not apply_tags:
                    errors.append(
                        f"playbook.yml task '{label}': include_role for '{ep}' with no "
                        "`apply:` block. Tags are not inherited by the tasks a dynamic "
                        "include includes, so selecting this operation by tag runs the "
                        "include and skips its body -- it does nothing and exits 0.")
                elif ttags and not (ttags & {"always"}) and not ttags.issubset(apply_tags | {"never"}):
                    errors.append(
                        f"playbook.yml task '{label}': selected by tag(s) "
                        f"{', '.join(sorted(ttags))} but its apply: block only carries "
                        f"{', '.join(sorted(apply_tags))}, so a tag that reaches the include "
                        "does not reach the operation.")

                if ep == "check" and "always" in ptags:
                    gate_play_tagged_always = True
                if ep == "check":
                    gate_play_hosts = str(play.get("hosts") or "")
                if ep == "install" and "never" in ptags:
                    install_play_tagged_never = True

    for o in sorted(ops_on_disk - reached):
        errors.append(f"operation '{o}': nothing in playbook.yml enters the role at it, so "
                      "`fleet " + o + "` would offer an operation that runs nothing")
    if "check" in ops_on_disk and not gate_play_tagged_always:
        errors.append("playbook.yml: the play that runs the `check` operation is not tagged "
                      "`always`, so a single-operation run (fleet switch) would touch hosts "
                      "with no gate in front of it")
    if "install" in ops_on_disk and not install_play_tagged_never:
        errors.append("playbook.yml: the play that runs the `install` operation is not tagged "
                      "`never`, so the operation that wipes a disk is in the default run")

    # (11) the gate play is its own play with its own host pattern, so every
    # --limit the CLI builds has to keep that pattern in range. `tags: always`
    # does not save it. Tags pick which tasks run. --limit picks which hosts a
    # play gets. A play with no hosts runs no tasks, whatever its tags say.
    # Measured, with `fleet switch nixos`:
    #
    #   PLAY [Gate the fleet before touching any host] ****
    #   skipping: no hosts matched
    #
    # Then the switch ran, ungated, exit 0. That is the same "looks like it
    # worked" failure as the bare include in (7), reached a different way.
    cli_path = os.path.join(root, "ansible/bin/fleet")
    if gate_play_hosts and os.path.exists(cli_path):
        with open(cli_path) as f:
            cli = f.read()
        limits = re.findall(r'--limit\s+"([^"]*)"', cli)
        if not limits:
            errors.append("ansible/bin/fleet: builds no --limit, so naming a host does "
                          "nothing and every operation addresses the whole fleet")
        for pat in limits:
            if gate_play_hosts not in pat.split(":"):
                errors.append(
                    f"ansible/bin/fleet: --limit \"{pat}\" does not include "
                    f"'{gate_play_hosts}', the gate play's host pattern, so naming a host "
                    "would leave the gate with no hosts matched and run the operation "
                    "ungated")

# ── (16) the cicd role, wired the same way and checked the same way ─────────
# The fleet role gets checks (6)-(11) because every one of those mistakes was
# measured silent: the command ran, exited 0, and did nothing. None of that is
# special to the fleet. It is special to "an operation picked by tag, through a
# dynamic include". So cicd gets the same four-way agreement: operations listed
# in meta/nix.yml, task files on disk, entry points in meta/argument_specs.yml,
# and a tasks_from: in its own playbook.
#
# This is not folded into the block above, on purpose. That block also checks
# things only the fleet has: the gate play tagged `always`, the install play
# tagged `never`, and the CLI's --limit keeping the gate play's host pattern in
# range. Making it general would mean making each of those depend on the role
# name, which reads as one check full of holes instead of two checks about two
# different things.
CICD = "cicd"
cicd_dir = os.path.join(root, "ansible/roles", CICD)
if os.path.isdir(cicd_dir):
    cicd_ops_on_disk = {os.path.basename(f)[:-4]
                        for f in glob.glob(os.path.join(cicd_dir, "tasks", "*.yml"))
                        if os.path.basename(f) != "main.yml"}
    cicd_declared = set(load(os.path.join(cicd_dir, "meta/nix.yml")).get("operations") or [])
    for o in sorted(cicd_ops_on_disk - cicd_declared):
        errors.append(f"cicd operation '{o}': roles/{CICD}/tasks/{o}.yml exists but "
                      "meta/nix.yml does not list it in `operations`")
    for o in sorted(cicd_declared - cicd_ops_on_disk):
        errors.append(f"cicd operation '{o}': meta/nix.yml lists it but "
                      f"roles/{CICD}/tasks/{o}.yml does not exist")

    cicd_spec_path = os.path.join(cicd_dir, "meta/argument_specs.yml")
    if not os.path.exists(cicd_spec_path):
        errors.append(f"role {CICD}: no meta/argument_specs.yml, so neither operation "
                      "declares its arguments and `ansible-doc -t role cicd` has nothing "
                      "to print")
        cicd_specs = {}
    else:
        cicd_specs = load(cicd_spec_path).get("argument_specs") or {}
    for ep, body in cicd_specs.items():
        for oname, odef in ((body or {}).get("options") or {}).items():
            if not (odef or {}).get("description"):
                errors.append(f"cicd argument_specs: entry point '{ep}' option '{oname}' "
                              "has no `description`; ansible-doc then refuses the whole "
                              "file, and the operations stop being discoverable")
    for o in sorted(cicd_ops_on_disk - set(cicd_specs)):
        errors.append(f"cicd operation '{o}': no entry point in meta/argument_specs.yml, "
                      "so its arguments are neither validated nor documented")
    for ep in sorted(set(cicd_specs) - cicd_ops_on_disk - {"main"}):
        errors.append(f"cicd argument_specs: entry point '{ep}' matches no "
                      f"roles/{CICD}/tasks/{ep}.yml")

    cicd_play_path = os.path.join(root, ENDPOINT_PLAYBOOKS[CICD])
    if not os.path.exists(cicd_play_path):
        errors.append(f"{ENDPOINT_PLAYBOOKS[CICD]}: missing, so nothing reaches the "
                      f"{CICD} role and both operations are unreachable except by running "
                      "the scripts directly")
    else:
        cicd_reached = set()
        for play in (load(cicd_play_path) or []):
            ptags = set(play.get("tags") or [])
            for task in (play.get("tasks") or []):
                for key in ("include_role", "import_role",
                            "ansible.builtin.include_role", "ansible.builtin.import_role"):
                    if key not in task:
                        continue
                    spec = task[key] or {}
                    if spec.get("name") != CICD:
                        continue
                    ep = spec.get("tasks_from", "main")
                    cicd_reached.add(ep)
                    label = task.get("name", ep)
                    if ep not in cicd_ops_on_disk and ep != "main":
                        errors.append(f"cicd.yml task '{label}': tasks_from '{ep}' has no "
                                      f"roles/{CICD}/tasks/{ep}.yml")
                    # The same three tag traps as the fleet playbook, for the
                    # same reasons.
                    apply_tags = set(((spec.get("apply") or {}).get("tags")) or [])
                    ttags = set(task.get("tags") or []) | ptags
                    if key.endswith("import_role"):
                        errors.append(
                            f"cicd.yml task '{label}': import_role injects every imported "
                            "entry point's argument validation into every run. Use "
                            "include_role with an `apply:` block.")
                    elif not apply_tags:
                        errors.append(
                            f"cicd.yml task '{label}': include_role for '{ep}' with no "
                            "`apply:` block. Tags are not inherited by the tasks a dynamic "
                            "include includes, so selecting this operation by tag runs the "
                            "include and skips its body -- it does nothing and exits 0.")
                    elif ttags and not (ttags & {"always"}) and not ttags.issubset(apply_tags | {"never"}):
                        errors.append(
                            f"cicd.yml task '{label}': selected by tag(s) "
                            f"{', '.join(sorted(ttags))} but its apply: block only carries "
                            f"{', '.join(sorted(apply_tags))}, so a tag that reaches the "
                            "include does not reach the operation.")
        for o in sorted(cicd_ops_on_disk - cicd_reached):
            errors.append(f"cicd operation '{o}': nothing in cicd.yml enters the role at "
                          "it, so the operation runs nothing")
        # `deploy` switches a live machine, so it gets the same rule as the
        # fleet's `install`.
        if "deploy" in cicd_ops_on_disk:
            deploy_never = any(
                "never" in set(play.get("tags") or [])
                and any((t.get(k) or {}).get("tasks_from") == "deploy"
                        for t in (play.get("tasks") or [])
                        for k in ("include_role", "ansible.builtin.include_role")
                        if k in t)
                for play in (load(cicd_play_path) or []))
            if not deploy_never:
                errors.append("cicd.yml: the play that runs the `deploy` operation is not "
                              "tagged `never`, so the operation that switches this machine "
                              "is in the default run")

# ── (19) the docs role, four-way, with the `never` rule flipped ────────────
# A third role, and the same quiet-failure family as (6)-(10) and (16): an
# operation picked by tag, through a dynamic include. So `docs` gets the same
# four-way agreement (operations listed in meta/nix.yml, task files on disk,
# entry points in meta/argument_specs.yml, and a tasks_from: in its own
# playbook) and the same three tag traps. Those traps were measured on the
# other two roles and belong to neither:
#   - a bare dynamic include does not pass its tags to the tasks it includes,
#     so `--tags tree` would run the include and skip its body: one operation
#     asked for, nothing run, no message, exit 0
#   - `import_role` fixes that but pushes every imported entry point's
#     argument checking into every run
#   - a tag that reaches the include but is missing from its `apply:` block
#     reaches the include and not the operation
#
# Every option needs a description, the same rule the other two roles carry,
# for the same measured reason. Without a `description`, `ansible-doc -t role
# docs` refuses the whole file:
#   All (sub-)options and return values must have a 'description' field
# The short form still works at run time, so the operation stays runnable and
# stops being findable. That second half is the silent one.
#
# There is one deliberate difference from (16), written down here rather than
# left as a gap a later reader would have to guess about. (16) asserts the play
# that runs `deploy` is tagged `never`, because that operation switches a live
# machine. That is the same rule as ansible/playbook.yml's `install`, which
# wipes a disk: a cost you cannot take back must not sit in the default run.
# `tree` writes nothing. It prints the tracked tree to stdout. So the matching
# assertion is the opposite one, and it is an assertion, not a gap. `never` on
# a read-only operation drops it out of the default run and leaves a command
# only an operator who already knows its tag can reach, which is the exact
# findability this role exists to give. The decision is written as a check for
# the same reason every other decision in this file is. An absence records
# nothing, and the next person to add a tag cannot tell a judgement from an
# oversight.
#
# This is its own block, not a general version of (16), and the reason is
# stronger than "the assertions differ", though they do. The `always` gate play
# and the --limit check belong to fleet, `never` belongs to cicd's deploy, and
# not-`never` belongs here. Each is a named thing, not a branch on a role name.
#
# A shared helper was measured, because that idea keeps coming back. Keeping
# every existing error string byte for byte would need the strings as
# parameters, not just the assertions. The three roles' texts are hand-tuned
# and differ word by word: "no operation" / "neither operation" / "the
# operation" for a missing argument_specs.yml, "both operations" / "its
# operation" for a missing playbook. And fleet's import_role rule fires only
# for an entry point with a required argument, while the other two fire every
# time. The helper came out as one loop plus a six-entry message table per
# role: fewer lines of control flow, more lines of text that can drift, and a
# fourth place in this file that knows a role's shape.
#
# So: three checks about three subjects. The repeated code is the cheaper half
# of that trade, and it leaves (6)-(11)'s and (16)'s messages alone. If a
# fourth role lands, look at this again, but start by making the three message
# sets agree. That is the real cost, not the loop.
DOCS = "docs"
docs_dir = os.path.join(root, "ansible/roles", DOCS)
if os.path.isdir(docs_dir):
    docs_ops_on_disk = {os.path.basename(f)[:-4]
                        for f in glob.glob(os.path.join(docs_dir, "tasks", "*.yml"))
                        if os.path.basename(f) != "main.yml"}
    docs_declared = set(load(os.path.join(docs_dir, "meta/nix.yml")).get("operations") or [])
    for o in sorted(docs_ops_on_disk - docs_declared):
        errors.append(f"docs operation '{o}': roles/{DOCS}/tasks/{o}.yml exists but "
                      "meta/nix.yml does not list it in `operations`")
    for o in sorted(docs_declared - docs_ops_on_disk):
        errors.append(f"docs operation '{o}': meta/nix.yml lists it but "
                      f"roles/{DOCS}/tasks/{o}.yml does not exist")

    docs_spec_path = os.path.join(docs_dir, "meta/argument_specs.yml")
    if not os.path.exists(docs_spec_path):
        errors.append(f"role {DOCS}: no meta/argument_specs.yml, so no operation declares "
                      "its arguments and `ansible-doc -t role docs` has nothing to print")
        docs_specs = {}
    else:
        docs_specs = load(docs_spec_path).get("argument_specs") or {}
    for ep, body in docs_specs.items():
        for oname, odef in ((body or {}).get("options") or {}).items():
            if not (odef or {}).get("description"):
                errors.append(f"docs argument_specs: entry point '{ep}' option '{oname}' "
                              "has no `description`; ansible-doc then refuses the whole "
                              "file, and the operations stop being discoverable")
    for o in sorted(docs_ops_on_disk - set(docs_specs)):
        errors.append(f"docs operation '{o}': no entry point in meta/argument_specs.yml, "
                      "so its arguments are neither validated nor documented")
    for ep in sorted(set(docs_specs) - docs_ops_on_disk - {"main"}):
        errors.append(f"docs argument_specs: entry point '{ep}' matches no "
                      f"roles/{DOCS}/tasks/{ep}.yml")

    docs_play_path = os.path.join(root, ENDPOINT_PLAYBOOKS[DOCS])
    if not os.path.exists(docs_play_path):
        errors.append(f"{ENDPOINT_PLAYBOOKS[DOCS]}: missing, so nothing reaches the "
                      f"{DOCS} role and its operation is unreachable except by running "
                      "the script directly")
    else:
        docs_reached = set()
        for play in (load(docs_play_path) or []):
            ptags = set(play.get("tags") or [])
            for task in (play.get("tasks") or []):
                for key in ("include_role", "import_role",
                            "ansible.builtin.include_role", "ansible.builtin.import_role"):
                    if key not in task:
                        continue
                    spec = task[key] or {}
                    if spec.get("name") != DOCS:
                        continue
                    ep = spec.get("tasks_from", "main")
                    docs_reached.add(ep)
                    label = task.get("name", ep)
                    if ep not in docs_ops_on_disk and ep != "main":
                        errors.append(f"docs.yml task '{label}': tasks_from '{ep}' has no "
                                      f"roles/{DOCS}/tasks/{ep}.yml")
                    # The same three tag traps as the other two playbooks, for
                    # the same reasons. See the header above.
                    apply_tags = set(((spec.get("apply") or {}).get("tags")) or [])
                    ttags = set(task.get("tags") or []) | ptags
                    if key.endswith("import_role"):
                        errors.append(
                            f"docs.yml task '{label}': import_role injects every imported "
                            "entry point's argument validation into every run. Use "
                            "include_role with an `apply:` block.")
                    elif not apply_tags:
                        errors.append(
                            f"docs.yml task '{label}': include_role for '{ep}' with no "
                            "`apply:` block. Tags are not inherited by the tasks a dynamic "
                            "include includes, so selecting this operation by tag runs the "
                            "include and skips its body -- it does nothing and exits 0.")
                    # No `| {"never"}` escape here, unlike the other two
                    # copies. `never` is a bug in this role, and it is
                    # reported below.
                    elif ttags and not (ttags & {"always"}) and not ttags.issubset(apply_tags):
                        errors.append(
                            f"docs.yml task '{label}': selected by tag(s) "
                            f"{', '.join(sorted(ttags))} but its apply: block only carries "
                            f"{', '.join(sorted(apply_tags))}, so a tag that reaches the "
                            "include does not reach the operation.")

                    # The FLIPPED assertion. (16) demands `never` on cicd's
                    # deploy play. This role writes nothing, so `never` here
                    # would be the bug.
                    if "never" in ptags:
                        errors.append(
                            f"docs.yml: the play that runs the `{ep}` operation is tagged "
                            "`never`, but the operation writes nothing -- it prints the "
                            "tree to stdout. `never` is for a cost that cannot be taken "
                            "back (cicd's deploy switches this machine, playbook.yml's "
                            "install wipes a disk); on a read-only operation it only drops "
                            "it out of the default run, leaving a command reachable solely "
                            "by an operator who already knows its tag.")
        for o in sorted(docs_ops_on_disk - docs_reached):
            errors.append(f"docs operation '{o}': nothing in docs.yml enters the role at "
                          "it, so the operation runs nothing")

# ── (13) cross-references in the flake's own comments ───────────────────────
#
# This tree explains itself in prose, and the prose names files by relative
# path. That can be checked, so it is checked. The move into the role changed
# the depth of every outward reference at once and broke thirteen of them, and
# no build could notice.
#
# Only the fleet's own files are in scope. pkg/deadlock-mod-manager is a copy
# of an upstream checkout, and lab/ is a frozen record of the measurements.
# Neither is ours to keep in step.
#
# PROSE_PATHS is the allowlist, and it is tiny on purpose. Each entry is a
# string that looks like a path and is not one. A reference that is simply
# *wrong* does not belong here.
PROSE_PATHS = {
    # An example argument to steam-run, not a file in this repo.
    "./some-prebuilt-binary",
    # Past tense: this file used to be at that path, which is why it is not
    # there now. It lives at systems/hardware-nixos.nix today, one level up
    # from the systems/hardware-nixos/ directory it used to be a flake in. So
    # the reference is written for that depth: ../system/hardware.nix, not
    # ../../system/hardware.nix. It is an exact string on purpose. A prefix or
    # a glob here would let through a reference that is simply wrong.
    "../system/hardware.nix",
}

REF = re.compile(r"(?<![\w./])(\.{1,2}(?:/[\w.@*-]+)+)")

# Every hand-written .nix under the flake, found rather than listed. The glob
# list this replaced named `system/`, `users/` and `pkg/` one at a time, and
# the split into systems/, features/ and roles/ would have quietly dropped
# three whole trees out of coverage. That is the exact kind of failure (13)
# exists to catch.
#
# There is no filter on this glob any more. It used to skip
# pkg/deadlock-mod-manager, a vendored copy of an upstream checkout that was
# not ours to keep in step. That submodule is gone, and lab/ is outside
# FLAKE_SUBDIR already, so everything this finds is ours.
flake_authored = glob.glob(
    os.path.join(root, FLAKE_SUBDIR, "**", "*.nix"), recursive=True)

# The flake root is not hand-written in place any more. It is rendered from
# ansible/roles/fleet/templates/flake.nix.j2, which sits outside FLAKE_SUBDIR,
# so the glob above would simply stop seeing it. That template is long, and
# most of it is measured reasoning that names other files by relative path. So
# dropping it would quietly drop every one of those cross-references out of
# coverage, which is the exact kind of failure (13) exists to catch.
#
# Here is the detail that makes this correct. A reference inside a template is
# written relative to where the template renders, not to where the template
# lives. `./composed.nix` in flake.nix.j2 means FLAKE_SUBDIR/composed.nix, and
# `../../../inventory/hosts.yml` is three levels up from FLAKE_SUBDIR, not from
# templates/. So these files resolve against where they render. The Jinja in
# them (`{{ u.input }}`, `{% for %}`) is not a path, and REF does not match it,
# because REF needs a leading ./ or ../ run.
flake_templates = sorted(
    f for f in glob.glob(os.path.join(root, "ansible/roles/*/templates/**/*.j2"),
                         recursive=True)
    if f.endswith(".nix.j2"))

# The fleet's own definition files, which are YAML now. (13) used to read only
# .nix and .nix.j2, which covered all the hand-written data back when that data
# was Nix. The move put it in these files instead: what a capability is, what a
# unit adds, what a host is. The prose moved with it, 37 relative-path
# references, every one resolving, none of them checked. How much you can trust
# a reference cannot depend on what language its file happens to be in, so the
# same property is checked in the same place.
#
# References here resolve against the file's own directory, unlike the
# templates above. Nothing renders these. They are read where they sit.
#
# Not every YAML in the repo. These four are the fleet's definition files. Role
# tasks, meta/main.yml and ansible.cfg belong to Ansible, and they name paths
# through Ansible's variables, not relatively.
fleet_yaml = sorted(set(
    glob.glob(os.path.join(root, "ansible/inventory/group_vars/*.yml"))
    + glob.glob(os.path.join(root, "ansible/inventory/host_vars/*.yml"))
    + glob.glob(os.path.join(root, "ansible/roles/fleet/meta/*.yml"))
    + [os.path.join(root, "ansible/inventory/hosts.yml")]))

# hosts.yml resolves against two directories, and both are right.
#
# Its prose points at the repo the way every other Ansible file does, from its
# own directory. Its `fleet_units` entries do not. `path: ./features/dev` is a
# flakeref, copied word for word into the root flake's inputs by
# ansible/roles/fleet/templates/flake.nix.j2, so it is relative to the flake
# root. That is the same rule, for the same reason, as the template references
# above. Checking from one directory only would report every live flake input
# as a broken link, and teach the next reader to stop trusting this check.
#
# The list is just the features now. Systems and roles used to be units with
# inputs of their own here too. Then each collapsed to a plain
# <kind>/<name>.nix that the generated composer imports by path, which is not a
# flakeref and is not rendered into inputs at all. The rule this base exists
# for has not changed for the features that remain.
YAML_EXTRA_BASES = {
    "ansible/inventory/hosts.yml": [os.path.join(root, FLAKE_SUBDIR)],
}

# Per-file partners to PROSE_PATHS, for the YAML brought into scope above.
# These are kept per file instead of added to PROSE_PATHS because each one says
# something about one file's history. A global allowlist entry would let the
# same string through everywhere, including in the .nix files, where it would
# be a real bug.
#
# The first two are the same case PROSE_PATHS already has: past tense, "the
# Ansible-side home of what this file USED TO BE", which is why the file is not
# there.
#
# The last two are different. They are written down, not excused. They are
# present-tense claims that are false today. A host's data moved into
# ansible/inventory/host_vars/<name>.yml, so fleet/hosts/ does not exist and
# nothing "lives" there. The fix is one phrase in
# ansible/inventory/hosts.yml, a file this unit does not own. These two entries
# exist so that bringing the YAML into coverage did not have to wait for that
# fix, and deleting them is part of making it. The check will then pass on its
# own.
PROSE_PATHS_BY_FILE = {
    "ansible/inventory/group_vars/all.yml": {
        # Past tense: fleet-wide policy IS this file now.
        "../../roles/fleet/files/fleet/policy.nix",
    },
    "ansible/inventory/host_vars/nixos.yml": {
        # Past tense: host nixos IS this file now.
        "../../roles/fleet/files/fleet/hosts/nixos.nix",
    },
}

# (file, [the directories its relative references resolve FROM]).
ref_sources = [(f, [os.path.dirname(f)]) for f in sorted(set(flake_authored))]
ref_sources += [(f, [os.path.join(root, FLAKE_SUBDIR)]) for f in flake_templates]
ref_sources += [(f, [os.path.dirname(f)]
                 + YAML_EXTRA_BASES.get(os.path.relpath(f, root), []))
                for f in fleet_yaml if os.path.exists(f)]

for f, bases in ref_sources:
    rel = os.path.relpath(f, root)
    allowed = PROSE_PATHS | PROSE_PATHS_BY_FILE.get(rel, set())
    try:
        lines = open(f).readlines()
    except OSError:
        continue
    for n, line in enumerate(lines, 1):
        for m in REF.finditer(line):
            raw = m.group(1)
            # A period on the end is almost always the end of a sentence.
            cand = raw.rstrip(".")
            if raw in allowed or cand in allowed:
                continue
            if not cand or "*" in cand:
                continue
            if any(os.path.exists(os.path.normpath(os.path.join(d, cand)))
                   for d in bases):
                continue
            errors.append(f"{rel}:{n}: '{raw}' does not resolve (from "
                          + " or ".join(os.path.relpath(d, root) + "/"
                                        for d in bases) + ")")

# ── (14) markdown links in the README and the papers ───────────────────────
#
# The prose that explains this repo lives outside the flake, so (13) does not
# see it. It names files by relative path for the same reason the comments do.
# lab/ is left out. It is a frozen record, and its documents point at the
# architectures as they were.
#
# Anchors are stripped, not checked. Checking `#section-name` would mean
# copying a markdown renderer's slug rules, and a wrong anchor still lands the
# reader on the right document.
MD_LINK = re.compile(r"\]\(([^)\s]+)\)")

md_docs = [os.path.join(root, "README.md")]
md_docs += sorted(glob.glob(os.path.join(root, "docs/*.md")))
md_docs += sorted(glob.glob(os.path.join(root, FLAKE_SUBDIR, "*.md")))
md_docs += sorted(glob.glob(os.path.join(root, "ansible/roles/*/*.md")))

for f in md_docs:
    if not os.path.exists(f):
        continue
    d = os.path.dirname(f)
    rel = os.path.relpath(f, root)
    for n, line in enumerate(open(f).readlines(), 1):
        for m in MD_LINK.finditer(line):
            t = m.group(1)
            if t.startswith(("http://", "https://", "mailto:", "#")):
                continue
            t = t.split("#", 1)[0]               # drop the anchor
            if not t:
                continue
            if os.path.exists(os.path.normpath(os.path.join(d, t))):
                continue
            errors.append(f"{rel}:{n}: markdown link '{m.group(1)}' does not resolve "
                          f"(from {os.path.relpath(d, root)}/)")

# ── (18) a collapsed unit must not carry a flake output set ─────────────────
#
# A system and a role are one file each now, systems/<name>.nix and
# roles/<name>.nix. Each is a plain NixOS module that the generated composer
# (ansible/roles/fleet/files/composed.nix) imports by path. Only the features
# are still flakes, because the root flake's lock is the only thing that pins
# an input.
#
# What this protects, and it is not a style rule. The collapse is safe for an
# editor exactly because these files are plain modules. Both editors this fleet
# installs reach Nix through `nil`. features/nvf/home.nix turns on nvf's own
# nix language support, and features/dev/home.nix points VS Code's nix-ide at
# the same binary ("nix.serverPath" = "nil"). A language server roots itself on
# a directory that holds flake.nix or .git. The one directory holding both a
# flake.nix and the single flake.lock is the flake root. So a plain module
# under it is served exactly as it was when it had a subdirectory of its own.
#
# The shape that is not safe is a file that keeps the flake wrapper but loses
# the name. An output set in a file not called flake.nix is out of reach of
# every mechanism at once.
#   * `nix flake ...` has no way to name it. The flake machinery resolves a
#     directory and reads flake.nix out of it. There is no --file.
#   * it is not a flake root for the editor either, for the same reason. `nil`
#     roots on flake.nix or .git, so nothing the user types ever evaluates
#     those outputs.
#   * it is invisible to this repo's own flake discovery, in all three copies
#     of the rule (discover_flake_subdir() above,
#     ansible/roles/cicd/files/lib/flake.sh and install.sh), because each one
#     globs `*flake.nix`.
# None of that is an error. The outputs are just never found, which is the kind
# of failure this whole file exists to catch. So it is caught here.
#
# The match is anchored on position, not on the bare word, because these files
# are NixOS modules and `description =` belongs inside one: an option
# declaration, a systemd unit, an assertion message (measured:
# systems/desktop.nix has two at indent 4). A flake's output set is
# top-level, and alejandra writes a top-level attribute at indent 0 to 2, so
# the anchor is "at most two spaces in". Comment lines are skipped so that
# prose about the wrapper that was removed is not read as the wrapper itself.
# These files do carry that prose, correctly. The three fleet output names need
# no anchor, because they cannot show up in a module at any depth.
UNIT_FLAKE_ATTR = re.compile(r"^ {0,2}(description|outputs)\s*=")
UNIT_FLAKE_OUTPUT = re.compile(r"^\s*(fleetSystem|fleetFeature|fleetRole)\s*=")

# A .nix straight under systems/ or roles/ IS a unit. That is what the
# collapsed layout means. features/ is left out on purpose. A feature is still
# features/<name>/flake.nix, where an output set is the whole point.
collapsed_units = sorted(
    glob.glob(os.path.join(root, FLAKE_SUBDIR, "systems", "*.nix"))
    + glob.glob(os.path.join(root, FLAKE_SUBDIR, "roles", "*.nix")))

for f in collapsed_units:
    rel = os.path.relpath(f, root)
    kind = os.path.basename(os.path.dirname(f))
    name = os.path.basename(f)[:-len(".nix")]
    try:
        lines = open(f).readlines()
    except OSError:
        continue
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        m = UNIT_FLAKE_ATTR.match(line) or UNIT_FLAKE_OUTPUT.match(line)
        if not m:
            continue
        errors.append(
            f"{rel}:{n}: top-level `{m.group(1)}` makes this unit a flake output set, "
            "but the file is not NAMED flake.nix -- so the outputs are unreachable by "
            "everything at once: `nix flake` has no spelling for a flake that is not a "
            "directory's flake.nix, `nil` will not root an editor on it (it roots on "
            "flake.nix/.git), and all three copies of this repo's flake discovery -- "
            "check_graph.py, roles/cicd/files/lib/flake.sh, install.sh -- glob "
            "`*flake.nix` and never find it. Nothing errors; the outputs just never "
            "run. A collapsed unit is a PLAIN NixOS module: drop the wrapper, or put "
            f"the file back at {kind}/{name}/flake.nix and declare its input")
        break

# Now the positive half, which is what makes the collapse safe and not just
# tidy. Each of these files has to be a value a module list can take, because
# composed.nix hands it straight to `imports`. We prove that the cheap way, by
# importing the file and asking what it is. Importing a module evaluates the
# lambda, not the config, so this costs nothing and builds nothing.
# --readonly-mode tells Nix that too. A parse error fails the same call, which
# is the other half of "it still works as a file".
#
# composed.nix's `export.systems` wraps each of these in
# `lib.seq (import ./systems/<name>.nix)` for the same property, but a
# different caller reaches it. That one fires for anything that evaluates the
# flake. This one fires for anything that runs the gate. Neither covers the
# other. See ansible/compile_manifest.py's emit_export().
#
# A function or an attrset: `imports` takes both. Demanding a function for a
# system and an attrset for a role would describe today's six files, five
# lambdas and one `{}`, instead of the property. A module that takes no
# arguments and is written as a bare attrset is legal, and would be refused for
# no reason.
#
# nix-instantiate is not treated as optional tooling, for the same reason check
# (17) runs the compiler under sys.executable instead of a guessed `python3`.
# By this point the checker has already exited if `nix` could not evaluate the
# fleet, and nix-instantiate ships inside that same nix. If it is missing, the
# check says so loudly instead of skipping. A check that quietly does nothing
# is the drift this file exists to stop.
nix_instantiate = shutil.which("nix-instantiate")
if collapsed_units and not nix_instantiate:
    errors.append("nix-instantiate is not on PATH, so nothing checks that the "
                  "collapsed units under systems/ and roles/ still parse and are "
                  "values a module list can take -- run this from the flake's dev "
                  "shell: nix develop -c fleet-check")
elif collapsed_units:
    for f in collapsed_units:
        rel = os.path.relpath(f, root)
        probe = subprocess.run(
            [nix_instantiate, "--eval", "--readonly-mode", "-E",
             "let v = import \"%s\"; in if builtins.isFunction v then \"lambda\" "
             "else if builtins.isAttrs v then \"attrset\" else builtins.typeOf v"
             % os.path.abspath(f)],
            capture_output=True, text=True)
        if probe.returncode != 0:
            # We want the innermost `error:` line, not the end of the output.
            # Nix prints each message, then the bad source line and a caret, so
            # the last line is a piece of the file. The first `error:` is bare.
            # The line that says what is wrong is the last one with text on it
            # (measured: `error: syntax error, unexpected identifier, expecting
            # '.' or '='`).
            said = [l.strip() for l in probe.stderr.splitlines()
                    if l.strip().startswith("error:") and l.strip() != "error:"]
            errors.append(
                f"{rel}: does not parse or does not evaluate, so the composer cannot "
                "import it as a module: "
                + (said[-1] if said else (probe.stderr.strip()[-200:] or "(no output)")))
            continue
        shape = probe.stdout.strip().strip('"')
        if shape not in ("lambda", "attrset"):
            errors.append(
                f"{rel}: evaluates to a {shape}, which a module list cannot take -- a "
                "collapsed unit is a NixOS module, so it must be a function of its "
                "module arguments or an attrset of options, and composed.nix puts it "
                "straight into `imports`")

# ── inventory vs fleet ──────────────────────────────────────────────────────
inv = load(os.path.join(root, "ansible/inventory/hosts.yml"))

# (12) the inventory's flake_subdir is the one thing that still names where the
# flake is, and everything Ansible evaluates is built from it. If it disagrees
# with the flake on disk, the gate evaluates the wrong path. And `nix eval` of a
# path with no flake.nix reports the whole repo as "not part of a flake", which
# reads like a broken checkout when the cause is one stale string.
declared_subdir = ((inv.get("all", {}).get("vars") or {}).get("flake_subdir"))
if discover_flake_subdir() is not None:
    if not declared_subdir:
        errors.append("ansible/inventory/hosts.yml: no flake_subdir in all.vars, so "
                      "nothing says where the flake is")
    elif declared_subdir.strip("/") != FLAKE_SUBDIR:
        errors.append(
            f"ansible/inventory/hosts.yml: flake_subdir is '{declared_subdir}' but the "
            f"root flake Nix composes -- the one tracked flake.nix outside lab/ that "
            f"contains all the others -- is in '{FLAKE_SUBDIR}'")

# (15) the shell copy of the discovery rule has to agree with this one. The
# rule is written twice on purpose: here in python, and in shell in
# roles/cicd/files/lib/flake.sh. That role's deploy.sh and format.sh need to
# know where the flake is before any python this flake pins exists. Two
# versions of "where is the flake" is exactly the shape (12) catches one level
# out, so this one is checked instead of trusted: source the lib, ask it,
# compare.
#
# install.sh has its own inline copy of the same rule, and it is not checked,
# on purpose. That copy sits inside a script with side effects. It installs Nix
# and exec's into a dev shell, so it cannot be sourced. Cutting the function
# body back out with sed would be a fragile trap that breaks on the next edit
# to a script no check should be able to break. Leaving it out is a decision,
# not an oversight.
#
# This is skipped outside a git tree, like (12). Out there the lib's job is to
# print nothing and succeed, so each caller keeps its own fallback. The `or
# "ansible/roles/fleet/files"` below is the same fallback this file uses at
# FLAKE_SUBDIR, which is what makes the two answers comparable.
lib_sh = os.path.join(root, "ansible/roles/cicd/files/lib/flake.sh")
if discover_flake_subdir() is not None:
    if not os.path.exists(lib_sh):
        errors.append("roles/cicd/files/lib/flake.sh: missing, so that role's "
                      "deploy.sh and format.sh have nothing to source for the "
                      "flake's location")
    else:
        sh = subprocess.run(
            ["bash", "-c", '. "$1"; discover_flake_subdir "$2"', "bash", lib_sh, root],
            capture_output=True, text=True)
        if sh.returncode != 0:
            errors.append(
                f"roles/cicd/files/lib/flake.sh: discover_flake_subdir '{root}' exited "
                f"{sh.returncode}, so deploy.sh and format.sh cannot find the flake "
                f"the python side found in '{FLAKE_SUBDIR}': "
                f"{sh.stderr.strip() or '(no output)'}")
        else:
            shell_subdir = sh.stdout.strip() or "ansible/roles/fleet/files"
            if shell_subdir != FLAKE_SUBDIR:
                errors.append(
                    f"roles/cicd/files/lib/flake.sh: discover_flake_subdir says the root "
                    f"flake is "
                    f"in '{shell_subdir}' but this checker's python says '{FLAKE_SUBDIR}', "
                    f"so the shell and the graph check disagree about what is deployed")

# (17) the generated composer has to be what the YAML compiles to. The fleet's
# hand-written data sits in Ansible's definition files, and
# ansible/compile_manifest.py works the whole composition out into
# ansible/roles/fleet/files/composed.nix, which the root flake imports. A
# generated file can be out of date, and that is the one thing a Nix surface
# could never be. A composer compiled from the previous fleet is valid Nix. It
# evaluates cleanly and describes the wrong machine, and the language cannot
# see the YAML to compare against. This scored 0/2 with nothing in the language
# able to help, so it is caught here or not at all.
#
# We pass `sys.executable` so the child runs under the interpreter that has
# already proved it can import PyYAML. That is the same trap
# roles/fleet/tasks/check.yml writes about for the gate task, where a guessed
# `python3` found no PyYAML.
compiler = os.path.join(root, "ansible/compile_manifest.py")
if not os.path.exists(compiler):
    errors.append("ansible/compile_manifest.py: missing, so nothing checks whether "
                  "ansible/roles/fleet/files/composed.nix is still what the "
                  "fleet's YAML definition files compile to -- Nix cannot, because a "
                  "stale composer is valid Nix that evaluates cleanly")
else:
    cm = subprocess.run([sys.executable, compiler, root, "--check"],
                        capture_output=True, text=True)
    if cm.returncode != 0:
        said = (cm.stderr.strip() or cm.stdout.strip() or "(no output)")
        if "PyYAML" in said:
            # This is not staleness. The child could not read the YAML at all,
            # and without this branch we would report a stale manifest it
            # never compiled.
            errors.append(
                f"ansible/compile_manifest.py: could not run under {sys.executable}, so "
                f"nothing checks whether ansible/roles/fleet/files/composed.nix is "
                f"still what the fleet's YAML definition files compile to: {said}")
        else:
            errors.append(
                "ansible/roles/fleet/files/composed.nix is STALE -- it is not what "
                "the fleet's YAML definition files compile to. Regenerate it with: "
                "python3 ansible/compile_manifest.py . "
                "(Nix cannot catch this itself: a composer compiled from the previous "
                "fleet is valid Nix that evaluates cleanly and describes the wrong "
                f"machine.) The compiler said: {said}")

inv_hosts = {}
for gname, group in (inv.get("all", {}).get("children") or {}).items():
    if gname == "control":          # the control node is not part of the fleet
        continue
    for h, v in (group.get("hosts") or {}).items():
        inv_hosts[h] = (v or {}).get("nix_attr")

for h, attr in inv_hosts.items():
    if attr is None:
        errors.append(f"inventory host {h}: no nix_attr")
    elif attr not in fleet["hosts"]:
        errors.append(f"inventory host {h}: nix_attr '{attr}' is not a fleet host -- "
                      f"there is no ansible/inventory/host_vars/{attr}.yml authoring it "
                      f"(the host set is discovered from those filenames)")
for h in fleet["hosts"]:
    if h not in set(filter(None, inv_hosts.values())):
        errors.append(f"ansible/inventory/host_vars/{h}.yml authors host '{h}' but no "
                      "inventory host in ansible/inventory/hosts.yml has nix_attr "
                      f"'{h}', so it is never deployed")

# ── capabilities and policy ─────────────────────────────────────────────────
known = set(fleet["capabilities"])
for hname, h in fleet["hosts"].items():
    if h["role"] not in fleet["kernelByRole"]:
        errors.append(f"host '{hname}': role '{h['role']}' has no kernel -- a role's kernel "
                      "is authored in ansible/roles/fleet/meta/units.yml under "
                      f"roles.{h['role']}.kernel "
                      f"(known roles: {', '.join(sorted(fleet['kernelByRole']))})")
    for uname, a in h["accounts"].items():
        for c in a["requires"]:
            if c not in known:
                errors.append(f"host '{hname}': account '{uname}' requires unknown capability "
                              f"'{c}' (known: {', '.join(sorted(known))})")
        for f in a["features"]:
            if f not in fleet["features"]:
                errors.append(f"host '{hname}': account '{uname}' enables unknown feature "
                              f"'{f}' (known: {', '.join(sorted(fleet['features']))})")

# A host has to get its filesystems from somewhere: a hand-written hardware
# module, or a disko layout it will be installed with. (There was a third way,
# a scanned nixos-facter report. Nothing produced one and nothing read one, so
# it was removed.) With neither, the config evaluates and the host cannot boot.
for hname, h in fleet["hosts"].items():
    if h.get("hardwareSource", "none") == "none" and not h.get("hasDisk"):
        errors.append(
            f"host '{hname}': no `hardware` module and no `disk` layout, "
            "so nothing describes its filesystems -- it would evaluate and fail to boot")

# A by-id path is the difference between installing onto the disk you meant and
# onto whichever one the kernel found first. Nix asserts this too. Saying it
# here means you hear it before a play starts.
for hname, h in fleet["hosts"].items():
    dev = h.get("diskDevice")
    if dev and not dev.startswith("/dev/disk/by-id/"):
        errors.append(f"host '{hname}': disk.device '{dev}' is not a /dev/disk/by-id path")

for fname, f in fleet["features"].items():
    for c in f["requires"]:
        if c not in known:
            errors.append(f"feature '{fname}': requires unknown capability '{c}' "
                          f"(known: {', '.join(sorted(known))})")

# ── a capability nobody can ever ask for is dead weight ────────────────────
requested = {c for h in fleet["hosts"].values()
             for a in h["accounts"].values() for c in a["requires"]} | \
            {c for f in fleet["features"].values() for c in f["requires"]}
for c in sorted(known - requested):
    errors.append(f"capability '{c}' is defined in "
                  "ansible/roles/fleet/meta/capabilities.yml but nothing in the "
                  "fleet requests it; delete it or the grant has no consumer")

if errors:
    print(f"check_graph: {len(errors)} problem(s)", file=sys.stderr)
    for e in errors:
        print(f"  - {e}", file=sys.stderr)
    sys.exit(1)

print(f"check_graph: ok -- {len(roles)} role, {len(ops_on_disk)} operations, "
      f"{len(inv_hosts)} hosts, {len(fleet['features'])} features, "
      f"{len(known)} capabilities")
