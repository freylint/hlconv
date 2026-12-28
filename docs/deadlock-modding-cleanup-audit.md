# Deadlock Modding Cleanup and Deduplication Audit

This report checks all `deadlock-modding` mods and toolchain files on `staging` for cleanup and deduplication.
It builds on [yaml-deduplication-audit.md](./yaml-deduplication-audit.md), which only checked YAML files.
No mod or toolchain files were edited here, because this run is an audit.

## Scope and Baseline

- **Toolchain**: 18 files, 2,059 lines total:
  - [deadlock-modding.yml](../ansible/deadlock-modding.yml) (104 lines)
  - 16 files under `ansible/roles/deadlock-modding/` (1,842 lines: 11 task files, 4 meta and defaults files, and [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py))
  - [home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix) (113 lines)
  - Also checked [install.sh](../install.sh) (`m|modding` command, lines 188-197) and [the root .gitignore](../.gitignore).
- **Mods**: 3 folders with 12 files on disk (3,799 lines, 481,738 bytes total, excluding ignored `ansible/roles/deadlock-modding/files/gameassets/`):
  - `chevron_crosshair`: 3 files (`chevron_crosshair.svg`, `chevron_crosshair_outline.svg`, `element_gun.css`).
  - `commend_count`: 2 files (`citadel_ui_commend_notification.css`, `commend_toast.css`).
  - `vin_chevron`: 7 files (`circular_progress_arrow.svg`, `scope_common_psd.png`, stray `scope_common_psd.png~`, `element_circular_progress.xml`, `hud_screen_effects_scope.xml`, `element_circular_progress.css`, `hud_screen_effects_scope.css`).

## Changes Since Last Audit

Since the last audit (`dbd37a3`), no `deadlock-modding` mod or toolchain files changed on `staging` (`dbd37a3..28fe12e` only updated the journal submodule pointer).
All baseline counts (18 toolchain files, 2,059 lines; 3 mod folders, 12 files, 481,738 bytes) and open findings from `dbd37a3` remain active (verified by `./install.sh m --tags build --check` still skipping `commend_party_disabler` and `sha256sum build/*/pak01_dir.vpk` still matching).
This run adds one detail: the 3-part `live_only` guard is repeated in `inject.yml` (lines 122-125 and 412-416).

Previously resolved items on `staging`:

