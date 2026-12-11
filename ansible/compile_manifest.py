#!/usr/bin/env python3
"""Turn the fleet's hand-written data in Ansible's files into the composer
that Nix reads.

WHY THIS EXISTS. The fleet's hand-written data says which capabilities exist,
what each unit adds, what a host is, and what its accounts want. It used to
live in Nix, where Ansible could not see it. Now it is written in YAML, in
files Ansible already loads, and compiled here into

    ansible/roles/fleet/files/composed.nix

which the root flake imports.

THIS FILE IS THE COMPOSER. It used to write a JSON manifest that a 570-line
Nix composer then read. That meant finding units, checking shapes, resolving
capabilities and ordering modules all happened a second time, in Nix, on every
evaluation. None of that was needed. The whole fleet is STATIC DATA: one host
file, one unit-metadata file, one capability file, and none of them depends on
anything Nix knows. So the composition can be WORKED OUT HERE, once, and
written as finished Nix. That means this host's module list, in order, with the
capability bus already spread over the requesters it came from.

Here is what that gains, and what it costs:

 *  You can now read the order of the capability bus, the order of the module
    list, and the set of grants in a generated file. Before, all three were
    only the result of an evaluation. `git diff` on composed.nix is where you
    review a change in composition.
 *  Checking moved here too. The closed schemas below already covered most of
    what the Nix-side spec checked. The rest is checked here, with the host and
    the account named, BEFORE Nix runs: a module path that does not exist, a
    feature or capability nobody declares, and a role or system name that
    resolves to nothing.
 *  LOST: the tier guard. It asserted that a capability-owned option was set
    only by the file allowed to own it. That check needs Nix's own
    `definitionsWithLocations`, so it cannot move here, and it is gone.
    Nothing stops a tier-1 module writing `hardware.graphics.enable32Bit`
    itself now. The bus is still the only thing that DERIVES such a setting
    from a requester, but going around it is no longer an error.

GENERATED, and that brings the one failure Nix could never see. A composer
compiled from an older version of the fleet is still valid Nix. It evaluates
cleanly and describes the wrong machine. `--check` is what keeps it honest. It
fails if the committed composed.nix is not what the YAML compiles to, and
ansible/check_graph.py check (17) runs it.

Usage:

    compile_manifest.py <repo-root>           # write the composer
    compile_manifest.py <repo-root> --check   # write nothing; exit 1 if stale,
                                              # with a short unified diff

WHAT IT IS NOT. It does not judge the fleet's *taste*. A feature no host turns
on, a capability nobody needs, and a system no role lists are all fine. The
schemas below are about SHAPE. They exist because three shape errors were
measured to be silent:

 1. If a YAML mapping repeats a key, yaml.safe_load keeps the last one and
    says nothing. So a second `requires:` would eat the first. The loader
    below refuses a repeated key and names it.
 2. YAML 1.1 reads `on`, `yes` and `off` as booleans, and `"true"` as a
    string. Nothing later can tell the difference. So every field is checked
    against the python type it should be.
 3. A compiler that throws away keys it does not know loses a capability
    request without a word. That is the exact bug this design exists to make
    impossible. Every section's key set is CLOSED, and an unknown key is an
    error that lists the known ones.

Three habits the output depends on:

 *  LEAVE OUT KEYS YOU DID NOT SET. The YAML writes only what was chosen. The
    defaults live HERE, in DEFAULTS below, in exactly one place.
 *  SAME INPUT, SAME BYTES, so `--check` can compare bytes instead of meaning.
    Every mapping is walked in sorted key order. Every LIST is written in
    authored order, because the order of `features`, `requires` and `systems`
    reaches module import order, and so reaches the derivation.
 *  ALEJANDRA-CLEAN BY BUILD. The Nix written here is laid out the way
    alejandra would lay it out, because the repo's formatter check reads every
    .nix file in the tree, including this file's output. The formatter is NOT
    run from here. It is a Nix package, and this compiler runs from the gate,
    which may be a plain python with no nix on PATH.

NIX WALKS ATTRIBUTE SETS IN NAME ORDER; PYTHON WALKS DICTS IN INSERTION ORDER.
So every place the old Nix composer used `attrNames`/`attrValues` is
`sorted()` here: the account loop that builds the request list, the accounts
that turned a feature on, and the account modules at the end of the module
list. Today `gen` sorts before `media`, and the YAML happens to list them in
that order. So getting this wrong would pass every check in the repo, then
change the derivation as soon as someone adds an account.

Only PyYAML and the stdlib, for the same reason ansible/check_graph.py is.
Both run from the flake's dev shell, which pins python3.withPackages [pyyaml].
In particular NOT jinja2: a capability's `config:` snippet is pasted word for
word, not templated.
"""
import difflib
import os
import sys

try:
    import yaml
except ModuleNotFoundError:
    sys.exit("compile_manifest: this needs PyYAML to read the fleet's definition files.\n"
             "                  Run it from the flake's dev shell: nix develop -c fleet-check\n"
             "                  (the shell pins python3.withPackages [pyyaml]).")

# The flake, and the generated composer inside it. The composer sits at the
# flake root, not in a subdirectory, because flake.nix imports it as
# ./composed.nix. Every relative path it writes (./users/gen.nix,
# ./nixpkgs-config.nix, ./fleet-options.nix) starts from there. That is also
# the depth the hand-written data uses ("a path RELATIVE TO THE FLAKE ROOT").
FLAKE_SUBDIR = "ansible/roles/fleet/files"
COMPOSED = f"{FLAKE_SUBDIR}/composed.nix"

# The three kinds of unit. Each has one section in meta/units.yml. This is
# where a kind's on-disk layout is declared. check_units() and unit_path() ask
# here instead of saying it again. The emitters below write flake-relative
# paths (`./systems/<name>.nix`) rather than the repo-relative ones
# unit_path() returns, so the layout shows up a second time in emit_units(),
# emit_host_modules() and emit_export(). Moving a kind on disk means touching
# all four.
#
# `layout` is what sits on disk under the flake root. check_units checks it
# both ways:
#
#   "dir":  features/<name>/, holding that unit's flake.nix and its home.nix
#   "file": systems/<name>.nix, roles/<name>.nix: one plain Nix file
#
# `flake` is the root flake's input prefix plus the unit flake's one output. It
# is None for a kind that is not a flake input at all. It is how the generated
# composer names a flake unit: `inputs.feature-ai.fleetFeature`.
#
# Only a feature is still a flake, and the reason is its `module`. That is a
# path to Nix inside the unit (its home.nix), and such a path has to be inside
# a flake for a flake to reach it. A system and a role never declared an input
# of their own, since the root flake pins everything, which is why the tree has
# one lock file. So each was already a plain expression in a flake costume. A
# single file cannot be a flake input at all. A `path:` input has to be a
# directory with a real flake.nix in it, and a wrapper flake cannot point at a
# file above its own root (measured: "error: access to absolute path
# '/nix/store/body.nix' is forbidden in pure evaluation mode"). So systems and
# roles reach Nix as paths inside this flake's own source, imported by the
# generated composer, and they have no prefix and no output any more.
UNIT_KINDS = {
    "systems": {"layout": "file", "flake": None},
    "features": {"layout": "dir", "flake": ("feature-", "fleetFeature")},
    "roles": {"layout": "file", "flake": None},
}

