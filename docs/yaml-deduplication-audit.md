# YAML Deduplication Audit (Modbase and `ansible/`)

This audit checks the YAML files under `ansible/` for repeated code.
No YAML files were edited here, because `ansible/deadlock-modding.yml` and `ansible/roles/deadlock-modding/` are still untracked work in progress.

## Scope and Baseline

I checked all 63 YAML files under `ansible/`.
Together they hold 5,343 total lines and 3,253 non-comment lines.

- **Modbase (`deadlock-modding`)**: 16 files ([deadlock-modding.yml](../ansible/deadlock-modding.yml) and 15 files under `ansible/roles/deadlock-modding/`).
  They hold 1,751 total lines and 1,554 non-comment lines.
  That is 48% of all non-comment YAML in `ansible/`.
- **Rest of `ansible/`**: 47 files across `fleet`, `cicd`, `docs`, `monorepo`, playbooks, and inventory.
  They hold 3,592 total lines and 1,699 non-comment lines.

## Modbase Findings (`deadlock-modding`)

### High 1: Shared write, validate, and record steps in all 4 build compilers

All four compiler task files repeat the same tail steps:

- [compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L52-L95)
- [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L64-L107)
- [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L77-L133)
- [compile-png.yml](../ansible/roles/deadlock-modding/tasks/build/compile-png.yml#L125-L170)

Each file creates parent folders (`mode: "0755"`), runs `Source2Viewer-CLI -i <out> -b DATA`, and loops to append `'panorama/' ~ item.<type>_rel` to `deadlock_modding_build_outputs` (4 copies).
SVG, CSS, and XML also repeat the exact same `base64 -d > "$1"` write task (3 copies) and `slurp` reads of `item.edited` and `item.base`.

**Fix:** Give every build item the same `compiled_rel` key instead of `vsvg_rel`, `vcss_rel`, `vxml_rel`, and `vtex_rel`.
Move the shared tail into one helper file, `ansible/roles/deadlock-modding/tasks/build/stage-and-validate.yml`.
Let it write `item.b64` when `stage_write_b64 | default(true)` is true, register the `Source2Viewer-CLI -b DATA` output so `compile-xml.yml` can still check XML trees, and append all outputs in one `set_fact` without a loop.
This saves about 110 to 130 lines.

### High 2: Mod list repeated 3 times in `deadlock-modding.yml` (and already drifted)

The three mod names (`vin_chevron`, `chevron_crosshair`, `commend_party_disabler`) appear 3 times in [deadlock-modding.yml](../ansible/deadlock-modding.yml):

- [Decompile targets](../ansible/deadlock-modding.yml#L35-L48)
- [Build mod list](../ansible/deadlock-modding.yml#L69-L72)
- [Inject mod list](../ansible/deadlock-modding.yml#L91-L94)

Also, `vin_chevron`'s 5 decompile files are listed in both [deadlock-modding.yml](../ansible/deadlock-modding.yml#L37-L41) and [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L11-L15).

The list has already drifted from the files on disk.
`ansible/roles/deadlock-modding/files/` has `commend_count/`, not `commend_party_disabler/`.
Running `ansible-playbook deadlock-modding.yml --check` printed:

```text
"msg": "Missing required folder(s) for build: ['/home/gen/Projects/hlconv/ansible/roles/deadlock-modding/files/commend_party_disabler/panorama'];\nskipping build."
```

**Fix:** Put `deadlock_modding_decompile_targets` in one file, `ansible/roles/deadlock-modding/vars/mods.yml`, and load it with `vars_files` in [deadlock-modding.yml](../ansible/deadlock-modding.yml).
Derive `deadlock_modding_mods` from `deadlock_modding_decompile_targets | map(attribute='mod') | list`.
Extra vars passed with `-e` still override `vars_files`.

### High 3: Repeated `command -v` and `assert` tool checks

Three operations repeat the same pattern to check that required tools are on `PATH` and fail with an `assert`:

- [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L30-L44) (`Source2Viewer-CLI`)
- [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L31-L45) (`Source2Viewer-CLI`)
- [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L37-L58) (`Source2Viewer-CLI`, `magick`, `vpkeditcli`, `python3`)

([inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L18-L28) also runs `command -v deadlock-mod-manager || true`, but it skips instead of failing when missing.)

**Fix:** Extract one helper, `ansible/roles/deadlock-modding/tasks/common/require-tools.yml`, that takes `required_tools: [...]`.
Because [operations.yml](../ansible/roles/fleet/tasks/graph/operations.yml#L67) scans `tasks/` with `recurse: false`, a helper inside `tasks/common/` will not be treated as a role operation.
This saves about 30 to 35 lines.

### Medium 4: Repeated path-resolution expressions and default directories

- `startswith('/')` path resolution is written 4 times:
  [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L9-L12),
  [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L7-L14) (twice), and
  [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L8-L11).
- The default Steam Deadlock path (`~/.local/share/Steam/steamapps/common/Deadlock`) is built in both
  [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L8) and
  [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L10).
- The default DMM path (`~/.local/share/dev.stormix.deadlock-mod-manager`) is built twice in
  [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L14-L16).

**Fix:** Put the default paths in `ansible/roles/deadlock-modding/vars/main.yml`, and add a small `resolve_repo_path` filter to [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py) (or a new filter file).

### Medium 5: Repeated compiler dispatch tasks in `build.yml`

[build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L86-L100) has 4 `include_tasks: build/compile-<type>.yml` blocks with the same `| length > 0` guard.
This is small (~10 lines), so looping over a `[file, items]` list is optional.

### Embedded Python inside YAML (worth fixing with `deadlock-modding`)

While reviewing the YAML files, three repeated Python blocks stood out inside inline `python3 -c` tasks:

- [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L261-L274): `other_orders` and `order = ...` are computed twice in a row.
- [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L225-L234) vs [lines 288-297](../ansible/roles/deadlock-modding/tasks/inject.yml#L288-L297): the same `sha256` check and `copy_file_atomic` sync for `addon_vpk_path` and `cache_vpk_path` appear in both branches.
- `def sha256(path: pathlib.Path)` is duplicated in [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L35-L40) and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L195-L200).

### Minor / Keep as-is in modbase

`tempfile` creation plus `always:` cleanup in [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L75-L80) and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L70-L75) is only ~12 lines in each file and is clearer inline.

## Rest of `ansible/` YAML (47 files outside `deadlock-modding`)

1. **Redundant per-task `tags:`** (11 hits):
   - [docs/tasks/render.yml](../ansible/roles/docs/tasks/render.yml#L30) (also lines 46, 64, 83) repeats `tags: [render]`.
   - [monorepo/tasks/check.yml](../ansible/roles/monorepo/tasks/check.yml#L15) (also lines 29, 39, 45, 54, 81, 91) repeats `tags: [check]`.
   Both playbooks already pass tags through `include_role` with `apply:`.
   Removing these matches [fleet/tasks/check.yml](../ansible/roles/fleet/tasks/check.yml#L17-L28), [docs/tasks/tree.yml](../ansible/roles/docs/tasks/tree.yml#L34-L36), and [cicd/tasks/format.yml](../ansible/roles/cicd/tasks/format.yml#L51-L53).
2. **`graph/operations.yml` includes** (4 hits):
   - [graph/main.yml](../ansible/roles/fleet/tasks/graph/main.yml#L71-L113) calls `include_tasks: graph/operations.yml` 4 times (`fleet`, `cicd`, `docs`, `deadlock-modding`).
   - Note: `monorepo` is listed in [graph.yml](../ansible/roles/fleet/vars/graph.yml#L23) (`fleet_endpoint_playbooks`), but it is not checked in `graph/main.yml` yet.
3. **Unused variable**:
   - `fleet_single_requester` in [fleet/vars/main.yml](../ansible/roles/fleet/vars/main.yml#L34-L37) has 0 references anywhere else in the repo.

## Deliberate Non-Targets (Do Not Deduplicate)

- **`defaults/main.yml` vs `meta/argument_specs.yml`**: Ansible's `argument_specs` only validates and documents options; it does not put defaults into role scope. [cicd/defaults/main.yml](../ansible/roles/cicd/defaults/main.yml#L1-L13) records the measured failure when `defaults/main.yml` was omitted.
- **Cross-role `command -v` checks**: [cicd/tasks/deploy.yml](../ansible/roles/cicd/tasks/deploy.yml#L30), [cicd/tasks/format.yml](../ansible/roles/cicd/tasks/format.yml#L129), [docs/tasks/render.yml](../ansible/roles/docs/tasks/render.yml#L26), and `deadlock-modding` each check their own tools because all roles keep `dependencies: []`.
- **`nixosConfigurations` name query**: [fleet/tasks/check.yml](../ansible/roles/fleet/tasks/check.yml#L87-L95) and [fleet/tasks/switch.yml](../ansible/roles/fleet/tasks/switch.yml#L22-L32) both ask Nix for configuration names because `check` and `switch` can run in separate invocations.
- **Per-role `tasks/main.yml` guards**: Each role's 5-line `fail` task names that role's own operations and playbook.

## Recommended Order of Changes

1. Extract `tasks/build/stage-and-validate.yml` and unify `compiled_rel` across the 4 compilers (High 1).
2. Move the mod list to `vars/mods.yml` and fix the `commend_party_disabler` vs `commend_count` drift (High 2).
3. Extract `tasks/common/require-tools.yml` (High 3).
4. Centralize default paths in `vars/main.yml` and add a path-resolve filter (Medium 4).
5. Clean up the duplicated `other_orders` and file-sync logic in `inject.yml`, then drop the redundant per-task `tags:` in `docs` and `monorepo`.
