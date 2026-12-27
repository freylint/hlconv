# Upstream Version Pins

This file holds why a fleet package is pinned and notes on upstream bugs.

## Why this file lives here

[AGENTS.md](../AGENTS.md) bans upstream-issue notes in feature comments.
This file holds those notes instead, directly inside `docs/` (not in a subfolder).

This spot fits the repo's rules:

- Check (14) in [refs.yml](../ansible/roles/fleet/tasks/graph/refs.yml) checks every `*.md` directly in `docs/`. A subfolder skips that check.
- Check (13) in [refs.yml](../ansible/roles/fleet/tasks/graph/refs.yml) checks the one-line path pointer from each feature file back to this file.
- Files here sit outside `ansible/roles/fleet/files/`. Doc edits do not change the Nix flake tree.
- Unlike git commit messages, you can edit this file when a pin moves or goes away.
- Unlike the journal submodule, this file stays in `hlconv` next to the fleet code.

## How to use this file

In a feature's `home.nix`, keep only the pin, how to update it, and a one-line pointer to `../../../../../../docs/upstream-pins.md`.
In this file, add one section per feature.
List the pinned version, the `nixpkgs` version, why it is pinned, and when to drop the pin.

## Quarto

Files: [features/quarto/home.nix](../ansible/roles/fleet/files/features/quarto/home.nix) and [flake.lock](../ansible/roles/fleet/files/flake.lock).

Checked on 2026-12-26 with `nix eval`:

| Package | Pinned version | Source | `nixpkgs` version |
| --- | --- | --- | --- |
| `quarto` CLI | `1.9.16` | GitHub releases (`overrideAttrs`) | `1.11.9` |
| `quarto.quarto` VS Code extension | `1.141.0` | Open VSX (`buildVscodeMarketplaceExtension`) | `1.140.0` |

### Why it is pinned

Commit `984b685` (2026-12-12, on `nixos-26.05`) added both pins.
That commit message did not save the upstream reason.
No copy of the removed feature comment exists in git history.

Because `nixpkgs` now has `quarto` `1.11.9`, the `1.9.16` pin holds the CLI behind `nixpkgs`.
Testing or removing either pin was skipped here, because this task only decides where the reasoning lives.

### Next review step

Fill in the original upstream reason here, or test dropping the CLI pin against `nixpkgs` `1.11.9` and check if the Open VSX `1.141.0` extension pin is still needed.

## Antigravity

Files: [features/antigravity/home.nix](../ansible/roles/fleet/files/features/antigravity/home.nix) and [flake.lock](../ansible/roles/fleet/files/flake.lock).

| Package | Pinned version | Source | `nixpkgs` version |
| --- | --- | --- | --- |
| `ms-python.vscode-python-envs` extension | `1.20.1` | Open VSX (`buildVscodeMarketplaceExtension`) | `1.36.0` |

### Why it is pinned

`redhat.ansible` depends on `ms-python.vscode-python-envs`. `nixpkgs` ships `1.36.0`, which needs VS Code `^1.110.0-20260204`. `pkgs.antigravity-ide` `2.10.0` runs VS Code `1.107.0`. Version `1.20.1` is the newest release that accepts VS Code `^1.106.0`.

### Next review step

Drop the pin and use `pkgs.vscode-extensions.ms-python.vscode-python-envs` once `pkgs.antigravity-ide` moves to VS Code `1.110.0` or newer.