GROUP_VARS = "ansible/inventory/group_vars/all.yml"
HOST_VARS_DIR = "ansible/inventory/host_vars"
CAPABILITIES = "ansible/roles/fleet/meta/capabilities.yml"
UNITS = "ansible/roles/fleet/meta/units.yml"

errors = []


def fail(label, path, message):
    """Record one error. `label` names the file the way a reader of it would.
    `path` is the dotted key path inside that file."""
    where = f"{label}: {path}: " if path else f"{label}: "
    errors.append(where + message)


# ---------------------------------------------------------------------------
# The loader


class StrictLoader(yaml.SafeLoader):
    """SafeLoader that refuses a mapping with a repeated key.

    For `a: 1\\na: 2`, yaml.safe_load keeps the last value and says nothing. In
    this tree that would mean one `requires:` list quietly replacing another.
    PyYAML has no option to stop it, so we swap out the mapping constructor.
    """

    file_label = "<yaml>"

    def construct_mapping(self, node, deep=False):
        mapping = {}
        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)
            if key in mapping:
                raise yaml.YAMLError(
                    f"{self.file_label}: duplicate key {key!r} at line "
                    f"{key_node.start_mark.line + 1}; a repeated YAML key is "
                    f"silently last-wins, so this is rejected."
                )
            mapping[key] = self.construct_object(value_node, deep=deep)
        return mapping


StrictLoader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, StrictLoader.construct_mapping
)


def load(root, relpath, label):
    """Read one YAML file with the loader that refuses repeated keys."""
    full = os.path.join(root, relpath)
    if not os.path.exists(full):
        sys.exit(f"compile_manifest: missing {relpath}")
    loader = type("Loader", (StrictLoader,), {"file_label": label})
    with open(full, encoding="utf-8") as handle:
        try:
            data = yaml.load(handle, Loader=loader)
        except yaml.YAMLError as exc:
            sys.exit(f"compile_manifest: {exc}")
    if data is None:
        data = {}
    if not isinstance(data, dict):
        sys.exit(f"compile_manifest: {label}: expected a mapping at the top level, "
                 f"got {type(data).__name__}")
    return data


# ---------------------------------------------------------------------------
# Type and schema checking
#
# A field spec is (python type, required?). "strlist" means a list of str,
# which python's type system cannot write as one type object.

TYPE_NAMES = {
    str: "a string",
    int: "an integer",
    bool: "a boolean",
    dict: "a mapping",
    "strlist": "a list of strings",
}


def typename(value):
    return type(value).__name__


def check_scalar(label, path, value, expected):
    """Check one value against `expected`. Return True if we can use it."""
    if expected == "strlist":
        if not isinstance(value, list):
            fail(label, path, f"expected {TYPE_NAMES[expected]}, got "
                              f"{value!r} ({typename(value)})")
            return False
        ok = True
        for index, item in enumerate(value):
            # bool is a kind of int, not a kind of str, so only a str gets
            # through. `- on` in a unit list would show up here as True.
            if not isinstance(item, str):
                fail(label, f"{path}[{index}]",
                     f"expected a string, got {item!r} ({typename(item)})")
                ok = False
        return ok
    if expected is int:
        # In python a bool is a kind of int, so `tier: yes` must not pass as 1.
        if isinstance(value, bool) or not isinstance(value, int):
            fail(label, path, f"expected {TYPE_NAMES[expected]}, got "
                              f"{value!r} ({typename(value)})")
            return False
        return True
    if not isinstance(value, expected):
        fail(label, path, f"expected {TYPE_NAMES[expected]}, got "
                          f"{value!r} ({typename(value)})")
        return False
    return True


def check_record(label, path, record, schema):
    """Check one hand-written mapping against a CLOSED schema. Return just the
    keys that were written, in manifest shape. An optional key nobody wrote is
    left out here rather than given its default."""
    out = {}
    if record is None:
        record = {}
    if not isinstance(record, dict):
        fail(label, path, f"expected a mapping, got {record!r} ({typename(record)})")
        return out
    known = ", ".join(sorted(schema))
    for key in record:
        if key not in schema:
            fail(label, path, f"unknown key {key!r} (known: {known})")
    for key, (expected, required) in schema.items():
        if key not in record:
            if required:
                fail(label, path, f"missing required key {key!r}")
            continue
        value = record[key]
        if check_scalar(label, f"{path}.{key}" if path else key, value, expected):
            out[key] = value
    return out


def check_section(label, data, section, schema, inner=None):
    """Check a `<section>: {<name>: {...}}` mapping of named records."""
    if section not in data:
        fail(label, "", f"missing required top-level key {section!r}")
        return {}
    body = data[section]
    extra = [k for k in data if k != section]
    if extra:
        fail(label, "", f"unknown top-level key(s) {', '.join(repr(k) for k in sorted(extra))} "
                        f"(known: {section})")
    if not isinstance(body, dict):
        fail(label, section, f"expected a mapping of names, got {typename(body)}")
        return {}
    out = {}
    for name in body:
        if not isinstance(name, str):
            fail(label, section, f"name {name!r} is not a string")
            continue
        out[name] = (inner or check_record)(label, f"{section}.{name}", body[name], schema)
    return out


# ---------------------------------------------------------------------------
# The sections
#
# Each schema is {key: (type, required)}. Required means a missing key is an
# error that names the file and the key. Optional means the key is left out of
# the JSON when nobody wrote it.

CAPABILITY_SCHEMA = {
    "tier": (int, True),
    "description": (str, True),
    # A Nix snippet. It is a function of {requesters, accounts, ...} that
    # returns the config a grant turns into. It is pasted word for word into
    # the generated composer and never parsed here. Nix is the only thing that
    # reads it as Nix, so a syntax error shows up as a Nix error, not a python
    # traceback. It names this file through the `_file` the composer attaches.
    "config": (str, True),
}

FEATURE_SCHEMA = {
    "units": ("strlist", False),
    "requires": ("strlist", False),
    "extraHomeModules": ("strlist", False),
}

SYSTEM_SCHEMA = {
    "extraModules": ("strlist", False),
}

ROLE_SCHEMA = {
    "kernel": (str, True),
    "systems": ("strlist", True),
    "backgroundUnits": ("strlist", False),
}

POLICY_SCHEMA = {
    "timeZone": (str, True),
}

HOST_SCHEMA = {
    "role": (str, True),
    "system": (str, False),
    "stateVersion": (str, True),
    "zram": (bool, False),
    "hardware": (str, False),
    # `disk` is a disko layout. It is a nested mapping this compiler passes
    # along without understanding it. Its schema belongs to disko, and disko
    # checks it where it is used.
    "disk": (dict, False),
    "accounts": (dict, False),
}

ACCOUNT_SCHEMA = {
    "module": (str, True),
    "features": ("strlist", False),
    "requires": ("strlist", False),
}


def check_host(label, path, record, schema):
    """A host is check_record plus its nested `accounts` mapping."""
    out = check_record(label, path, record, schema)
    accounts = out.pop("accounts", None)
    if accounts is None:
        return out
    built = {}
    for name in accounts:
        if not isinstance(name, str):
            fail(label, f"{path}.accounts", f"name {name!r} is not a string")
            continue
        built[name] = check_record(
            label, f"{path}.accounts.{name}", accounts[name], ACCOUNT_SCHEMA
        )
    out["accounts"] = built
    return out


