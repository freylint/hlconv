# Deadlock Modding Cleanup and Deduplication Audit

This report checks all `deadlock-modding` mods and toolchain files for cleanup and deduplication.
It builds on [yaml-deduplication-audit.md](./yaml-deduplication-audit.md), which only checked YAML files.
No mod or toolchain files were edited here, because [deadlock-modding.yml](../ansible/deadlock-modding.yml), `ansible/roles/deadlock-modding/`, and `ansible/roles/fleet/files/features/deadlock-modding/` are still untracked work in progress.

## Scope and Baseline

- **Toolchain**: 18 files, 2,095 lines total:
  - [deadlock-modding.yml](../ansible/deadlock-modding.yml) (106 lines)
  - 16 files under `ansible/roles/deadlock-modding/` (1,859 lines: 11 task files, 4 meta and defaults files, and [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py))
  - [home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix) (130 lines)
  - Also checked [install.sh](../install.sh) (`m|modding` command) and [the root .gitignore](../.gitignore).
- **Mods**: 3 folders with 12 files on disk (excluding ignored `ansible/roles/deadlock-modding/files/gameassets/`):
  - `chevron_crosshair`: 3 files (`chevron_crosshair.svg`, `chevron_crosshair_outline.svg`, `element_gun.css`).
  - `commend_count`: 2 files (`citadel_ui_commend_notification.css`, `commend_toast.css`).
  - `vin_chevron`: 7 files (`circular_progress_arrow.svg`, `scope_common_psd.png`, stray `scope_common_psd.png~`, `element_circular_progress.xml`, `hud_screen_effects_scope.xml`, `element_circular_progress.css`, `hud_screen_effects_scope.css`).

## Mod Cleanup and Deduplication Findings

### High: Mod name drift breaks the `commend_count` build (`commend_count` vs `commend_party_disabler`)