- [meta/nix.yml](../ansible/roles/deadlock-modding/meta/nix.yml#L2) lists all four operations (`unpack`, `decompile`, `build`, `inject`) in its summary comment (fixed in `404ad03`).
- [the root .gitignore](../.gitignore#L19-L20) ignores `__pycache__/` and `*.py[cod]` (added in `b6f2b2b`).
- [home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix#L110-L112) keeps the Wine `DOTNET_BUNDLE_EXTRACT_BASE_DIR` comment to two lines (fixed in `404ad03`).

## Mod Cleanup and Deduplication Findings

### High: Mod name drift breaks the `commend_count` build (`commend_count` vs `commend_party_disabler`)

[deadlock-modding.yml](../ansible/deadlock-modding.yml#L43-L92) lists `commend_party_disabler` in all three plays (lines 43, 70, and 92).
The folder on disk is `ansible/roles/deadlock-modding/files/commend_count/`.
Running `./install.sh m --tags build --check` skips building `commend_party_disabler`:

```text
"msg": "Missing required folder(s) for build: ['/home/gen/Projects/hlconv/ansible/roles/deadlock-modding/files/commend_party_disabler/panorama'];\nskipping build."
```

Running `decompile` without `--check` would also create a second, unedited `commend_party_disabler/` folder next to `commend_count/`.
`build/` still holds two byte-identical VPK copies (`build/commend_count/pak01_dir.vpk` and `build/commend_party_disabler/pak01_dir.vpk`, SHA-256 `8c9d543560c3c7d0c58e8903f22f1ac12d3f77f2f109e8e41124997669667fcd`), so `inject` keeps using the stale VPK silently.

**Fix:** Pick one name, align the folder and playbook, remove the stale build copy, and move the mod list to one file.

### Medium: Two unchanged stock files sit in `vin_chevron`

[hud_screen_effects_scope.xml](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/layout/hud_screen_effects_scope.xml) and [hud_screen_effects_scope.css](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/styles/hud_screen_effects_scope.css) match stock `gameassets` byte for byte.
Running `Source2Viewer-CLI -i build/vin_chevron/pak01_dir.vpk --vpk_list` shows only 4 files are packed (`circular_progress_arrow.vsvg_c`, `scope_common_psd.vtex_c`, `element_circular_progress.vxml_c`, `element_circular_progress.vcss_c`).
[discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml) still decompiles both unchanged files on every build just to skip them.

**Fix:** Delete both unchanged files and drop `hud_screen_effects_scope.vxml_c` and `hud_screen_effects_scope.vcss_c` from [deadlock-modding.yml](../ansible/deadlock-modding.yml#L35-L36), [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L11-L12), and [argument_specs.yml](../ansible/roles/deadlock-modding/meta/argument_specs.yml#L67-L68).

### Medium: Full-file CSS copies make game patches harder to merge

Each CSS mod stores a full copy of a decompiled stock file to change a small part:

- [element_gun.css](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/styles/ability_hud_elements/element_gun.css) has 1,867 lines (`+17/-3` vs stock 1,853 lines).
- [citadel_ui_commend_notification.css](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/citadel_ui_commend_notification.css) has 383 lines (`+12/-10` vs stock 381 lines).
- [commend_toast.css](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/commend_toast.css) has 157 lines (`+1/-0` vs stock 156 lines).

**Fix (optional):** Store small `.patch` files or CSS override snippets per mod and apply them during `build` on top of freshly decompiled stock files.

### Low: Redundant and dead CSS rules in `vin_chevron`, `chevron_crosshair`, and `commend_count`

- In [element_circular_progress.css](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/styles/ability_hud_elements/element_circular_progress.css#L31-L56), `#circular_progress_backer` (lines 31-43) and `#circular_progress` (lines 45-56) repeat 8 identical properties (`width`, `height`, `vertical-align`, `horizontal-align`, `background-image`, `background-size`, `background-repeat`, `visibility`). Only `wash-color` and `opacity` differ.
- In [element_gun.css](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/styles/ability_hud_elements/element_gun.css#L211-L224), `.crosshair__dotborder` sets `border-style: none;`, leaving `border-color: black;` (line 216) and `border-radius: 0px;` (line 217) unused.
- In [citadel_ui_commend_notification.css](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/citadel_ui_commend_notification.css#L29-L32), `.CommendToast.SingleCommend #CommendingPlayersContainer` sets `visibility: collapse;`, which is already set unconditionally on `.CommendToast #CommendingPlayersContainer` at [line 114](../ansible/roles/deadlock-modding/files/commend_count/panorama/styles/citadel_ui_commend_notification.css#L112-L119).

**Fix:** Group `#circular_progress_backer, #circular_progress` (like line 70), remove the two dead border lines in `element_gun.css`, and drop the redundant `.SingleCommend` rule in `citadel_ui_commend_notification.css`.

### Low: Stray backup file in `vin_chevron`

`ansible/roles/deadlock-modding/files/vin_chevron/panorama/images/hud/crosshair/scope_common_psd.png~` (49,497 bytes) is an editor backup file.
Both [the root .gitignore](../.gitignore#L18) and [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L54) ignore `*.png~`, so it is dead weight on disk.

**Fix:** Delete it.

### Note: Keep the two chevron SVGs separate

[chevron_crosshair.svg](../ansible/roles/deadlock-modding/files/chevron_crosshair/panorama/images/hud/crosshair/chevron_crosshair.svg) (`48x48`) and [circular_progress_arrow.svg](../ansible/roles/deadlock-modding/files/vin_chevron/panorama/images/hud/crosshair/circular_progress_arrow.svg) (`48x24`) draw similar white upward chevrons in different viewBoxes for two separate mods.
Keep them separate so each mod stays self-contained.

## Toolchain Cleanup and Deduplication Findings

### High: Build outputs use subfolders under `./build/`, breaking `AGENTS.md`

[AGENTS.md](../AGENTS.md#L17) states: "Any workspace build outputs should be directly in the build folder not in any subfolders."
[build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L10-L13), [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L5), [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L19-L22), and [argument_specs.yml](../ansible/roles/deadlock-modding/meta/argument_specs.yml#L94-L117) write and read `build/<mod>/pak01_dir.vpk`.
Today `build/` holds 4 VPK subfolders (`build/chevron_crosshair/`, `build/commend_count/`, `build/commend_party_disabler/`, `build/vin_chevron/`) alongside flat outputs (`journal.html`, `journal.pdf`, `minimal-alarm.apk`, `vin_chevron-0.1.0.zip`, `vin_chevron-0.1.0.sha256`, `vin_chevron-0.1.0-notes.md`) that already sit directly in `build/`.
[inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L259) already renames the file to `pakXX_dir.vpk` in Deadlock's `addons/` folder and [line 192](../ansible/roles/deadlock-modding/tasks/inject.yml#L192) copies it as `<mod>.vpk` in DMM's cache.

**Fix:** Write VPKs directly to `build/<mod>.vpk` (for example `build/vin_chevron.vpk`), drop or update `deadlock_modding_build_pak_name` and `deadlock_modding_inject_pak_name` in `defaults/main.yml` and `argument_specs.yml`, and remove the 4 old `build/<mod>/` subfolders.

### High: Mod catalog and `vin_chevron` file list repeated across 3 files

Mod names appear 3 times in [deadlock-modding.yml](../ansible/deadlock-modding.yml#L32-L92) (in the `decompile`, `build`, and `inject` plays).
`vin_chevron`'s 5 decompile files also appear in 3 places: [deadlock-modding.yml](../ansible/deadlock-modding.yml#L35-L39), [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L10-L15), and [argument_specs.yml](../ansible/roles/deadlock-modding/meta/argument_specs.yml#L66-L71).

**Fix:** Put the single mod catalog in `ansible/roles/deadlock-modding/vars/mods.yml`, load it with `vars_files`, derive `deadlock_modding_mods` with `map(attribute='mod')`, and default `deadlock_modding_decompile_files` to `[]` in both `defaults/main.yml` and `argument_specs.yml`.

### High: Shared staging, validation, and output steps repeated across all 4 compilers

[compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L52-L95), [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L64-L107), [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L77-L133), and [compile-png.yml](../ansible/roles/deadlock-modding/tasks/build/compile-png.yml#L125-L170) all repeat parent folder creation, `Source2Viewer-CLI -i <out> -b DATA`, and looped `set_fact` appends to `deadlock_modding_build_outputs`.
SVG, CSS, and XML also repeat `slurp` reads and `base64 -d > "$1"` writes.
In addition, [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L62-L66) hardcodes `['RED2', 'DATA', 'LaCo']` and [compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L47) keeps only `RED2`/`REDI` and `DATA`, dropping any other blocks like `RERL` if present, while [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L50-L52) preserves `RERL`.
All four compilers also repeat `regex_replace` to compute the compiled `.v*_c` path ([compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L25), [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L24), [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L32), [compile-png.yml](../ansible/roles/deadlock-modding/tasks/build/compile-png.yml#L53)), duplicating `COMPILED_SUFFIX` in [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L28-L33).
Also, `discover.yml` lowercases extensions (`rel.suffix.lower()` at [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L57)) while all four compilers use case-sensitive `regex_replace`, so emitting `compiled_rel` from `discover.yml` removes both the duplicate map and that case mismatch.

**Fix:** Emit `compiled_rel` directly from `discover.yml`, extract `ansible/roles/deadlock-modding/tasks/build/stage-and-validate.yml`, append outputs in one `set_fact` without a loop, and add a `vrf_replace_blocks` filter in [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py) to preserve all non-replaced VRF blocks generically.
Optionally loop over compiler tasks in [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L84-L98).

### High: 377 lines of inline Python embedded in YAML with duplicated logic

[discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L18-L112) embeds 95 lines of Python.
[inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L67-L406) embeds 49 lines (lines 67-115) plus 233 lines (lines 174-406).
This inline code contains five duplicates:

- `def sha256(path: pathlib.Path)` is copied verbatim in [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L35-L40) and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L194-L199).
- `other_orders` and `order = (max(other_orders) + 1) if other_orders else 0` appear twice in a row in [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L260-L273); the first copy is redundant.
- The `addon_vpk_path` and `cache_vpk_path` hash-check and `copy_file_atomic` sync block appears twice in [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L224-L296): once in `live_only` (lines 224-232) and again in the full-inject branch (lines 287-296).
- Both Python scripts in `inject.yml` separately parse `.dmm.json` and `state.json` (`local-config`).
- [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L74-L97) also repeats the same `Source2Viewer-CLI -d` stock-decompile and SHA-256 comparison pattern that [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L87-L138) runs in Ansible tasks.

**Fix:** Move these scripts into real Python files under `ansible/roles/deadlock-modding/files/scripts/` sharing `sha256`, stock decompile/compare, `sync_vpk_files`, and DMM state loading so they can be linted and tested.

### Medium: Repeated Ansible tool checks, path resolution, and DMM checks

- `command -v` plus `assert` is repeated in [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L29-L42), [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L28-L41), and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L35-L56). [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L17-L22) checks `deadlock-mod-manager` but does not check `python3` even though it runs `python3` twice.
  Extract `ansible/roles/deadlock-modding/tasks/common/require-tools.yml`.
  [operations.yml](../ansible/roles/fleet/tasks/graph/operations.yml#L18) scans `tasks/` with `recurse: false`, and [resolve-sdk.yml](../ansible/roles/android-dev/tasks/common/resolve-sdk.yml) already uses that `tasks/common/` pattern.
- `startswith('/')` path resolution appears 4 times across [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L8-L11), [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L4-L11), and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L7-L9).
  The default Steam Deadlock path is also built twice ([unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L7) and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L9)), and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L10-L15) builds the default DMM path twice in a row.
  Put default paths in `vars/main.yml` and add a `resolve_repo_path` filter.
  Also store derived game subpaths once in facts: `{{ deadlock_modding_resolved_game_dir }}/game/citadel/pak01_dir.vpk` repeats 3 times in [unpack.yml](../ansible/roles/deadlock-modding/tasks/unpack.yml#L15-L55) (lines 15, 22, 55), and `{{ deadlock_modding_resolved_inject_game_dir }}/game/citadel/addons` repeats 4 times in [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L37-L409) (lines 37, 117, 163, 409).
- In [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L55-L416), `deadlock_modding_resolved_inject_dmm_dir == deadlock_modding_default_dmm_dir` is checked 5 times (lines 59, 123, 140, 154, 413), `(deadlock_modding_dmm_running.stdout | default('') | trim | length) > 0` appears 4 times (lines 124, 130, 156, 414), and `'^deadlock-mod-manager( |$)'` appears 3 times (lines 55, 145, 147).
  The full 3-part `live_only` guard also repeats verbatim at [lines 122-125](../ansible/roles/deadlock-modding/tasks/inject.yml#L122-L125) and [lines 412-416](../ansible/roles/deadlock-modding/tasks/inject.yml#L412-L416).
  Store them once in facts or vars (including one `deadlock_modding_inject_live_only` boolean).
- [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L15-L33) and [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L32-L51) repeat the same multi-path `stat` check (`rejectattr('stat.exists')` and `map(attribute='stat.exists') | min`) to skip when files are missing, and `ansible/roles/deadlock-modding/files/gameassets` is repeated 3 times in [defaults/main.yml](../ansible/roles/deadlock-modding/defaults/main.yml#L4-L18) and 3 times in [argument_specs.yml](../ansible/roles/deadlock-modding/meta/argument_specs.yml#L23-L90).
- [deadlock-modding.yml](../ansible/deadlock-modding.yml#L59) and [build.yml](../ansible/roles/deadlock-modding/tasks/build.yml#L5) hardcode `ansible/roles/deadlock-modding/files/<mod>`. Tasks inside the role can use Ansible's built-in `role_path` instead.

### Medium: `vrf_patch_laco_xml` substring match and ignored XML text

In [vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py#L172-L177), `vrf_patch_laco_xml` checks `str_sec.count(old_val.encode("utf-8") + b"\x00") != 1` without matching the start of a null-terminated entry, so a short value could match the tail of another string.
Also, both `vrf_patch_laco_xml` ([vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py#L137-L149)) and `_xml_trees_equal` ([vrf.py](../ansible/roles/deadlock-modding/filter_plugins/vrf.py#L189-L195)) only check tags, attributes, and child counts, ignoring `.text` and `.tail`. If someone edits text inside an XML tag, `vrf_patch_laco_xml` writes an unchanged `LaCo` block and validation still passes.

**Fix:** Split `str_sec` on `b"\x00"` in `vrf_patch_laco_xml` to replace exact entries only, fail on `.text`/`.tail` diffs in `vrf_patch_laco_xml`, and compare `.text`/`.tail` in `_xml_trees_equal`.

### Medium: Duplicate Blender startup script and untracked pins in `home.nix`

[home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix#L73-L99) repeats the same 12-line Blender startup Python script for `enable_sourceio.py` (lines 73-84) and `enable_blender_mcp.py` (lines 88-99).
Only the add-on name changes.
In the same file, SourceIO version `6.1.0` is hardcoded twice: in the `sourceioSrc` URL ([line 13](../ansible/roles/fleet/files/features/deadlock-modding/home.nix#L12-L15)) and in `runCommand "sourceio-6.1.0"` ([line 19](../ansible/roles/fleet/files/features/deadlock-modding/home.nix#L18-L20)).
Also, `sourceioSrc` (`6.1.0`, lines 12-15) and `mcpForBlenderSrc` (`2.7.0`, lines 30-35) are pinned external sources not yet listed in [upstream-pins.md](./upstream-pins.md).

**Fix:** Replace both scripts with one `mkEnableAddon` helper or one startup script looping over `["SourceIO", "blender_mcp"]`, pull `sourceioVersion = "6.1.0";` into `let`, and record both pins in [upstream-pins.md](./upstream-pins.md).

### Low: Dead code, unused registers, and repeated `from_json` parsing

- In [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L107-L110), the `else:` branch (`out["unsupported"].append(...)`) is unreachable because `COMPILED_SUFFIX` only holds `.png`, `.css`, `.xml`, and `.svg`, and any other suffix is caught at line 61.
- In [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L121-L126), `deadlock_modding_build_targets` is never used anywhere, and `from_json` parses `deadlock_modding_build_discover_run.stdout` 6 separate times.
- In [decompile.yml](../ansible/roles/deadlock-modding/tasks/decompile.yml#L97), `register: deadlock_modding_decompile_run` is never referenced.
- In [discover.yml](../ansible/roles/deadlock-modding/tasks/build/discover.yml#L58-L72), unknown file extensions set `comp_ext` and `base_compiled` to `None`, so they fall into the `"new non-SVG file needs resourcecompiler.exe"` error instead of reporting an unsupported file type.
- In [inject.yml](../ansible/roles/deadlock-modding/tasks/inject.yml#L238-L259), `used_nums` scans `addons_dir.iterdir()` and `dmm_mods.items()` even when `existing.get("enabled") and existing.get("currentVpks")` is true and `used_nums` is never used.

**Fix:** Drop the dead `else:` branch, handle `comp_ext is None` separately, parse `from_json` once and reuse it, remove the unused `register` in `decompile.yml`, and move the `used_nums` scan inside the `else:` branch in `inject.yml`.

### Low: Unconditional `stop_dmm` in `install.sh` and non-idempotent VPK builds

- [install.sh](../install.sh#L193-L196) always passes `-e deadlock_modding_inject_stop_dmm=true` for `./install.sh m`, even on `--tags build` or `--check`, overriding the role's `false` default that allows live reruns.
- [pack.yml](../ansible/roles/deadlock-modding/tasks/build/pack.yml#L11) hardcodes `changed_when: true` and always overwrites the output VPK in place. All four compilers ([compile-svg.yml](../ansible/roles/deadlock-modding/tasks/build/compile-svg.yml#L74), [compile-css.yml](../ansible/roles/deadlock-modding/tasks/build/compile-css.yml#L86), [compile-xml.yml](../ansible/roles/deadlock-modding/tasks/build/compile-xml.yml#L99), [compile-png.yml](../ansible/roles/deadlock-modding/tasks/build/compile-png.yml#L149)) also hardcode `changed_when: true` on writes inside the temporary staging folder, so every build reports changed tasks even when the packed VPK is identical.

**Fix:** Drop the forced `stop_dmm=true` in `install.sh` if live reruns are preferred by default. Set `changed_when: false` on temp staging writes, pack into the temp dir, and compare SHA-256 against the existing output VPK before atomic replace (matching `inject.yml`).

## Recommended Order of Changes

1. Fix the `commend_count` vs `commend_party_disabler` name drift, remove the stale build copy, and flatten build outputs to `build/<mod>.vpk`.
2. Delete `scope_common_psd.png~`, drop the two unchanged `hud_screen_effects_scope` files from `vin_chevron`, and clean up the redundant/dead CSS lines in `element_circular_progress.css`, `element_gun.css`, and `citadel_ui_commend_notification.css`.
3. Move the mod catalog to `vars/mods.yml`, extract `tasks/build/stage-and-validate.yml`, extract `tasks/common/require-tools.yml`, and remove the dead code and unused registers in `discover.yml` and `decompile.yml`.
4. Move the inline Python from `discover.yml` and `inject.yml` into `files/scripts/`, tighten `vrf_patch_laco_xml`, add `vrf_replace_blocks`, and centralize default paths and filters.
5. Deduplicate the Blender startup scripts in [home.nix](../ansible/roles/fleet/files/features/deadlock-modding/home.nix) and record its pins in [upstream-pins.md](./upstream-pins.md).
6. Optionally switch CSS mods to `.patch` files, make `pack.yml` idempotent, and revisit forced `stop_dmm=true` in [install.sh](../install.sh).