# ---------------------------------------------------------------------------
# Where fleet data may be written
#
# These are the two keys this compiler reads out of Ansible's files. Writing
# either one in the wrong file was measured silent. `fleet_policy:` in
# host_vars/nixos.yml compiled clean with the policy unchanged, and
# `fleet_host:` in group_vars/all.yml did the same. The data just vanished.
#
# The design is right and is not loosened here. A host must not be able to
# drift from fleet policy, which is the whole point of this architecture, and
# a host is a host because it has its own host_vars file. The mistake was
# saying so by ignoring the key. Each one is now an error that explains why.
FLEET_KEYS = ("fleet_policy", "fleet_host")

POLICY_IN_HOST = (
    "a host may not define 'fleet_policy'. The fleet-wide value is a PARAMETER "
    "OF THE FLEET, not an option a host may set: a host that could override it "
    "could diverge from the fleet, which is the one thing this architecture "
    f"exists to prevent. It is authored once, in {GROUP_VARS} under "
    "'fleet_policy', and read from that file alone."
)

HOST_IN_GROUP = (
    "a group may not define 'fleet_host'. A host is authored in its own file, "
    f"{HOST_VARS_DIR}/<host>.yml -- the host set is DISCOVERED from those "
    "filenames, so a host defined fleet-wide is a host with no name and no "
    "inventory entry."
)


def misplaced_keys(label, relpath, data):
    """Refuse a fleet key written in a file that does not own it.

    Only these two keys, on purpose. group_vars and host_vars properly hold
    Ansible's OWN variables too, like ansible_host and nix_attr. Refusing
    unknown top-level keys here would break Ansible. That is why the closed key
    sets stop at the fleet's own sections."""
    if relpath == GROUP_VARS:
        if "fleet_host" in data:
            fail(label, "fleet_host", HOST_IN_GROUP)
    else:
        if "fleet_policy" in data:
            fail(label, "fleet_policy", POLICY_IN_HOST)


def scan_group_vars(root):
    """Everything under group_vars/ except the one file we read by name.

    group_vars/ has the same risk as host_vars/ in a different shape. This
    compiler reads GROUP_VARS by PATH, so Ansible's other ways of loading are
    invisible to it: the group_vars/all/ directory, and a per-group file. A
    fleet key in one of those is live for Ansible and missing from the
    manifest.

    This rule is narrower than the host_vars rule below, on purpose. A
    per-group file of Ansible's own variables is fine and has to keep working.
    So what gets refused is a FLEET KEY in a file that does not own it, not the
    file itself. There is one layout error: group_vars/all as a DIRECTORY. That
    is the split-up version of the single file we read by name, and this
    compiler would read only whichever half kept the name."""
    gv_dir = os.path.dirname(os.path.join(root, GROUP_VARS))
    if not os.path.isdir(gv_dir):
        return
    rel_dir = os.path.dirname(GROUP_VARS)
    for dirpath, _dirnames, filenames in os.walk(gv_dir):
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root)
            if rel == GROUP_VARS or not name.endswith((".yml", ".yaml")):
                continue
            data = load(root, rel, short(rel))
            for key in FLEET_KEYS:
                if key in data:
                    fail(short(rel), key,
                         f"{rel} is not read by this compiler -- the fleet's "
                         f"fleet-wide data is read from {GROUP_VARS} alone, so "
                         f"this '{key}' is live for Ansible and absent from the "
                         f"manifest. "
                         + (HOST_IN_GROUP if key == "fleet_host"
                            else f"Author it in {GROUP_VARS}."))
    all_dir = os.path.join(gv_dir, "all")
    if os.path.isdir(all_dir):
        fail(short(f"{rel_dir}/all"), "",
             f"{rel_dir}/all is a DIRECTORY. Ansible loads group_vars/all/*.yml "
             f"and merges it with group_vars/all.yml; this compiler reads "
             f"{GROUP_VARS} by name and nothing else, so half the fleet policy "
             f"would be invisible to Nix. Keep it in one file: {GROUP_VARS}.")


def host_var_files(root):
    """The host_vars entries this compiler will read. The rest are errors.

    An entry it will NOT read used to be skipped, and a skip here loses a whole
    HOST. Ansible also loads host_vars/<host>/*.yml, a form it honours and this
    glob ignored. So `fleet_host` in host_vars/machine2/fleet.yml was live for
    Ansible and invisible to Nix, with every check green. Measured. So a
    directory, or a file with an extension this compiler does not read, is an
    error that names the path instead of a quiet skip."""
    hv_dir = os.path.join(root, HOST_VARS_DIR)
    if not os.path.isdir(hv_dir):
        return []
    out = []
    for name in sorted(os.listdir(hv_dir)):
        rel = f"{HOST_VARS_DIR}/{name}"
        if os.path.isdir(os.path.join(hv_dir, name)):
            fail(short(rel), "",
                 f"{rel} is a DIRECTORY. Ansible loads host_vars/<host>/*.yml, "
                 f"this compiler does not, so a 'fleet_host' authored in there "
                 f"is live for Ansible and invisible to Nix. Author the host in "
                 f"one file: {HOST_VARS_DIR}/{name}.yml")
            continue
        if not name.endswith((".yml", ".yaml")):
            fail(short(rel), "",
                 f"{rel} is not a .yml or .yaml file, so this compiler does not "
                 f"read it and anything the fleet needs from it would be absent "
                 f"from the manifest. A host is authored as "
                 f"{HOST_VARS_DIR}/<host>.yml.")
            continue
        out.append((name, rel))
    return out


def short(relpath):
    """Name a file the way a reader would: the last two path parts, like
    host_vars/nixos.yml."""
    parts = relpath.split("/")
    return "/".join(parts[-2:])


def compile_manifest(root):
    manifest = {}

    caps = load(root, CAPABILITIES, short(CAPABILITIES))
    manifest["capabilities"] = check_section(
        short(CAPABILITIES), caps, "capabilities", CAPABILITY_SCHEMA
    )

    units = load(root, UNITS, short(UNITS))
    label = short(UNITS)
    for section, schema in (
        ("features", FEATURE_SCHEMA),
        ("systems", SYSTEM_SCHEMA),
        ("roles", ROLE_SCHEMA),
    ):
        # check_section looks for unknown top-level keys one section at a time.
        # This file has three sections, so we check them against all three by
        # hand below.
        manifest[section] = check_section(
            label, {section: units.get(section)} if section in units else {}, section, schema
        )
    unknown = [k for k in units if k not in ("features", "systems", "roles")]
    if unknown:
        fail(label, "", f"unknown top-level key(s) "
                        f"{', '.join(repr(k) for k in sorted(unknown))} "
                        f"(known: features, roles, systems)")

    policy = load(root, GROUP_VARS, short(GROUP_VARS))
    plabel = short(GROUP_VARS)
    if "fleet_policy" not in policy:
        fail(plabel, "", "missing required top-level key 'fleet_policy'")
        manifest["policy"] = {}
    else:
        # Other group vars are Ansible's business. We read only fleet_policy,
        # and only from THIS FILE. No host var merges into it.
        manifest["policy"] = check_record(
            plabel, "fleet_policy", policy["fleet_policy"], POLICY_SCHEMA
        )
    misplaced_keys(plabel, GROUP_VARS, policy)
    scan_group_vars(root)

    # FOUND, not declared. Every host_vars file is a host, and its name is the
    # filename without the extension. If a host needed both a file and an entry
    # in some list here, someone would add the file and forget the entry. That
    # half-wired host is exactly what this design removes.
    hosts = {}
    for name, rel in host_var_files(root):
        hlabel = short(rel)
        data = load(root, rel, hlabel)
        misplaced_keys(hlabel, rel, data)
        if "fleet_host" not in data:
            fail(hlabel, "", "missing required top-level key 'fleet_host'")
            continue
        hosts[os.path.splitext(name)[0]] = check_host(
            hlabel, "fleet_host", data["fleet_host"], HOST_SCHEMA
        )
    manifest["hosts"] = hosts
    return manifest