[deadlock-modding.yml](../ansible/deadlock-modding.yml#L45-L94) lists `commend_party_disabler` in all three plays (lines 45, 72, and 94).
The folder on disk is `ansible/roles/deadlock-modding/files/commend_count/`.
Running `./install.sh m --check` skips building `commend_party_disabler`:

```text
"msg": "Missing required folder(s) for build: ['/home/gen/Projects/hlconv/ansible/roles/deadlock-modding/files/commend_party_disabler/panorama'];\nskipping build."
```

`build/` also holds two identical VPK copies (`build/commend_count/pak01_dir.vpk` and `build/commend_party_disabler/pak01_dir.vpk`), both with SHA-256 `8c9d543560c3c7d0c58e8903f22f1ac12d3f77f2f109e8e41124997669667fcd`.

**Fix:** Pick one name, align the folder and playbook, remove the stale build copy, and move the mod list to one file.

### Medium: Two unchanged stock files sit in `vin_chevron`

[hud_screen_effects_scope.xml](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/layout/hud_screen_effects_scope.xml) and [hud_screen_effects_scope.css](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/styles/hud_screen_effects_scope.css) match stock `gameassets` byte for byte (same SHA-256).
Running `Source2Viewer-CLI -i build/vin_chevron/pak01_dir.vpk --vpk_list` shows only 4 files are packed (`circular_progress_arrow.vsvg_c`, `scope_common_psd.vtex_c`, `element_circular_progress.vxml_c`, `element_circular_progress.vcss_c`).
[discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml) still decompiles both unchanged files on every build just to skip them.

**Fix:** Delete both unchanged files and drop `hud_screen_effects_scope.vxml_c` and `hud_screen_effects_scope.vcss_c` from [deadlock-modding.yml](../ansible/deadlock-modding.yml#L37-L38) and [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L11-L12).

### Medium: Full-file CSS copies make game patches harder to merge

Each CSS mod stores a full copy of a decompiled stock file to change a small part:

- [element_gun.css](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/styles/ability_hud_elements/element_gun.css) copies 1,867 stock lines to change ~20 lines.
- [citadel_ui_commend_notification.css](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/citadel_ui_commend_notification.css) copies 383 lines to change ~15 lines.
- [commend_toast.css](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/commend_toast.css) copies 157 lines to add 1 line (`visibility: collapse;`).

**Fix (optional):** Store small `.patch` files or CSS override snippets per mod and apply them during `build` on top of freshly decompiled stock files.

### Low: Duplicate CSS rules in `vin_chevron` (`element_circular_progress.css`)

In [element_circular_progress.css](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/styles/ability_hud_elements/element_circular_progress.css#L31-L56), `#circular_progress_backer` (lines 31-43) and `#circular_progress` (lines 45-56) repeat 8 identical properties (`width`, `height`, `vertical-align`, `horizontal-align`, `background-image`, `background-size`, `background-repeat`, `visibility`).
Only `wash-color` and `opacity` differ.

**Fix:** Group the shared properties under `#circular_progress_backer, #circular_progress` (like line 70) and keep only `wash-color` and `opacity` separate.

### Low: Dead border lines in `chevron_crosshair` (`element_gun.css`)

In [element_gun.css](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/styles/ability_hud_elements/element_gun.css#L211-L224), `.crosshair__dotborder` sets `border-style: none;`, leaving `border-color: black;` (line 216) and `border-radius: 0px;` (line 217) unused.

**Fix:** Remove those two lines.

### Low: Stray backup file in `vin_chevron`

`ansible/roles/deadlock-modding/files/vin_chevron/panorama/images/hud/crosshair/scope_common_psd.png~` (49,497 bytes) is an editor backup file.
Both [the root .gitignore](../.gitignore) and [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L54) ignore `*.png~`, so it is dead weight on disk.

**Fix:** Delete it.

### Note: Keep the two chevron SVGs separate

[chevron_crosshair.svg](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/images/hud/crosshair/chevron_crosshair.svg) (`48x48`) and [circular_progress_arrow.svg](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/images/hud/crosshair/circular_progress_arrow.svg) (`48x24`) draw similar white upward chevrons in different viewBoxes for two separate mods.
Keep them separate so each mod stays self-contained.

## Toolchain Cleanup and Deduplication Findings

### High: Build outputs use subfolders under `./build/`, breaking `AGENTS.md`

[AGENTS.md](../AGENTS.md) states: "Any workspace build outputs should be directly in the build folder not in any subfolders."
[build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L12-L15), [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L6), and [argument_specs.yml](../ansible/roles/deadlock-modding/meta/argument_specs.yml#L100-L118) write and read `./build/<mod>/pak01_dir.vpk`.
Today `build/` has 4 subfolders (`build/chevron_crosshair/`, `build/commend_count/`, `build/commend_party_disabler/`, `build/vin_chevron/`).
[inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L193) already renames the file to `pakXX_dir.vpk` in Deadlock's `addons/` folder and `<mod>.vpk` in DMM's cache.

**Fix:** Write VPKs directly to `build/<mod>.vpk` (for example `build/vin_chevron.vpk`), update `build.yml`, `inject.yml`, `defaults/main.yml`, and `argument_specs.yml`, and remove the old `build/<mod>/` subfolders.

### High: Mod catalog repeated 3 times in `deadlock-modding.yml` plus `defaults/main.yml`

Mod names appear in the `decompile`, `build`, and `inject` plays of [deadlock-modding.yml](../ansible/deadlock-modding.yml#L34-L95).
`vin_chevron`'s 5 decompile files also appear in both [deadlock-modding.yml](../ansible/deadlock-modding.yml#L37-L41) and [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L11-L15).

**Fix:** Put the single mod list in `ansible/roles/deadlock-modding/vars/mods.yml`, load it with `vars_files`, derive `deadlock_modding_mods` with `map(attribute='mod')`, and default `deadlock_modding_decompile_files` to `[]`.

### High: Shared staging, validation, and output steps repeated across all 4 compilers

[compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L52-L95), [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L64-L107), [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L77-L133), and [compile-png.yml](../ansible/roles/deadlock-modding/tasks/build/compile-png.yml#L125-L170) all repeat parent folder creation, `Source2Viewer-CLI -i <out> -b DATA`, and looped `set_fact` appends to `deadlock_modding_build_outputs`.
SVG, CSS, and XML also repeat `slurp` reads and `base64 -d > "$1"` writes.
In addition, [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L62-L66) hardcodes `['RED2', 'DATA', 'LaCo']` and would drop `RERL` if present, while [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L50-L52) preserves `RERL`.

**Fix:** Standardize on a `compiled_rel` key, extract `ansible/roles/deadlock-modding/tasks/build/stage-and-validate.yml`, append outputs in one `set_fact` without a loop, and preserve non-replaced VRF blocks generically.
Optionally loop over compiler tasks in [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L86-L100).

### High: 377 lines of inline Python embedded in YAML with duplicated logic

[discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L17-L112) embeds 95 lines of Python.
[inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L68-L407) embeds 49 lines (lines 68-116) plus 233 lines (lines 175-407).
This inline code contains four internal duplicates:

- `def sha256(path: pathlib.Path)` is copied verbatim in [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L35-L40) and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L195-L200).
- `other_orders` and `order = (max(other_orders) + 1) if other_orders else 0` appear twice in a row in [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L261-L274); the first copy is redundant.
- The `addon_vpk_path` and `cache_vpk_path` hash-check and `copy_file_atomic` sync block appears twice in [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L225-L297): once in `live_only` (lines 225-233) and again in the full-inject branch (lines 288-297).
- Both Python scripts in `inject.yml` separately parse `.dmm.json` and `state.json` (`local-config`).

**Fix:** Move these scripts into real Python files under `ansible/roles/deadlock-modding/files/scripts/` sharing `sha256`, `sync_vpk_files`, and DMM state loading so they can be linted and tested.

### Medium: Repeated Ansible tool checks, path resolution, and DMM checks

- `command -v` plus `assert` is repeated in [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L30-L44), [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L31-L45), and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L37-L58).
  Extract `ansible/roles/deadlock-modding/tasks/common/require-tools.yml`.
  [operations.yml](../ansible/roles/fleet/tasks/graph/operations.yml#L18) scans `tasks/` with `recurse: false`, so helpers in `tasks/common/` stay safe from operation checks.
- `startswith('/')` path resolution appears 4 times across [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L9-L12), [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L7-L14), and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L8-L11).
  Default Steam Deadlock and DMM paths are also built in multiple places in `unpack.yml` and `inject.yml`.
  Put default paths in `vars/main.yml` and add a `resolve_repo_path` filter.
- In [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L60-L414), `deadlock_modding_resolved_inject_dmm_dir == deadlock_modding_default_dmm_dir` is checked 5 times (lines 60, 124, 141, 155, 414) and `'^deadlock-mod-manager( |$)'` appears 3 times (lines 56, 146, 148).
  Store both once in facts or vars.

### Medium: `vrf.py` string matching and missing `.gitignore` rule for `__pycache__`

`ansible/roles/deadlock-modding/filter_plugins/__pycache__/vrf.cpython-314.pyc` exists on disk, and [the root .gitignore](../.gitignore) has no `__pycache__/` or `*.pyc` rule.
Running `git add` on the role would commit compiled bytecode.
Also, in [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py#L172-L177), `vrf_patch_laco_xml` checks `str_sec.count(old_val.encode("utf-8") + b"\x00") != 1` without matching the start of a null-terminated entry, so a short value could match the tail of another string.

**Fix:** Add `__pycache__/` and `*.pyc` to [the root .gitignore](../.gitignore), and split `str_sec` on `b"\x00"` in `vrf_patch_laco_xml` to replace exact entries only.

### Medium: Duplicate Blender startup script and untracked pins in `home.nix`

[home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix#L85-L112) repeats the same 11-line Blender startup Python script for `enable_sourceio.py` (lines 85-96) and `enable_blender_mcp.py` (lines 101-112).
Only the add-on name changes.
Also, `sourceioSrc` (`6.1.0`) and `mcpForBlenderSrc` (`2.7.0`) are pinned external sources not yet listed in [upstream-pins.md](./upstream-pins.md), and lines 123-128 hold an upstream workaround note for `Source2Viewer.exe` under Wine.

**Fix:** Replace both scripts with one `mkEnableAddon` helper or one startup script looping over `["SourceIO", "blender_mcp"]`, and document both pins in [upstream-pins.md](./upstream-pins.md).

### Low: Stale role summary in `meta/nix.yml` and unconditional `stop_dmm` in `install.sh`

[meta/nix.yml](../ansible/roles/deadlock-modding/meta/nix.yml#L3-L5) only describes unpacking game files and skips `decompile`, `build`, and `inject`.
[install.sh](../install.sh#L294-L295) always passes `-e deadlock_modding_inject_stop_dmm=true` for `./install.sh m`, even on `--tags build` or `--check`.
Update the summary in `meta/nix.yml`, and consider dropping the forced `stop_dmm=true` if live reruns are preferred by default.

## Recommended Order of Changes

1. Fix the `commend_count` vs `commend_party_disabler` name drift, remove the stale build copy, and flatten build outputs to `build/<mod>.vpk`.
2. Add `__pycache__/` and `*.pyc` to [the root .gitignore](../.gitignore), delete `scope_common_psd.png~`, and drop the two unchanged `hud_screen_effects_scope` files from `vin_chevron`.
3. Clean up the duplicate and dead CSS lines in `element_circular_progress.css` and `element_gun.css`.
4. Move the mod list to `vars/mods.yml`, extract `tasks/build/stage-and-validate.yml`, and extract `tasks/common/require-tools.yml`.
5. Move the inline Python from `discover.yml` and `inject.yml` into `files/scripts/`, tighten `vrf_patch_laco_xml`, and centralize default paths and filters.
6. Deduplicate the Blender startup scripts in [home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix), record its pins in [upstream-pins.md](./upstream-pins.md), and optionally switch CSS mods to `.patch` files.