def bail():
    """Report every shape and graph error at once, or just return."""
    if errors:
        sys.exit("compile_manifest: "
                 + f"{len(errors)} error(s) in the fleet's definition files:\n  "
                 + "\n  ".join(errors))


# ---------------------------------------------------------------------------
# Defaults, in exactly one place
#
# These used to be `mkOption` defaults in the Nix-side spec. The YAML leaves a
# key out instead of writing an empty list, so a default lives here and nowhere
# else. An empty list in the YAML could not be told apart from one somebody
# meant, and it would be a second home for the same decision.

FEATURE_DEFAULTS = {"units": [], "requires": [], "extraHomeModules": []}
SYSTEM_DEFAULTS = {"extraModules": []}
ROLE_DEFAULTS = {"backgroundUnits": []}
ACCOUNT_DEFAULTS = {"features": [], "requires": []}
HOST_DEFAULTS = {
    "system": "x86_64-linux",
    "zram": False,
    "hardware": None,
    "disk": None,
    "accounts": {},
}


def defaulted(record, defaults):
    out = dict(defaults)
    out.update(record)
    return out


# A RESERVED system name. It is attached to a host that declares a `disk`
# layout, and no role ever lists it, because a rebuild of a machine that is
# already installed must not evaluate disko at all.
DISK_SYSTEM = "disk"

# Capabilities that name one person and so cannot be shared. This used to be a
# NixOS `assertions` entry inside the `autologin` body, which is the last
# possible moment to find out. The compiler already knows the requesters, so it
# is a gate error now. This does not change the derivation, because an
# assertion that passes never reached it.
SINGLE_REQUESTER = {
    "autologin": "it names one user in a generated SDDM drop-in and cannot be "
                 "shared; two requesters would silently mean whichever sorts first",
}


# ---------------------------------------------------------------------------
# Resolution: the composition the generated Nix no longer has to work out
#
# Every name that crosses a boundary is checked here, and the error names the
# file that wrote it. The old Nix composer did this at evaluation time. Doing
# it at compile time is the same check, one step earlier, and it lets the Nix
# we write be a flat list of modules instead of a resolver.


def unit_names(root, kind):
    """The units of one kind that really EXIST on disk, by name.

    A feature is a DIRECTORY. A system and a role are one `.nix` FILE, and the
    filename without the extension IS the name. Which kind is which is
    declared once, in UNIT_KINDS above."""
    base = os.path.join(root, FLAKE_SUBDIR, kind)
    if not os.path.isdir(base):
        return []
    if UNIT_KINDS[kind]["layout"] == "dir":
        return sorted(n for n in os.listdir(base)
                      if os.path.isdir(os.path.join(base, n)))
    return sorted(n[: -len(".nix")] for n in os.listdir(base)
                  if n.endswith(".nix")
                  and os.path.isfile(os.path.join(base, n)))


def unit_path(kind, name):
    """Where a unit of that kind lives, written the way a reader would type
    it."""
    if UNIT_KINDS[kind]["layout"] == "dir":
        return f"{FLAKE_SUBDIR}/{kind}/{name}/"
    return f"{FLAKE_SUBDIR}/{kind}/{name}.nix"


def check_units(root, manifest):
    """Check units.yml's entries against what is on disk, BOTH ways.

    Either direction alone fails quietly. A unit with an entry and nothing on
    disk composes nothing. A unit on disk with no entry would compose with none
    of its data: a feature losing its `units` and its `requires`, with a clean
    evaluation and a switch that looks fine. That last one is the worst case
    this whole setup exists to remove. An entry that EXISTS and is empty is a
    different thing and has to keep working. `ai`, `base` and `desktop`
    properly declare nothing.

    "On disk" depends on the kind: a DIRECTORY under files/features/, and a
    `.nix` FILE under files/systems/ and files/roles/ whose name is the unit
    name. See UNIT_KINDS.

    One thing is NOT checked here and used to be: the root flake's INPUT for
    each FEATURE, the only kind that still has one. Nix cannot glob flake
    inputs, so `fleet_units` in ansible/inventory/hosts.yml names each feature,
    and the old composer compared that list against the directory listing both
    ways. The generated composer names `inputs.feature-<name>` straight out, so
    a missing input is still an evaluation error. But two things are now
    checked nowhere: an input with no directory, and an input that resolves
    outside this tree. Systems and roles are past this. They are not inputs, so
    there is no second list of them to drift."""
    label = short(UNITS)
    for kind in sorted(UNIT_KINDS):
        found = unit_names(root, kind)
        declared = sorted(manifest[kind])
        for name in declared:
            if name not in found:
                if UNIT_KINDS[kind]["layout"] == "dir":
                    how = ("a unit is its own flake, and an entry naming one "
                           "that does not exist composes nothing. Remove the "
                           "entry, or add the unit (a directory with its one "
                           "output, plus its input in fleet_units in "
                           "ansible/inventory/hosts.yml)")
                else:
                    how = ("an entry naming a unit that does not exist "
                           "composes nothing. Remove the entry, or add the "
                           "unit (one plain .nix file: a NixOS module for a "
                           "system, `{}` for a role -- it is not a flake "
                           "input, so nothing names it in "
                           "ansible/inventory/hosts.yml)")
                fail(label, f"{kind}.{name}",
                     f"no {unit_path(kind, name)} -- {how}.")
        for name in found:
            if name not in declared:
                fail(label, "",
                     f"{unit_path(kind, name)} exists but there is no "
                     f"`{kind}: {name}:` entry -- this file is where a unit's "
                     f"data is authored, so a unit with no entry at all would "
                     f"compose with none of it. Write `{name}: {{}}` if it "
                     f"genuinely declares nothing.")


def resolve(root, manifest):
    """Work out everything the generated composer would otherwise resolve."""
    check_units(root, manifest)

    caps = {n: c for n, c in manifest["capabilities"].items()}
    features = {n: defaulted(f, FEATURE_DEFAULTS)
                for n, f in manifest["features"].items()}
    systems = {n: defaulted(s, SYSTEM_DEFAULTS)
               for n, s in manifest["systems"].items()}
    roles = {n: defaulted(r, ROLE_DEFAULTS)
             for n, r in manifest["roles"].items()}

    known_caps = ", ".join(sorted(caps))
    known_features = ", ".join(sorted(features))
    known_systems = ", ".join(sorted(systems))
    known_roles = ", ".join(sorted(roles))

    for fname in sorted(features):
        for c in features[fname]["requires"]:
            if c not in caps:
                fail(short(UNITS), f"features.{fname}.requires",
                     f"unknown capability '{c}' (known: {known_caps})")

    hosts = {}
    for hname in sorted(manifest["hosts"]):
        label = f"host_vars/{hname}.yml"
        host = defaulted(manifest["hosts"][hname], HOST_DEFAULTS)

        # Tier 1 comes from the role, not from the host. A role name that
        # resolves to nothing must not fall back to "no modules". That would
        # build a host with no base config at all and look like it worked.
        role = roles.get(host["role"])
        if role is None:
            fail(label, "fleet_host.role",
                 f"no role '{host['role']}' -- a role is authored in {UNITS} "
                 f"under `roles:` (known: {known_roles})")
            continue

        # A role names its systems, and the names are resolved here.
        # `extraModules` goes first, then the module, so a system that brings a
        # flake input (systems/disk brings disko) is imported before the module
        # that uses it.
        system_names = list(role["systems"])
        if host["hardware"] is not None:
            system_names.append(host["hardware"])
        if host["disk"] is not None:
            system_names.append(DISK_SYSTEM)
        for sname in system_names:
            if sname not in systems:
                fail(label, "fleet_host",
                     f"no system '{sname}' -- a system is authored in {UNITS} "
                     f"under `systems:` (known: {known_systems})")

        accounts = {}
        for aname in sorted(host["accounts"]):
            account = defaulted(host["accounts"][aname], ACCOUNT_DEFAULTS)

            # The module is a path relative to the flake root, written as a
            # string. We check it here, naming the host and the account,
            # because the module system is a bad place to find out. A typo
            # becomes a path that does not exist, and the failure shows up as a
            # missing import deep inside an evaluation. That error names
            # neither who asked for the module nor the file that asked.
            if not os.path.exists(os.path.join(root, FLAKE_SUBDIR, account["module"])):
                fail(label, f"fleet_host.accounts.{aname}.module",
                     f"'{account['module']}' does not exist. It is a path "
                     f"RELATIVE TO THE FLAKE ROOT ({FLAKE_SUBDIR}/).")
            for f in account["features"]:
                if f not in features:
                    fail(label, f"fleet_host.accounts.{aname}.features",
                         f"unknown feature '{f}' (known: {known_features})")
            for c in account["requires"]:
                if c not in caps:
                    fail(label, f"fleet_host.accounts.{aname}.requires",
                         f"unknown capability '{c}' (known: {known_caps})")
            accounts[aname] = account

        # The capability bus, worked out. Every request is tagged with who
        # asked (`by`) and who it is for (`for`). Order matters here. The bus
        # imports one module per capability, in the order that capability was
        # first asked for. A different order can reorder list-valued NixOS
        # options and change the derivation. Accounts go in name order, because
        # that is the order Nix's `attrValues` walked them in. Each account's
        # `requires` goes in written order. Then come the features, in the
        # order they were turned on.
        requests = []
        for aname in sorted(accounts):
            for c in accounts[aname]["requires"]:
                requests.append((c, aname, [aname]))

        # This is `lib.unique` over the accounts' feature lists. The first
        # copy wins and the order is kept, which dict.fromkeys does too.
        enabled = list(dict.fromkeys(
            f for aname in sorted(accounts) for f in accounts[aname]["features"]))
        for fname in enabled:
            # The accounts that turned this feature on. This is what lets a
            # feature-level request still be answered per person: the feature
            # asks, and these are who it is for. A feature is not a person, so
            # it cannot be in a group or stay behind after everyone leaves.
            by_accounts = [a for a in sorted(accounts) if fname in accounts[a]["features"]]
            for c in features[fname]["requires"]:
                requests.append((c, fname, by_accounts))

        granted = list(dict.fromkeys(c for c, _by, _for in requests))
        grants = []
        for c in granted:
            requesters = sorted({by for cap, by, _f in requests if cap == c})
            for_accounts = sorted({a for cap, _by, fa in requests
                                   for a in fa if cap == c})
            if c in SINGLE_REQUESTER and len(requesters) != 1:
                fail(label, "fleet_host",
                     f"capability '{c}' was requested by {len(requesters)} "
                     f"requesters ({', '.join(requesters)}): "
                     f"{SINGLE_REQUESTER[c]}")
            grants.append((c, requesters, for_accounts))

        # Units that are never the thing being played. This is the role's
        # tier-1 list plus the units of every feature turned on here, with
        # duplicates dropped and the rest sorted. It is derived, so deleting a
        # feature takes its units with it.
        background = sorted(set(role["backgroundUnits"])
                            | {u for f in enabled for u in features[f]["units"]})

        hosts[hname] = {
            "host": host,
            "role": role,
            "accounts": accounts,
            "enabled": enabled,
            "grants": grants,
            "background": background,
            "systems": system_names,
        }

    return {
        "capabilities": caps,
        "features": features,
        "systems": systems,
        "roles": roles,
        "hosts": hosts,
        "policy": manifest["policy"],
    }


# ---------------------------------------------------------------------------
# The emitter
#
# One rule: write what alejandra would write. The repo's formatter check reads
# every .nix file in the tree, including this output, and alejandra is not run
# from here. It is a Nix package, and this compiler runs from the gate, which
# may be a plain python with no nix on PATH. So the layout below copies the
# formatter's own, checked by running it.


def nstr(value):
    """A Nix string literal. We escape `${` as well as the obvious two. An
    unescaped `${` starts an antiquotation, so a description holding one would
    become a syntax error in a generated file nobody wrote by hand."""
    out = value.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")
    return f'"{out}"'


def nlist(values):
    """A one-line Nix list of strings. Nix lists use spaces, not commas."""
    if not values:
        return "[]"
    return "[" + " ".join(nstr(v) for v in values) + "]"


def nbool(value):
    return "true" if value else "false"


def indent(lines, width):
    pad = " " * width
    return [(pad + line) if line.strip() else "" for line in lines]



# The fixed half of the generated composer. That means the three helpers that
# have to stay in Nix because they work on Nix values, plus the file's own
# explanation of itself. Everything else below is resolved data.
#
# `resolveInput` and `modulesResolve` keep their reasoning word for word from
# the composer they replace, because that reasoning records what was measured.
PRELUDE = '''# GENERATED FILE -- do not edit.
#
# THE COMPOSER, as the compiler worked it out.
#
# ../../../compile_manifest.py writes this out of the fleet's hand-written
# data: ../meta/units.yml, ../meta/capabilities.yml,
# ../../../inventory/group_vars/all.yml, and one
# ../../../inventory/host_vars/<name>.yml per host. The fleet role's `check`
# operation runs it, and `check` runs BEFORE the gate stages the work tree. So
# what gets evaluated and deployed is always what was just compiled. Edit those
# files. An edit here is wiped on the next `fleet check`.
#
# WHY THIS IS GENERATED AND NOT HAND-WRITTEN. The whole fleet is static data,
# so the composition can be worked out once, at compile time, instead of on
# every evaluation. `modulesByHost` below IS the module list, in order, and the
# capability bus is already spread over the requesters each grant came from. To
# see what a change in the YAML did to a machine, you diff this file. The
# arrangement keeps three ideas:
#
#   - a capability bus: no tier names another, and a grant is DERIVED from its
#     requesters, so it cannot outlive them. A capability nobody asks for shows
#     up nowhere below
#   - fleet-level settings (`fleet_policy`, written in
#     ../../../inventory/group_vars/all.yml): a rule that must hold everywhere
#     is a setting of the fleet, so a host has no option it could use to drift
#   - one small file per host and per feature, which is the cheapest thing to
#     change and the only layout that still works with a hundred hosts
#
# WHAT IS GONE, plainly: the tier guard. It asserted that a capability-owned
# option was set only by the file allowed to own it. It used Nix's own
# `definitionsWithLocations` to trace a definition back to a file. Nothing
# outside Nix can do that, so the guard did not survive the move and has no
# replacement. Writing `hardware.graphics.enable32Bit` straight into a tier-1
# module is no longer an error. It is just not how the fleet does it.
#
# Ansible composes this. See ../tasks/, and ../../../check_graph.py for the
# checks that cross the boundary.
{
  lib,
  inputs,
}: let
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
'''


def emit_units(plan):
    """A flake unit's `module`, read from its own flake's one output.

    The compiler does not write this value out. A feature's `module` is Nix
    that belongs to that flake: a path inside it, its home.nix. Reading it
    through `inputs.<prefix><name>` is what keeps the root flake's per-feature
    input alive, and an input nothing references is an input nothing checks.

    Features only, because only features are flakes (see UNIT_KINDS). A
    system's module is the file ./systems/<name>.nix, named straight out in
    `modulesByHost` below, so there is no indirection left to write for it."""
    out = []
    for kind in sorted(UNIT_KINDS):
        wiring = UNIT_KINDS[kind]["flake"]
        if wiring is None:
            continue
        prefix, output = wiring
        singular = kind[:-1]
        out.append("")
        out.append(f"  # Each {singular}'s module, from its own flake's `{output}`.")
        out.append(f"  {singular}Modules = {{")
        for name in sorted(plan[kind]):
            out.append(f"    {name} =")
            out.append(f"      (unitOutput {nstr(kind)} {nstr(name)} [\"module\"]")
            out.append(f"        (inputs.{prefix}{name}.{output} {{inherit inputs;}}))")
            out.append("      .module;")
        out.append("  };")

    # A role declares nothing in Nix. Every field a role used to have is plain
    # data and lives in the YAML: its kernel, its tier-1 system list, and its
    # background units. The file lives on as a marker that the wiring is
    # there, and this is what keeps it one. A file nothing imports is a file
    # nothing checks, so `export.kernelByRole` seq's these.
    out.append("")
    out.append("  roleOutputs = {")
    for name in sorted(plan["roles"]):
        out.append(f"    {name} = import ./roles/{name}.nix;")
    out.append("  };")

    out.append("")
    out.append("  # Resolved against the root flake's inputs, and kept as a named")
    out.append("  # attribute so `export` below can force every one of them. That")
    out.append("  # includes a unit no host uses, which nothing else would force.")
    out.append("  systemExtraModules = {")
    for name in sorted(plan["systems"]):
        entries = plan["systems"][name]["extraModules"]
        out.append(f"    {name} = {emit_resolve_list('systems', name, 'extraModules', entries)};")
    out.append("  };")
    out.append("")
    out.append("  featureExtraHomeModules = {")
    for name in sorted(plan["features"]):
        entries = plan["features"][name]["extraHomeModules"]
        out.append(f"    {name} = {emit_resolve_list('features', name, 'extraHomeModules', entries)};")
    out.append("  };")
    return out


def emit_resolve_list(kind, name, key, entries):
    if not entries:
        return "[]"
    return "[" + " ".join(f"(resolveInput {nstr(kind)} {nstr(name)} {nstr(key)} {nstr(e)})"
                          for e in entries) + "]"


def emit_capabilities(plan):
    """The `config:` snippets, pasted word for word.

    Word for word is the point. Each one is the body the Nix half of the bus
    used to hold, moved without being rewritten. So the config a grant turns
    into did not change in the move. The compiler does not parse them."""
    out = ["",
           "  # THE CAPABILITY BUS, the bodies half. Each capability's `config:` snippet",
           "  # from ../meta/capabilities.yml, pasted word for word. A snippet is a",
           "  # function of `{requesters, accounts, ...}`, so a grant comes from its",
           "  # requesters and from nothing else. It is applied below, in `modulesByHost`,",
           "  # to the requesters the compiler worked out.",
           "  capApply = {"]
    first = True
    for name in sorted(plan["capabilities"]):
        if not first:
            out.append("")
        first = False
        body = plan["capabilities"][name]["config"].rstrip("\n").split("\n")
        out.append(f"    {name} = {body[0]}")
        out.extend(indent(body[1:], 4))
        out[-1] += ";"
    out.append("  };")
    return out


def emit_host_modules(plan, hname):
    """One host's module list: all of the composition, in order.

    POSITION MATTERS. List-valued NixOS options merge in module order, so every
    entry below sits where it does on purpose. First the role's systems, in the
    role's order. Then the host's own tier-0 hardware. Then partitioning, for a
    host being installed. Then the fleet's own slots. Then one module per
    account."""
    h = plan["hosts"][hname]
    host, role = h["host"], h["role"]
    policy = plan["policy"]
    out = []

    def system_entries(name):
        for entry in plan["systems"][name]["extraModules"]:
            yield f"      {emit_resolve_list('systems', name, 'extraModules', [entry])[1:-1]}"
        yield f"      ./systems/{name}.nix"

    out.append(f"    {hname} = [")
    out.append("      # Tier 1, from the role: the systems it names, in its own order.")
    for name in role["systems"]:
        out.extend(system_entries(name))
    if host["hardware"] is not None:
        out.append("")
        out.append("      # Tier 0: a hand-written module for this machine's own devices. A")
        out.append("      # host that is only ever installed fresh has none, and gets its")
        out.append("      # filesystems from disko instead.")
        out.extend(system_entries(host["hardware"]))
    if host["disk"] is not None:
        out.append("")
        out.append("      # Partitioning, only for a host that declares a disk. A machine")
        out.append("      # that is already installed never evaluates disko, so a rebuild")
        out.append("      # cannot repartition it.")
        out.extend(system_entries(DISK_SYSTEM))
        out.append("      {")
        out.append(f"        _module.args.disk = {emit_value(host['disk'], 8)};")
        out.append("      }")
    out.append("")
    out.append("      # The options tier 1 READS, and the bus and this file WRITE.")
    out.append("      ./fleet-options.nix")
    out.append("")
    out.append("      # ./systems/base.nix reads this. We hand it over instead of letting")
    out.append("      # base.nix import it, so ./nixpkgs-config.nix stays exactly one copy")
    out.append("      # with two readers: ./flake.nix for its own `pkgs`, and the host")
    out.append("      # through this argument.")
    out.append("      {")
    out.append("        _module.args = {")
    out.append("          nixpkgsConfig = import ./nixpkgs-config.nix;")
    out.append("        };")
    out.append("      }")
    out.extend(emit_bus(plan, hname))
    out.extend(emit_derived(plan, hname))
    out.extend(emit_roster(plan, hname))
    out.append("")
    out.append("      # Tier 3: the home-manager settings every account gets.")
    out.append("      ./users")
    out.append("")
    out.append("      # Tier 4: one module per account, in name order.")
    for aname in sorted(h["accounts"]):
        out.append(f"      ./{h['accounts'][aname]['module']}")
    out.append("    ];")
    assert policy is not None
    return out


def emit_bus(plan, hname):
    """The granted capabilities, each as its own module, in the order granted.

    This is one parent module whose `imports` hold one submodule per
    capability. That SHAPE is what the bus has always had, and it is not just
    for looks. The nesting decides where each capability's definitions land in
    module order, so flattening it moves them. Measured:
    `users.users.gen.extraGroups` is ["networkmanager" "wheel" "gamemode"] with
    the nesting, and ["gamemode" "networkmanager" "wheel"] without it.

    The snippet goes under `config`, not into `imports`, because it may return
    `lib.mkMerge` or `mkIf`. Those are VALUES, not modules, and handing one to
    `imports` fails with "Expected a module, but found a value of type
    merge"."""
    out = ["",
           "      # THE CAPABILITY BUS: exactly the capabilities something on this host",
           "      # asked for, grown from their requesters. No tier has an option it",
           "      # could use to grant anything else, and a grant with no requester is",
           "      # not here at all.",
           "      {",
           f"        _file = {nstr(CAPABILITIES)};",
           "        imports = ["]
    for cap, requesters, accounts in plan["hosts"][hname]["grants"]:
        out.append("          {")
        out.append(f"            _file = {nstr(CAPABILITIES + '#' + cap)};")
        out.append(f"            config = capApply.{cap} {{")
        out.append(f"              requesters = {nlist(requesters)};")
        out.append(f"              accounts = {nlist(accounts)};")
        out.append("            };")
        out.append("          }")
    out.append("        ];")
    out.append("      }")
    return out


def emit_derived(plan, hname):
    """Values that flow downward: tier 1 reads these and never writes them."""
    h = plan["hosts"][hname]
    host, role = h["host"], h["role"]
    out = ["",
           "      # Values that flow downward: tier 1 reads these and never writes",
           "      # them. Every value here follows from the hand-written data, which is",
           "      # why none of them is an option a host may set.",
           "      ({pkgs, ...}: {",
           f"        _file = {nstr(COMPOSED + '#derived-' + hname)};",
           "        config = {",
           f"          nixpkgs.hostPlatform = lib.mkDefault {nstr(host['system'])};",
           "          fleet = {",
           f"            kernel = {nstr(role['kernel'])};",
           f"            hostName = {nstr(hname)};",
           f"            stateVersion = {nstr(host['stateVersion'])};",
           f"            zram = {nbool(host['zram'])};",
           "",
           "            # Fleet-wide. A host cannot override it.",
           f"            timeZone = {nstr(plan['policy']['timeZone'])};",
           "",
           "            # The role's tier-1 units plus the units of every feature that",
           "            # is on, sorted. Derived, so deleting a feature takes its units",
           "            # with it.",
           f"            backgroundUnits = {nlist(h['background'])};",
           "          };",
           f"          boot.kernelPackages = (kernelPackagesFor pkgs).{role['kernel']};",
           "        };",
           "      })"]
    return out


def emit_roster(plan, hname):
    """Tier 5 reaches an account only through the roster.

    A feature module is imported into the home-manager config of the accounts
    that turned it on, and nowhere else. ORDER MATTERS: every feature's
    `extraHomeModules` first, in feature order, then every feature's own
    module, in feature order."""
    h = plan["hosts"][hname]
    out = ["",
           "      # Tier 5 reaches an account only through the roster. A feature's",
           "      # module is imported into the home-manager config of the accounts that",
           "      # turned it on, and nowhere else.",
           "      {",
           f"        _file = {nstr(COMPOSED + '#roster-' + hname)};",
           "        config.home-manager.users = {"]
    for aname in sorted(h["accounts"]):
        feats = h["accounts"][aname]["features"]
        imports = []
        for fname in feats:
            for entry in plan["features"][fname]["extraHomeModules"]:
                imports.append(
                    emit_resolve_list("features", fname, "extraHomeModules", [entry])[1:-1])
        imports += [f"featureModules.{fname}" for fname in feats]
        out.append(f"          {aname} = {{")
        if imports:
            out.append("            imports = [")
            out.extend(f"              {i}" for i in imports)
            out.append("            ];")
        else:
            out.append("            imports = [];")
        out.append("")
        out.append("            # The same release as the system. One value, so the two")
        out.append("            # cannot drift apart.")
        out.append(f"            home.stateVersion = {nstr(h['host']['stateVersion'])};")
        out.append("          };")
    out.append("        };")
    out.append("      }")
    return out


def emit_value(value, width):
    """A nested hand-written value. Today that is only a host's `disk` layout,
    which this compiler passes along without understanding it. Written out as
    Nix, indented by `width`."""
    pad = " " * width
    if isinstance(value, dict):
        if not value:
            return "{}"
        body = "".join(f"{pad}  {k} = {emit_value(v, width + 2)};\n"
                       for k, v in sorted(value.items()))
        return "{\n" + body + pad + "}"
    if isinstance(value, list):
        return "[" + " ".join(emit_value(v, width) for v in value) + "]"
    if isinstance(value, bool):
        return nbool(value)
    if isinstance(value, int):
        return str(value)
    return nstr(value)


def emit_export(plan):
    """Plain data for tools outside Nix.

    ansible/check_graph.py reads this instead of parsing .nix, because the only
    reliable reader of Nix is Nix. The fleet role also publishes it as the
    `fleet` fact that every other task file uses, so its SHAPE is an
    interface."""
    out = ["",
           "  # Plain data for tools outside Nix. ../../../check_graph.py reads this",
           "  # instead of parsing .nix, and ../tasks/check.yml publishes it as the",
           "  # `fleet` fact that the switch, health and install task files use.",
           "  export = {"]
    out.append("    # From the roles. `lib.seq` forces each role file's import. Nothing")
    out.append("    # else references it now that a role's data lives in YAML, and a file")
    out.append("    # nothing imports is a file nothing checks.")
    out.append("    kernelByRole = {")
    for name in sorted(plan["roles"]):
        out.append(f"      {name} = lib.seq roleOutputs.{name} "
                   f"{nstr(plan['roles'][name]['kernel'])};")
    out.append("    };")
    out.append("")
    out.append("    capabilities = {")
    for name in sorted(plan["capabilities"]):
        cap = plan["capabilities"][name]
        out.append(f"      {name} = {{")
        out.append(f"        tier = {cap['tier']};")
        out.append(f"        description = {nstr(cap['description'])};")
        out.append("      };")
    out.append("    };")
    out.append("")
    out.append("    # EVERY system's `extraModules`, resolved. That holds whether or not a")
    out.append("    # role lists the system, and whether or not a host uses it. Host")
    out.append("    # `nixos` declares no `disk`, so nothing in its closure forces")
    out.append("    # `systems.disk`'s. Measured: miscopying units.yml's")
    out.append("    # `disko.nixosModules.disko` as `disko.nixosModule.TYPO` left the gate")
    out.append("    # green AND rebuilt the baseline closure hash exactly. The throw would")
    out.append("    # first be heard during `fleet install` of a host with a `disk`, which")
    out.append("    # is the path that wipes the disk. The gate already evaluates this, so")
    out.append("    # forcing it here is free. It is a boolean because a module cannot be")
    out.append("    # serialised: a path and a lambda both land here, and a lambda cannot")
    out.append("    # go through `--json`.")
    out.append("    #")
    out.append("    # `lib.seq (import ./systems/<name>.nix)` forces the system's MODULE")
    out.append("    # FILE for the same reason. This check replaces one that was lost when")
    out.append("    # the unit flakes collapsed. A system used to be a flake input, so Nix")
    out.append("    # read its flake.nix every time it resolved the lock, and a broken unit")
    out.append("    # could not sit in the tree unevaluated. Now a system is a path, and")
    out.append("    # `./systems/disk.nix` is named in NO host's module list, because host")
    out.append("    # `nixos` declares no `disk`. So without this, nothing would evaluate")
    out.append("    # it at all. Forcing the import to WHNF parses the file and proves it")
    out.append("    # is the lambda a module has to be. Like `modulesResolve` it is")
    out.append("    # shallow, and like `features` below it wraps the attrset in `lib.seq`")
    out.append("    # so the EXPORTED SHAPE stays the same.")
    out.append("    #")
    out.append("    # The signal needs `nix eval --json`. A `lib.seq` nested inside an")
    out.append("    # attrset is only visible once something FORCES that attrset, and")
    out.append("    # measured, `nix eval` WITHOUT --json prints a failed attribute as")
    out.append("    # `«error: ...»` and exits 0. Both readers pass --json:")
    out.append("    # ../../../check_graph.py's nix_export() and ../tasks/check.yml. And")
    out.append("    # check_graph.py's check (18) imports every one of these files itself")
    out.append("    # with nix-instantiate, so the gate does not lean on this alone.")
    out.append("    systems = {")
    for name in sorted(plan["systems"]):
        out.append(f"      {name} = lib.seq (import ./systems/{name}.nix) {{")
        out.append(f"        extraModulesResolve = modulesResolve systemExtraModules.{name};")
        out.append("      };")
    out.append("    };")
    out.append("")
    out.append("    # The same forcing as `systems` above, and on purpose NOT a key of its")
    out.append("    # own. The closure forces a feature's `extraHomeModules` only for")
    out.append("    # features an account really turns on, so a feature nobody turns on")
    out.append("    # would resolve nowhere. `lib.seq` leaves the exported shape alone and")
    out.append("    # still covers every feature.")
    out.append("    features = {")
    for name in sorted(plan["features"]):
        f = plan["features"][name]
        out.append(f"      {name} = "
                   f"lib.seq (modulesResolve featureExtraHomeModules.{name}) {{")
        out.append(f"        units = {nlist(f['units'])};")
        out.append(f"        requires = {nlist(f['requires'])};")
        out.append("      };")
    out.append("    };")
    out.append("")
    out.append("    hosts = {")
    for hname in sorted(plan["hosts"]):
        h = plan["hosts"][hname]
        host = h["host"]
        out.append(f"      {hname} = {{")
        out.append(f"        role = {nstr(host['role'])};")
        out.append(f"        stateVersion = {nstr(host['stateVersion'])};")
        out.append(f"        hasDisk = {nbool(host['disk'] is not None)};")
        out.append("        diskDevice = "
                   + (nstr(host["disk"]["device"]) if host["disk"] is not None else "null")
                   + ";")
        out.append("        hardwareSource = "
                   + nstr("hardware" if host["hardware"] is not None else "none") + ";")
        out.append("        accounts = {")
        for aname in sorted(h["accounts"]):
            a = h["accounts"][aname]
            out.append(f"          {aname} = {{")
            out.append(f"            features = {nlist(a['features'])};")
            out.append(f"            requires = {nlist(a['requires'])};")
            out.append("          };")
        out.append("        };")
        out.append("      };")
    out.append("    };")
    out.append("  };")
    return out


def render(plan):
    lines = PRELUDE.rstrip("\n").split("\n")
    lines += emit_units(plan)
    lines += emit_capabilities(plan)
    lines.append("")
    lines.append("  # THE MODULE LIST, per host. This is the composition.")
    lines.append("  modulesByHost = {")
    for hname in sorted(plan["hosts"]):
        lines += emit_host_modules(plan, hname)
    lines.append("  };")
    lines.append("in {")
    known = ", ".join(sorted(plan["hosts"]))
    lines.append("  compose = hostName:")
    lines.append("    modulesByHost.${hostName}")
    lines.append(f"    or (throw \"fleet: no host '${{hostName}}' (known: {known})\");")
    lines.append("")
    lines.append("  # The host set, by NAME. ./flake.nix maps over this to build")
    lines.append("  # `nixosConfigurations`, and it uses nothing but the names. A host's")
    lines.append("  # data is already resolved into `modulesByHost` above, so a copy here")
    lines.append("  # would be a second place that data lives.")
    lines.append("  hostSpecs = {")
    for hname in sorted(plan["hosts"]):
        lines.append(f"    {hname} = {{}};")
    lines.append("  };")
    lines += emit_export(plan)
    lines.append("}")
    return "\n".join(lines) + "\n"


# How many diff lines `--check` prints before it stops. A stale composer is
# usually one field behind, which is a few lines. A big change, like a reordered
# feature list or a renamed host, is most of the file, and a gate that dumps
# hundreds of lines buries its own message. check_graph.py passes this text
# along inside one error in a list.
DIFF_LIMIT = 40


def stale_diff(current, text):
    """The unified diff behind the "it is stale" message.

    WHY. `--check` compares BYTES, and that is what makes it exact. The output
    is the same for the same input by design (see the header), so there is no
    meaning-based comparison to get wrong. What a byte comparison cannot do is
    say WHICH FIELD moved. Just saying "it is stale" sends an operator off to
    diff the file by hand against a compiler they have to learn to run. So the
    comparison stays bytes, and the diff is for the reader.

    The two sides are labelled by ROLE, not by filename. The left side is what
    is on disk, and the right side is what the YAML says it should be. An
    operator needs to know which is which to know which one to change. The
    answer is always: regenerate the left."""
    lines = list(difflib.unified_diff(
        (current or "").splitlines(keepends=True),
        text.splitlines(keepends=True),
        fromfile="composed.nix (on disk)",
        tofile="composed.nix (what the YAML compiles to)",
    ))
    if not lines:
        # The bytes differ but every line matches, so a trailing newline is
        # missing or extra.
        return ("\n                  The two differ only in trailing "
                "whitespace, not in any line.")
    shown = lines[:DIFF_LIMIT]
    out = "\n\n" + "".join(shown).rstrip("\n")
    if len(lines) > DIFF_LIMIT:
        out += (f"\n... {len(lines) - DIFF_LIMIT} more diff line(s) suppressed; "
                f"regenerate and read `git diff -- {COMPOSED}` for the whole "
                f"change.")
    return out


def main(argv):
    args = [a for a in argv[1:] if a != "--check"]
    check = "--check" in argv[1:]
    if len(args) != 1:
        sys.exit("Usage: compile_manifest.py <repo-root> [--check]")
    root = os.path.abspath(args[0])
    manifest = compile_manifest(root)
    plan = resolve(root, manifest)
    bail()
    text = render(plan)
    out = os.path.join(root, COMPOSED)

    if check:
        current = None
        if os.path.exists(out):
            with open(out, encoding="utf-8") as handle:
                current = handle.read()
        if current != text:
            sys.exit(f"compile_manifest: {COMPOSED} is STALE -- it is not what the\n"
                     f"                  fleet's YAML definition files compile to.\n"
                     f"                  Regenerate it with: "
                     f"python3 ansible/compile_manifest.py ."
                     + stale_diff(current, text))
        print(f"compile_manifest: ok -- {COMPOSED} is up to date "
              f"({len(text)} bytes).")
        return 0

    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as handle:
        handle.write(text)
    print(f"compile_manifest: wrote {COMPOSED} ({len(text)} bytes).")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
